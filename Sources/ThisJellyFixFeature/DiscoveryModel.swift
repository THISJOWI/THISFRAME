import Foundation
import Observation
import SwiftUI
import ThisJellyFixCore
import ThisJellyFixDiscovery

/// UI-facing state for discovery + downloads. Thin: real logic lives in
/// `DiscoveryLoader` (row/search shaping) and `DownloadCoordinator`
/// (submit/refresh), both covered by tests.
@MainActor

@Observable
public final class DiscoveryModel: ObservableObject {
    // Home
    public private(set) var rows: [CatalogRow] = []
    public private(set) var isLoadingRows = false

    // Search (external catalog half)
    public private(set) var catalogResults: [CatalogItem] = []
    /// Set when the external catalog request fails (UI-07). Nil = healthy.
    public private(set) var catalogError: String?

    // Downloads
    public let coordinator: DownloadCoordinator
    /// Last refresh failure for the downloads panel banner.
    public var downloadError: Error? {
        coordinator.lastRemovalError ?? coordinator.lastRefreshError
    }

    private let config: IntegrationConfig
    private let loader: DiscoveryLoader
    private let library: () async -> [JellyfinMediaItem]
    private var pollTask: Task<Void, Never>?
    private var catalogSearchGeneration = 0

    public init(
        loader: DiscoveryLoader,
        coordinator: DownloadCoordinator,
        config: IntegrationConfig = IntegrationConfig(),
        library: @escaping () async -> [JellyfinMediaItem]
    ) {
        self.loader = loader
        self.coordinator = coordinator
        self.config = config
        self.library = library
    }

    /// True when anything at all is configured (drives whether discovery
    /// UI appears at all — no config = app looks exactly as before).
    public var hasAnyConfiguration: Bool {
        hasMetadataProvider || hasDownloadService
    }
    /// TMDB configured → Home rows and catalog search are possible.
    public var hasMetadataProvider: Bool {
        config.hasMetadataProvider
    }
    /// Radarr or Sonarr configured → download buttons are possible.
    public var hasDownloadService: Bool {
        config.isConfigured(service: .radarr) || config.isConfigured(service: .sonarr)
    }

    public func reloadConfiguration() {
        if hasDownloadService {
            Task { await refreshDownloads() }
        }
    }

    // MARK: - Setup

    /// Build from stored settings. No config = the app looks exactly as
    /// before (no discovery rows, no download buttons).
    public static func live(library: @escaping () async -> [JellyfinMediaItem]) -> DiscoveryModel {
        let config = IntegrationConfig()
        let model = DiscoveryModel(
            loader: DiscoveryLoader.live(config: config),
            coordinator: DownloadCoordinator.live(config: config),
            config: config,
            library: library
        )
        if model.hasDownloadService {
            // Adopt the real queue over the hydrated history right away so
            // relaunched states (progress, completion) are current.
            Task { await model.refreshDownloads() }
        }
        return model
    }

    // MARK: - Home

    /// Trending shelves (id prefix `trending-`): Home renders them right
    /// after "Estás viendo" so fresh content sits at the top.
    public var trendingRows: [CatalogRow] {
        rows.filter { $0.id.hasPrefix("trending-") }
    }

    /// "Para ti" shelves (id prefix `forYou-`): homogeneous rows rendered
    /// after the library rows.
    public var forYouRows: [CatalogRow] {
        rows.filter { $0.id.hasPrefix("forYou-") }
    }

    public func loadRows() async {
        guard !isLoadingRows else { return }
        isLoadingRows = true
        defer { isLoadingRows = false }
        let items = await library()
        rows = await loader.loadRows(library: items)
    }

    // MARK: - Search

    /// External catalog results for `query`, already deduped and marked
    /// against the current library. Returns [] when discovery is off or the
    /// provider fails — the library half of Search is unaffected either way.
    /// `catalogError` distinguishes "the provider failed" from "no matches"
    /// (UI-07): swallowing the error showed a dead service as an empty shelf.
    public func searchCatalog(query: String) async -> [CatalogItem] {
        guard hasMetadataProvider else { return [] }
        catalogSearchGeneration &+= 1
        let generation = catalogSearchGeneration
        catalogError = nil
        let items = await library()
        guard generation == catalogSearchGeneration else { return [] }
        let results: [CatalogItem]?
        do {
            results = try await loader.search(query: query, library: items)
        } catch {
            guard generation == catalogSearchGeneration else { return [] }
            catalogError = "No se pudo consultar el catálogo externo."
            TJFLog("catalog: search failed — \(error.localizedDescription)")
            return []
        }
        guard generation == catalogSearchGeneration else { return [] }
        guard let results else { return [] }
        catalogResults = results
        return results
    }

    public func clearCatalogResults() {
        catalogSearchGeneration &+= 1
        catalogResults = []
        catalogError = nil
    }

    // MARK: - Post-playback related shelf

    /// Downloaded titles related to what just finished playing.
    ///
    /// Resolves the playing item against the current library (an episode maps
    /// to its series), narrows the library to titles whose download already
    /// finished, and ranks them with `LibraryRecommender.related`.
    public func relatedDownloaded(
        itemId: String?,
        title: String,
        seriesName: String?,
        limit: Int = 8
    ) async -> [JellyfinMediaItem] {
        let items = await library()
        var seed = itemId.flatMap { id in items.first(where: { $0.id == id }) }
        if seed?.type == "Episode" || seriesName != nil {
            let targetSeries = seed?.seriesName ?? seriesName
            if let targetSeries,
               let series = items.first(where: { $0.type == "Series" && $0.name == targetSeries }) {
                seed = series
            } else if let episode = seed {
                seed = JellyfinMediaItem(
                    id: episode.id,
                    name: targetSeries ?? title,
                    type: "Series",
                    genres: episode.genres,
                    providerIds: episode.providerIds
                )
            }
        }
        if seed == nil {
            seed = items.first(where: { $0.name == title })
        }
        guard let seed else { return [] }
        let downloaded = LibraryRecommender.downloadedItems(
            from: items,
            entries: coordinator.entries
        )
        return LibraryRecommender.related(to: seed, from: downloaded, limit: limit)
    }

    // MARK: - Downloads

    public func submit(_ item: CatalogItem, options: AddOptions? = nil) async throws {
        try await coordinator.submit(item, options: options)
        startPolling()
    }

    /// Refresh once (manual pull or single shot).
    public func refreshDownloads() async {
        await coordinator.refresh()
        await markAvailableFromLibrary()
    }

    /// Poll while something is in flight; stop when everything settles so
    /// an idle app makes no background requests.
    public func startPolling() {
        guard pollTask == nil else { return }
        pollTask = Task { [weak self] in
            while let self, !Task.isCancelled {
                await self.refreshDownloads()
                let busy = self.coordinator.entries.contains { !$0.state.isFinished }
                if !busy {
                    self.pollTask = nil
                    return
                }
                try? await Task.sleep(for: .seconds(30))
            }
        }
    }

    /// A download whose file Jellyfin already has is "available" — playable
    /// from the normal library UI.
    private func markAvailableFromLibrary() async {
        let items = (try? await library()) ?? []
        let ownedTmdbIds = items.compactMap(\.tmdbId)
        for id in ownedTmdbIds {
            coordinator.markAvailable(tmdbId: id)
        }
    }
}
