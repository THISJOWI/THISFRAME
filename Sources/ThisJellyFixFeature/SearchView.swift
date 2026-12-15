import SwiftUI
import ThisJellyFixCore
import ThisJellyFixNetworking
import ThisJellyFixDiscovery

struct SearchView: View {
    let serverURL: URL
    let token: String
    let userId: String

    @State private var query = ""
    @State private var results: [JellyfinMediaItem] = []
    @State private var isSearching = false
    @State private var hasSearched = false
    @State private var searchError: String?
    @State private var searchTask: Task<Void, Never>?
    /// nil = discovery not configured → the catalog half never appears.
    @Environment(DiscoveryModel.self) private var discovery: DiscoveryModel?
    @State private var catalogResults: [CatalogItem] = []
    @State private var isSearchingCatalog = false
    @State private var selectedFilter: LibraryFilter = .all
    @State private var scope: SearchScope = .all
    /// Recent queries, newest first, one per line. Local only — never synced.
    @AppStorage("search.recentQueries") private var recentQueriesRaw = ""

    // Landing suggestions (before the user types).
    @State private var landingResume: [JellyfinMediaItem] = []
    @State private var landingLocal: [JellyfinMediaItem] = []
    @State private var landingGenreRows: [GenreRow] = []
    @State private var landingCatalogRows: [CatalogRow] = []
    @State private var landingLoaded = false

    private struct GenreRow: Identifiable {
        let id: String
        let genre: String
        let items: [JellyfinMediaItem]
    }

    private let libraryClient: any JellyfinLibraryProviding

    private enum LibraryFilter: Hashable {
        case all
        case movies
        case series
        case genre(String)
    }

    private enum SearchScope: Hashable {
        case all
        case library
        case catalog
    }

    private var filteredResults: [JellyfinMediaItem] {
        switch selectedFilter {
        case .all:
            return results
        case .movies:
            return results.filter { $0.type == "Movie" }
        case .series:
            return results.filter { $0.type == "Series" }
        case .genre(let genre):
            return results.filter { item in
                item.genres?.contains(where: { $0.caseInsensitiveCompare(genre) == .orderedSame }) ?? false
            }
        }
    }

    private var availableGenres: [String] {
        var seen = Set<String>()
        return results
            .flatMap { $0.genres ?? [] }
            .filter { seen.insert($0.lowercased()).inserted }
            .sorted()
    }

    private var selectedGenre: String? {
        if case .genre(let genre) = selectedFilter { return genre }
        return nil
    }

    /// The external catalog only exists where discovery does (iOS/macOS) and
    /// only when a metadata provider is configured.
    private var catalogConfigured: Bool {
        #if os(iOS) || os(macOS)
        discovery?.hasMetadataProvider == true
        #else
        false
        #endif
    }

    private var recentQueries: [String] {
        recentQueriesRaw.split(separator: "\n").map(String.init)
    }

    private var resultGridColumns: [GridItem] {
        #if os(macOS)
        [GridItem(.adaptive(minimum: 180, maximum: 240), spacing: 20, alignment: .top)]
        #else
        [GridItem(.adaptive(minimum: 120, maximum: 180), spacing: 14, alignment: .top)]
        #endif
    }

