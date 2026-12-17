import Foundation
import SwiftUI
import ThisJellyFixCore

/// One hero entry: either a library movie/series (with the episode the viewer
/// would resume, if any) or a metadata-only catalogue title that is recommended
/// to the viewer and not downloaded yet.
struct FeaturedSeries: Identifiable {
    let media: JellyfinMediaItem?
    let catalog: CatalogItem?
    let resumeEpisode: JellyfinMediaItem?
    var reason: String? = nil

    init(
        media: JellyfinMediaItem,
        resumeEpisode: JellyfinMediaItem? = nil,
        reason: String? = nil
    ) {
        self.media = media
        self.catalog = nil
        self.resumeEpisode = resumeEpisode
        self.reason = reason
    }

    init(catalog: CatalogItem, reason: String? = nil) {
        self.media = nil
        self.catalog = catalog
        self.resumeEpisode = nil
        self.reason = reason
    }

    var id: String {
        if let media { return media.id }
        if let catalog { return "catalog-\(catalog.kind.rawValue)-\(catalog.id)" }
        return "hero-unknown"
    }

    var title: String {
        media?.name ?? catalog?.title ?? ""
    }

    var overview: String? {
        media?.overview ?? catalog?.overview
    }

    var posterURL: URL? {
        catalog?.posterURL
    }

    func posterURL(serverURL: URL) -> URL? {
        media?.artworkURL(serverURL: serverURL, shape: .poster) ?? catalog?.posterURL
    }

    func artworkURL(serverURL: URL) -> URL? {
        if let media {
            if let url = JellyfinArtwork.url(
                for: media,
                serverURL: serverURL,
                shape: .landscape,
                targetWidth: 900
            ) {
                return url
            }
            if let episode = resumeEpisode,
               let url = JellyfinArtwork.url(
                   for: episode,
                   serverURL: serverURL,
                   shape: .landscape,
                   targetWidth: 900
               ) {
                return url
            }
            return media.artworkURL(serverURL: serverURL, shape: .poster)
        }
        return catalog?.backdropURL ?? catalog?.posterURL
    }

    var trailerTitle: String { title }

    var trailerTmdbId: String? {
        media?.tmdbId ?? catalog?.tmdbId
    }

    var trailerKind: CatalogItem.Kind {
        if let catalog { return catalog.kind }
        if let media { return media.type == "Movie" ? .movie : .series }
        return .series
    }

    var primaryLabel: String {
        if catalog != nil { return "Ver detalles" }
        if resumeEpisode != nil { return "Continuar" }
        return media?.type == "Movie" ? "Reproducir" : "Ver episodios"
    }

    var primaryIcon: String {
        if catalog != nil { return "info.circle.fill" }
        if resumeEpisode != nil { return "play.fill" }
        return media?.type == "Movie" ? "play.fill" : "list.bullet"
    }

    /// Year · rating · genres · kind line shown under the title. Falls back to
    /// the media kind when the server/provider has no metadata yet.
    var metadataLine: String {
        if let media {
            var parts: [String] = []
            if let year = media.year { parts.append(String(year)) }
            if let rating = media.communityRating {
                parts.append(String(format: "★ %.1f", rating))
            }
            if let genres = media.genres, !genres.isEmpty {
                parts.append(genres.prefix(2).joined(separator: ", "))
            }
            if let official = media.officialRating, !official.isEmpty {
                parts.append(official)
            }
            if parts.isEmpty {
                parts.append(media.type == "Movie" ? "Película" : "Serie")
            }
            return parts.joined(separator: " · ")
        }
        guard let catalog else { return "" }
        var parts: [String] = []
        if let year = catalog.year { parts.append(String(year)) }
        if let rating = catalog.voteAverage, rating > 0 {
            parts.append(String(format: "★ %.1f", rating))
        }
        let genres = catalog.genreIds
            .compactMap { Self.genreName(for: $0) }
            .prefix(2)
        if !genres.isEmpty {
            parts.append(genres.joined(separator: ", "))
        }
        parts.append(catalog.kind == .movie ? "Película" : "Serie")
        parts.append("Catálogo")
        return parts.joined(separator: " · ")
    }

    /// TMDB genre ids → Spanish names for the metadata line. Unknown ids are
    /// simply omitted so the line degrades cleanly.
    private static func genreName(for id: Int) -> String? {
        switch id {
        case 28: "Acción"
        case 12: "Aventura"
        case 16: "Animación"
        case 35: "Comedia"
        case 80: "Crimen"
        case 99: "Documental"
        case 18: "Drama"
        case 10751: "Familia"
        case 14: "Fantasía"
        case 36: "Historia"
        case 27: "Terror"
        case 10402: "Música"
        case 9648: "Misterio"
        case 10749: "Romance"
        case 878: "Ciencia ficción"
        case 10770: "TV"
        case 53: "Suspense"
        case 10752: "Guerra"
        case 37: "Western"
        case 10759: "Acción y aventura"
        case 10762: "Kids"
        case 10763: "Noticias"
        case 10764: "Reality"
        case 10765: "Ciencia ficción y fantasía"
        case 10766: "Telenovela"
        case 10767: "Talk show"
        case 10768: "Guerra y política"
        default: nil
        }
    }
}

/// Cinematic banner at the top of Home, featuring recommended movies/series,
/// resumable series and freshly added series.
///
/// The brand header (icon, wordmark, action pill) is part of the same
/// composition: it sits on the artwork behind a top scrim instead of in a
/// separate bar above it. Artwork, copy and actions all come from Jellyfin.
struct FeaturedHeroView<Header: View>: View {
    let items: [FeaturedSeries]
    let serverURL: URL
    /// Plays the in-progress episode / movie, or opens the series when needed.
    let onPrimaryAction: (FeaturedSeries) -> Void
    /// Opens the movie/series detail screen.
    let onMoreInfo: (FeaturedSeries) -> Void
    /// Brand header rendered inside the hero (logo, wordmark, action pill).
    @ViewBuilder let header: () -> Header
    /// Overscroll amount (points dragged past the top edge). 0 = normal state.
    /// Drives the elastic expansion inspired by Apple TV's hero overscroll.
    var overscrollAmount: CGFloat = 0

    /// Index in the looped page list (clone · real items · clone).
    @State private var pageIndex: Int?
    /// Auto-rotation pauses for people who asked the system to reduce motion.
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(
        items: [FeaturedSeries],
        serverURL: URL,
        onPrimaryAction: @escaping (FeaturedSeries) -> Void,
        onMoreInfo: @escaping (FeaturedSeries) -> Void,
        @ViewBuilder header: @escaping () -> Header,
        overscrollAmount: CGFloat = 0
    ) {
        self.items = items
        self.serverURL = serverURL
        self.onPrimaryAction = onPrimaryAction
        self.onMoreInfo = onMoreInfo
        self.header = header
        self.overscrollAmount = overscrollAmount
        // Start on the first REAL page (index 1); index 0 is the last item's
        // clone that makes swiping backwards wrap without a jump.
        _pageIndex = State(initialValue: items.count > 1 ? 1 : 0)
    }

    /// Clone at both edges so the strip never hits a hard end while swiping.
    private var loopedItems: [FeaturedSeries] {
        guard items.count > 1, let first = items.first, let last = items.last else {
            return items
        }
        return [last] + items + [first]
    }

    /// Logical item currently shown, mapped from the clone-aware page index.
    private var selectedID: String? {
        guard !items.isEmpty else { return nil }
        guard items.count > 1 else { return items.first?.id }
        let idx = pageIndex ?? 1
        if idx <= 0 { return items.last?.id }
        if idx >= items.count + 1 { return items.first?.id }
        return items[idx - 1].id
    }

    /// Overscroll actually applied: capped so a violent drag never blows the
    /// hero out of proportion, and zero for people who asked the system to
    /// reduce motion.
    private var effectiveOverscroll: CGFloat {
        reduceMotion ? 0 : min(overscrollAmount, 220)
    }

    /// Height of the hero when expanded by overscroll.
    private var expandedHeight: CGFloat {
        heroHeight + effectiveOverscroll * 0.6
    }