    init(
        serverURL: URL,
        token: String,
        userId: String,
        libraryClient: any JellyfinLibraryProviding = JellyfinLibraryClient()
    ) {
        self.serverURL = serverURL
        self.token = token
        self.userId = userId
        self.libraryClient = libraryClient
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if hasSearched && !results.isEmpty && scope != .catalog {
                        filterBar
                    }

                    contentStates
                }
                .padding(.horizontal, 24)
                .padding(.top, 16)
            }
            .background(MareaTheme.Colors.surfaceOverlay)
            .navigationTitle("Buscar")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            // Native search field: focus/keyboard follow the system, except
            // when the user double-taps the search entry (see below).
            .searchable(text: $query, prompt: "Buscar películas, series…")
            .searchScopes($scope) {
                Text("Todo").tag(SearchScope.all)
                Text("Biblioteca").tag(SearchScope.library)
                if catalogConfigured {
                    Text("Catálogo").tag(SearchScope.catalog)
                }
            }
            .searchKeyboardFocus()
            .navigationDestination(for: JellyfinMediaItem.self) { item in
                DetailView(
                    item: item,
                    serverURL: serverURL,
                    token: token,
                    userId: userId
                )
            }
            #if os(iOS) || os(macOS)
            .navigationDestination(for: CatalogItem.self) { item in
                CatalogDetailView(
                        item: item,
                        serverURL: serverURL,
                        token: token,
                        userId: userId
                    )
            }
            #endif
        }
        .onChange(of: query) { _, newValue in
            searchTask?.cancel()
            let trimmed = newValue.trimmingCharacters(in: .whitespaces)
            selectedFilter = .all
            guard trimmed.count >= 2 else {
                results = []
                catalogResults = []
                searchError = nil
                isSearching = false
                isSearchingCatalog = false
                discovery?.clearCatalogResults()
                hasSearched = false
                return
            }
            beginSearch(trimmed)
        }
        .onChange(of: scope) { _, _ in
            selectedFilter = .all
        }
        .task { await loadLanding() }
    }

    // MARK: - Content states

    @ViewBuilder
    private var contentStates: some View {
        if !hasSearched && query.isEmpty {
            landing
        } else if let searchError, hasSearched, results.isEmpty, catalogResults.isEmpty,
                  !isSearching, !isSearchingCatalog {
            // Connection failure is distinct from "no matches".
            VStack(spacing: 12) {
                Image(systemName: "wifi.exclamationmark")
                    .font(.largeTitle)
                    .foregroundStyle(.secondary)
                Text(searchError)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button("Reintentar") { beginSearch(query) }
                    .buttonStyle(.bordered)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 60)
        } else if hasSearched, results.isEmpty, catalogResults.isEmpty,
                  !isSearching, !isSearchingCatalog {
            // Zero matches: say WHERE we looked instead of one generic state.
            VStack(spacing: 12) {
                Image(systemName: "magnifyingglass")
                    .font(.largeTitle)
                    .foregroundStyle(.secondary)
                Text(emptyResultsMessage)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 60)
        } else {
            resultsContent
        }
    }

    private var emptyResultsMessage: String {
        switch scope {
        case .catalog:
            return "Sin resultados en el catálogo para \"\(query)\""
        case .library:
            return "Sin resultados en tu biblioteca para \"\(query)\""
        case .all:
            return catalogConfigured
                ? "Sin resultados en la biblioteca ni en el catálogo para \"\(query)\""
                : "Sin resultados en tu biblioteca para \"\(query)\""
        }
    }

    @ViewBuilder
    private var resultsContent: some View {
        if scope != .catalog, !results.isEmpty {
            HStack(alignment: .firstTextBaseline) {
                Text("Tu biblioteca")
                    .font(.headline)
                Spacer()
                Text("\(filteredResults.count) títulos")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.top, 4)

            if filteredResults.isEmpty {
                Text("No hay resultados para este filtro.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 32)
            } else {
                LazyVGrid(
                    columns: resultGridColumns,
                    spacing: 20
                ) {
                    ForEach(filteredResults) { item in
                        NavigationLink(value: item) {
                            MediaCardView(
                                item: item,
                                imageURL: imageURL(for: item),
                                flexibleWidth: true,
                                revealWithRow: false
                            )
                        }
                        .mareaCardButtonStyle()
                    }
                }
                .padding(.horizontal, 4)
            }
        }

        #if os(iOS) || os(macOS)
        if scope != .library, catalogConfigured {
            if isSearchingCatalog {
                ProgressView("Buscando en el catálogo…")
                    .frame(maxWidth: .infinity)
                    .padding(.top, 24)
            } else if !catalogResults.isEmpty {
                catalogSection
            }
        }
        #endif
    }

    private var landing: some View {
        VStack(alignment: .leading, spacing: 24) {
            if !recentQueries.isEmpty {
                HStack {
                    Text("Búsquedas recientes")
                        .font(.headline)
                    Spacer()
                    Button("Borrar") { recentQueriesRaw = "" }
                        .font(.subheadline)
                }
                FlowChips(items: recentQueries) { recent in
                    query = recent
                }
            }

            if hasLandingSuggestions {
                if !landingResume.isEmpty {
                    suggestionRow(title: "Continuar viendo", source: "Tu biblioteca", items: landingResume)
                }
                if !landingLocal.isEmpty {
                    suggestionRow(title: "Recomendado para ti", source: "Tu biblioteca", items: landingLocal)
                }
                ForEach(landingGenreRows) { row in
                    suggestionRow(title: "Porque te gusta \(row.genre)", source: "Género", items: row.items)
                }
                #if os(iOS) || os(macOS)
                ForEach(landingCatalogRows) { row in
                    catalogSuggestionRow(row)
                }
                #endif
            } else if landingLoaded {
                VStack(spacing: 12) {
                    Image(systemName: "sparkle.magnifyingglass")
                        .font(.system(size: 48))
                        .foregroundStyle(MareaTheme.Colors.accent.opacity(0.6))
                    Text("Busca tu contenido favorito")
                        .font(.headline)
                        .foregroundStyle(.secondary)
                    Text(catalogConfigured
                         ? "Busca en tu biblioteca y en el catálogo externo."
                         : "Busca en tu biblioteca.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 60)
            }
        }
    }

    private var hasLandingSuggestions: Bool {
        !landingResume.isEmpty
            || !landingLocal.isEmpty
            || !landingGenreRows.isEmpty
            || !landingCatalogRows.isEmpty
    }

    private func suggestionRow(
        title: String,
        source: String,
        items: [JellyfinMediaItem]
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(title).font(.headline)
                Text(source)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach(items) { item in
                        NavigationLink(value: item) {
                            MediaCardView(
                                item: item,
                                imageURL: imageURL(for: item),
                                revealWithRow: false
                            )
                        }
                        .mareaCardButtonStyle()
                    }
                }
            }
        }
    }

    #if os(iOS) || os(macOS)
    private func catalogSuggestionRow(_ row: CatalogRow) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(row.title).font(.headline)
                Text("Catálogo")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach(row.items) { item in
                        NavigationLink(value: item) {
                            CatalogCardView(
                                item: item,
                                state: discovery?.coordinator.entries.first {
                                    (item.tmdbId != nil && $0.tmdbId == item.tmdbId) || $0.title == item.title
                                }?.state,
                                revealWithRow: false
                            )
                        }
                        .mareaCardButtonStyle()
                    }
                }
            }
        }
    }
    #endif

    /// Pre-typing suggestions: continue watching + local recommendations +
    /// genre shelves, plus catalog rows when TMDB is configured. Each row is
    /// labelled with where it comes from.
    private func loadLanding() async {
        guard !landingLoaded else { return }
        landingLoaded = true

        async let resumeFetch = try? libraryClient.fetchResumeItems(
            userId: userId, serverURL: serverURL, token: token, limit: 12
        )
        async let playedFetch = try? libraryClient.fetchItems(
            userId: userId, serverURL: serverURL, token: token,
            parentId: nil, includeTypes: "Movie,Series",
            limit: 100, orderBy: "DatePlayed", filters: nil
        )
        async let addedFetch = try? libraryClient.fetchItems(
            userId: userId, serverURL: serverURL, token: token,
            parentId: nil, includeTypes: "Movie,Series",
            limit: 100, orderBy: "DateCreated", filters: nil
        )
        // Favorites are the strongest taste signal the recommender gets.
        async let favoriteFetch = try? libraryClient.fetchItems(
            userId: userId, serverURL: serverURL, token: token,
            parentId: nil, includeTypes: "Movie,Series",
            limit: 100, orderBy: "SortName", filters: "IsFavorite"
        )
        let resume = (await resumeFetch) ?? []
        let played = (await playedFetch) ?? []
        let added = (await addedFetch) ?? []
        let favorites = (await favoriteFetch) ?? []
        landingResume = resume

        // One deduped pool; the recommender weighs watched, in-progress and
        // favorite signals instead of guessing from a single shelf.
        var seen = Set<String>()
        let pool = (favorites + resume + played + added).filter { seen.insert($0.id).inserted }
        landingLocal = LibraryRecommender.recommend(from: pool, limit: 12).map(\.item)

        let recommendedIds = Set(landingLocal.map(\.id) + resume.map(\.id))
        var byGenre: [String: [JellyfinMediaItem]] = [:]
        for item in pool where !recommendedIds.contains(item.id) {
            guard let genre = item.genres?.first else { continue }
            byGenre[genre, default: []].append(item)
        }
        landingGenreRows = byGenre
            .filter { $0.value.count >= 3 }
            .sorted { $0.value.count > $1.value.count }
            .prefix(3)
            .map { GenreRow(id: $0.key, genre: $0.key, items: Array($0.value.prefix(12))) }

        if catalogConfigured {
            await discovery?.loadRows()
            let trending = Array((discovery?.trendingRows ?? []).prefix(2))
            let forYou = Array((discovery?.forYouRows ?? []).prefix(1))
            landingCatalogRows = trending + forYou
        }
    }

    // MARK: - Filters

    private var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: MareaTheme.Spacing.sm) {
                filterChip("Todo", filter: .all)
                filterChip("Películas", filter: .movies)
                filterChip("Series", filter: .series)

                if !availableGenres.isEmpty {
                    Menu {
                        Button("Todos los géneros") { selectedFilter = .all }
                        ForEach(availableGenres, id: \.self) { genre in
                            Button {
                                selectedFilter = .genre(genre)
                            } label: {
                                if selectedGenre == genre {
                                    Label(genre, systemImage: "checkmark")
                                } else {
                                    Text(genre)
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Text(selectedGenre ?? "Géneros")
                                .lineLimit(1)
                            Image(systemName: "chevron.down")
                                .font(.caption2.bold())
                        }
                        .font(.subheadline.weight(.medium))
                        .padding(.horizontal, MareaTheme.Spacing.md)
                        .padding(.vertical, MareaTheme.Spacing.xs + 2)
                        .background(
                            Capsule().fill(
                                selectedGenre == nil
                                    ? MareaTheme.Colors.glass
                                    : MareaTheme.Colors.accent
                            )
                        )
                        .foregroundStyle(selectedGenre == nil ? Color.primary : Color.black)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 1)
        }
    }

    private func filterChip(_ title: String, filter: LibraryFilter) -> some View {
        Button {
            selectedFilter = filter
        } label: {
            ChipView(title: title, isSelected: selectedFilter == filter)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Search

    private func beginSearch(_ queryValue: String) {
        searchTask?.cancel()
        let trimmed = queryValue.trimmingCharacters(in: .whitespaces)
        guard trimmed.count >= 2 else { return }
        selectedFilter = .all
        searchError = nil
        results = []
        catalogResults = []
        isSearching = true
        isSearchingCatalog = false
        discovery?.clearCatalogResults()
        searchTask = Task {
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            hasSearched = true
            do {
                let found = try await libraryClient.searchItems(
                    userId: userId,
                    serverURL: serverURL,
                    token: token,
                    query: trimmed,
                    includeTypes: "Movie,Series",
                    limit: 40
                )
                guard !Task.isCancelled else { return }
                results = found
                searchError = nil
            } catch {
                guard !Task.isCancelled else { return }
                results = []
                searchError = "No se pudo completar la búsqueda. Comprueba la conexión e inténtalo de nuevo."
            }
            isSearching = false

            #if os(iOS) || os(macOS)
            guard !Task.isCancelled, let discovery, discovery.hasMetadataProvider else {
                recordRecentQuery(trimmed)
                return
            }
            isSearchingCatalog = true
            let found = await discovery.searchCatalog(query: trimmed)
            guard !Task.isCancelled else { return }
            catalogResults = found
            isSearchingCatalog = false
            #endif
            recordRecentQuery(trimmed)
        }
    }

    /// Keep the last 8 distinct queries, newest first.
    private func recordRecentQuery(_ value: String) {
        var recents = recentQueries.filter { $0.caseInsensitiveCompare(value) != .orderedSame }
        recents.insert(value, at: 0)
        recentQueriesRaw = recents.prefix(8).joined(separator: "\n")
    }

    #if os(iOS) || os(macOS)
    /// Catalog results shelf: external titles not already in the library,
    /// plus owned ones badged so the user knows they're already there.
    private var catalogSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Catálogo")
                .font(.headline)
                .padding(.top, 8)

            LazyVGrid(
                columns: resultGridColumns,
                spacing: 20
            ) {
                ForEach(catalogResults) { item in
                    NavigationLink(value: item) {
                        CatalogCardView(
                            item: item,
                            state: discovery?.coordinator.entries.first {
                                (item.tmdbId != nil && $0.tmdbId == item.tmdbId) || $0.title == item.title
                            }?.state,
                            revealWithRow: false
                        )
                    }
                    .mareaCardButtonStyle()
                }
            }
            .padding(.horizontal, 4)
        }
    }
    #endif

    private func imageURL(for item: JellyfinMediaItem) -> URL? {
        item.artworkURL(serverURL: serverURL)
    }
}

/// Wrapping row of tappable chips (recent searches).
private struct FlowChips: View {
    let items: [String]
    let onTap: (String) -> Void

    var body: some View {
        WrapLayout(spacing: MareaTheme.Spacing.sm) {
            ForEach(items, id: \.self) { item in
                Button { onTap(item) } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "clock.arrow.circlepath")
                            .font(.caption2)
                        Text(item)
                            .lineLimit(1)
                    }
                    .font(.subheadline)
                    .padding(.horizontal, MareaTheme.Spacing.md)
                    .padding(.vertical, MareaTheme.Spacing.xs + 2)
                    .background(MareaTheme.Colors.glass, in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
    }
}