    var body: some View {
        if !items.isEmpty {
            ZStack(alignment: .bottom) {
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 0) {
                        ForEach(Array(loopedItems.enumerated()), id: \.offset) { _, item in
                            FeaturedHeroCard(
                                item: item,
                                imageURL: item.artworkURL(serverURL: serverURL),
                                posterURL: item.posterURL(serverURL: serverURL),
                                onPrimaryAction: { onPrimaryAction(item) },
                                onMoreInfo: { onMoreInfo(item) }
                            )
                            .containerRelativeFrame(.horizontal)
                        }
                    }
                    .scrollTargetLayout()
                }
                .scrollIndicators(.hidden)
                .scrollTargetBehavior(.paging)
                .scrollPosition(id: $pageIndex)
                .frame(height: expandedHeight)

                // Top scrim: keeps the integrated brand header and system status bar
                // legible on any artwork. Extends into the status bar on iOS edge-to-edge.
                LinearGradient(
                    stops: [
                        .init(color: .black.opacity(0.72), location: 0),
                        .init(color: .black.opacity(0.35), location: 0.55),
                        .init(color: .clear, location: 1),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 160)
                .allowsHitTesting(false)
                .ignoresSafeArea(.container, edges: .top)
                .frame(maxHeight: .infinity, alignment: .top)

                header()
                    .padding(.horizontal, MareaTheme.Spacing.lg)
                    .padding(.top, headerTopPadding)
                    .frame(maxHeight: .infinity, alignment: .top)

                if items.count > 1 {
                    pageIndicator
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.bottom, 2)
                        .padding(.top, 8)
                }
            }
            .frame(height: expandedHeight)
            // The parent home scroll view already extends under the iOS
            // status bar. Letting this nested hero ignore the safe area too
            // expands its artwork beyond its own bounds during vertical
            // scrolling, exposing the image's edge/backside.
            .clipped()
            #if os(tvOS)
            // Edge-to-edge on the TV: the artwork must reach the screen
            // sides instead of stopping at the safe-area inset.
            .ignoresSafeArea(.container, edges: [.horizontal, .top])
            #endif
            // Silent recenter when a clone at either edge settles: the user is
            // looking at the same artwork on the real page, so the jump is
            // invisible and the carousel feels infinite.
            .onChange(of: pageIndex) { _, newValue in
                guard items.count > 1, let idx = newValue else { return }
                if idx == 0 || idx == items.count + 1 {
                    let destination = idx == 0 ? items.count : 1
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(70))
                        guard pageIndex == idx else { return }
                        var transaction = Transaction()
                        transaction.disablesAnimations = true
                        withTransaction(transaction) {
                            pageIndex = destination
                        }
                    }
                }
            }
            .onChange(of: items.map(\.id)) { _, _ in
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) {
                    pageIndex = items.count > 1 ? 1 : 0
                }
            }
            // Automatic rotation advances toward the trailing clone; the
            // recenter handler silently swaps it for the real first page.
            .task(id: items.map(\.id)) {
                guard items.count > 1, !reduceMotion else { return }
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(7))
                    guard !Task.isCancelled else { break }
                    guard let current = pageIndex,
                          current >= 1, current <= items.count
                    else { continue }
                    let next = current + 1
                    withAnimation(.easeInOut(duration: 0.65)) {
                        pageIndex = next
                    }
                }
            }
        }
    }

    /// Top padding for the brand header so it clears the iOS status bar
    /// while the artwork stays edge-to-edge behind it.
    private var headerTopPadding: CGFloat {
        #if os(iOS)
        54
        #else
        MareaTheme.Spacing.sm
        #endif
    }

    private var pageIndicator: some View {
        HStack(spacing: 5) {
            ForEach(items) { item in
                Capsule()
                    .fill(item.id == selectedID ? Color.white : Color.white.opacity(0.35))
                    .frame(width: item.id == selectedID ? 18 : 6, height: 6)
                    .animation(MareaMotion.quick, value: selectedID)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(.black.opacity(0.35), in: Capsule())
        .overlay(Capsule().strokeBorder(.white.opacity(0.16), lineWidth: 0.5))
    }

    private var heroHeight: CGFloat {
        #if os(tvOS)
        // 10-foot UI: a taller, more cinematic banner.
        680
        #elseif os(macOS)
        360
        #elseif os(visionOS)
        440
        #else
        440
        #endif
    }
}

private struct FeaturedHeroCard: View {
    let item: FeaturedSeries
    let imageURL: URL?
    let posterURL: URL?
    let onPrimaryAction: () -> Void
    let onMoreInfo: () -> Void

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            MareaImageView(
                url: imageURL,
                placeholder: String(item.title.prefix(1)),
                width: 0,
                height: 0,
                fallbackURL: posterURL
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
            .contentShape(Rectangle())
            .simultaneousGesture(
                TapGesture().onEnded {
                    onMoreInfo()
                }
            )

            // Heavier at the bottom: title and actions stay legible
            // on any artwork and melt into the page background.
            LinearGradient(
                stops: [
                    .init(color: .black.opacity(0.02), location: 0),
                    .init(color: .black.opacity(0.20), location: 0.42),
                    .init(color: .black.opacity(0.80), location: 0.80),
                    .init(color: MareaTheme.Colors.background, location: 1),
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            // Keep the artwork's tap target reachable. This full-card scrim
            // sits above the image in the ZStack, so it must not intercept
            // taps intended to open the detail.
            .allowsHitTesting(false)

            VStack(spacing: 14) {
                // Clean call to action: the artwork speaks for itself, only
                // the centred icon buttons remain.
                actions
            }
            .padding(.horizontal, MareaTheme.Spacing.lg)
            .padding(.bottom, MareaTheme.Spacing.lg)
            .frame(maxWidth: .infinity)
        }
        .accessibilityElement(children: .contain)
    }

    /// Icon-only actions centred in the hero, leaving the artwork and copy
    /// clean. Side by side when possible; stacked only if space is tight.
    private var actions: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 14) {
                primaryActionButton
                trailerButton
            }
            VStack(spacing: 10) {
                primaryActionButton
                trailerButton
            }
        }
    }

    private var trailerButton: some View {
        YouTubeTrailerButton(
            title: item.trailerTitle,
            tmdbId: item.trailerTmdbId,
            kind: item.trailerKind,
            iconOnly: true
        )
    }

    private var primaryActionButton: some View {
        Button(action: onPrimaryAction) {
            Image(systemName: item.primaryIcon)
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 46, height: 46)
                .background(MareaTheme.Colors.accent, in: Circle())
                .shadow(color: MareaTheme.Colors.accent.opacity(0.35), radius: 8, y: 3)
                .contentShape(Circle())
        }
        .mareaCardButtonStyle()
        .accessibilityLabel(item.primaryLabel)
    }
}
