import SwiftUI
import ThisJellyFixCore
#if os(iOS) || os(macOS)
import ThisJellyFixDiscovery
#endif

struct HomeView: View {
    let libraryModel: LibraryModel
    let serverURL: URL
    let token: String
    let userId: String
    let userName: String
    let onLogout: () -> Void

    /// Episode or movie tapped on a card — played directly, without pushing DetailView.
    @State private var directItem: JellyfinMediaItem?
    /// nil = discovery not configured (or tvOS/visionOS) → rows never render.
    @Environment(DiscoveryModel.self) private var discovery: DiscoveryModel?
    /// Programmatic navigation path: Handoff resolution injects an item here so
    /// the NavigationStack pushes the DetailView immediately.
    @State private var navigationPath = NavigationPath()
    /// Overscroll amount dragged past the top edge of the home scroll. Drives
    /// the elastic hero expansion inspired by Apple TV.
    @State private var heroOverscroll: CGFloat = 0
    /// Named coordinate space of the home scroll, used to read its offset.
    private static let scrollSpace = "homeScroll"

    var body: some View {
        #if os(macOS)
        sidebarLayout
        #else
        NavigationStack(path: $navigationPath) {
            scrollContent
                .toolbar(.hidden, for: .navigationBar)
                .navigationDestination(for: JellyfinMediaItem.self) { item in
                    detailDestination(for: item)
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
                .navigationDestination(for: CategoryChip.self) { chip in
                    LibraryGridView(
                        title: chip.title,
                        parentId: chip.parentId,
                        includeTypes: chip.includeTypes,
                        serverURL: serverURL,
                        token: token,
                        userId: userId
                    )
                }
                #endif
        }
        // The Home ScrollView draws its artwork edge-to-edge, but the
        // NavigationStack otherwise keeps its content below the top safe area.
        // Ignore that inset at the stack level as well so the Hero's image and
        // scrim fill the region behind the status bar.
        .ignoresSafeArea(.container, edges: .top)
        .toolbar(.hidden, for: .navigationBar)
        // Publish a Handoff activity so the user can continue browsing on
        // another Apple device. YIELDS while playback owns Handoff (two
        // eligible activities competing is how the Mac Dock advertised
        // "browsing" instead of "playing") AND while any detail screen is on
        // top — DetailView claims the slot via onAppear (counted in
        // HandoffCenter, so taps, handoff pushes and nested stacks all work).
        // Catalog pushes keep browsing: CatalogDetailView publishes nothing.
        .userActivity(
            HandoffActivity.browsing,
            isActive: HandoffCenter.shared.shouldPublishBrowsing
        ) { activity in
            activity.title = "Explorando la biblioteca"
            activity.isEligibleForHandoff = true
            activity.isEligibleForSearch  = false
        }
        // m7: the destination builder READS pendingNavigationPosition without
        // clearing (side effects there raced SwiftUI's re-evaluations). The
        // value normally dies at DetailView read time (onHandoffConsumed);
        // this is the belt-and-braces clear when the stack empties.
        .onChange(of: navigationPath) { _, path in
            if path.isEmpty { libraryModel.pendingNavigationPosition = nil }
        }
        // React to a Handoff-resolved item coming from LibraryModel.
        .onChange(of: libraryModel.pendingNavigationItem) { _, item in
            guard let item else { return }
            navigationPath.append(item)
            libraryModel.pendingNavigationItem = nil
        }
        // C3: if the intent landed BEFORE this stack subscribed (cold launch),
        // onChange never fires for a value already set — consume it here too.
        .onAppear {
            guard let item = libraryModel.pendingNavigationItem else { return }
            TJFLog("handoff: ios consumed pre-subscription item \(item.name)")
            navigationPath.append(item)
            libraryModel.pendingNavigationItem = nil
        }
        #endif
    }

    /// Shared DetailView factory: hands over the Handoff position.
    /// m7: READ-only — the builder runs on every SwiftUI re-evaluation, so
    /// clearing here could instantiate DetailView with nil on a second pass
    /// and kill the autoplay. Cleared on stack pop instead.
    private func detailDestination(for item: JellyfinMediaItem) -> DetailView {
        return DetailView(
            item: item, serverURL: serverURL, token: token, userId: userId,
            onPlayerDismiss: { Task {
                // Wait for the async reportStopped HTTP request to land
                // before re-fetching, otherwise the server has no progress yet.
                // Only the resume row changes after playback, so refresh
                // just that row instead of re-running the whole library load.
                try? await Task.sleep(for: .seconds(2))
                await libraryModel.refreshResume(force: true)
            } },
            onOpenRelated: { related in
                if !navigationPath.isEmpty { navigationPath.removeLast() }
                navigationPath.append(related)
            },
            handoffPosition: libraryModel.pendingNavigationPosition,
            onHandoffConsumed: { libraryModel.pendingNavigationPosition = nil }
        )
    }

    // MARK: - macOS Sidebar

    #if os(macOS)
    @State private var selectedTab: MareaTab = .home

    private var sidebarSelection: Binding<MareaTab?> {
        Binding(
            get: { selectedTab },
            set: { if let newValue = $0 { selectedTab = newValue } }
        )
    }

    /// Sidebar row: the label text keeps the native colour, the icon carries
    /// the app's Crimson Frame identity.
    private func sidebarLabel(_ tab: MareaTab) -> some View {
        Label {
            Text(tab.label)
        } icon: {
            Image(systemName: tab.icon)
                .foregroundStyle(MareaTheme.Colors.crimsonFrame)
        }
    }

    private var sidebarLayout: some View {
        // macOS: the player is a ZStack sibling inside the DETAIL column, so it
        // can never paint over the sidebar. While it's up the sidebar collapses
        // to .detailOnly (restored on dismiss) — SplitViewState explains why.
        @Bindable var split = SplitViewState.shared
        return NavigationSplitView(columnVisibility: $split.visibility) {
            List(selection: sidebarSelection) {
                Section("Biblioteca") {
                    ForEach([MareaTab.home, .explore, .saved], id: \.self) { tab in
                        sidebarLabel(tab)
                            .tag(tab)
                    }
                }

                Section("Buscar") {
                    sidebarLabel(.search)
                        .tag(MareaTab.search)
                        // First tap selects search; a second tap focuses the
                        // field. No selection guard: on a double-click the
                        // List may not have committed the selection yet.
                        .simultaneousGesture(
                            TapGesture(count: 2).onEnded {
                                SearchFocusCenter.shared.request()
                            }
                        )
                }
            }
            .listStyle(.sidebar)
            // Cuenta lives on the avatar pill (HomeActionPill), not here.
            .scrollContentBackground(.hidden)
            .background {
                if #available(macOS 26, *) {
                    Rectangle()
                        .glassEffect(.regular, in: Rectangle())
                        .ignoresSafeArea()
                } else {
                    MareaTheme.Colors.glass
                        .ignoresSafeArea()
                }
            }
            // Preserve the native selection shape while bringing its tint in
            // line with the Crimson Frame accent.
            .tint(MareaTheme.Colors.crimsonFrame)
            .navigationTitle("THISFRAME")
            .navigationSplitViewColumnWidth(min: 190, ideal: 230, max: 280)
        } detail: {
            macTabContent(selectedTab)
                .id(selectedTab)
        }
        .navigationSplitViewStyle(.balanced)
        // ⌘, (posted by the macOS app's commands) opens the account settings.
        .onReceive(NotificationCenter.default.publisher(for: .tjfOpenSettings)) { _ in
            selectedTab = .profile
        }
        // React to a Handoff-resolved item: push it into the mac home stack.
        // (The iOS branch has its own copy inside NavigationStack; mac had NONE
        // — accepting a Handoff on the Mac navigated nowhere.)
        .onChange(of: libraryModel.pendingNavigationItem) { _, item in
            guard let item else { return }
            // Only the home detail stack is bound to navigationPath.
            selectedTab = .home
            navigationPath.append(item)
            libraryModel.pendingNavigationItem = nil
            TJFLog("handoff: mac pushed \(item.name) onto navigationPath")
        }
        // C3: cold launch can set the intent before the consumer subscribes —
        // an already-set value never triggers onChange. Consume on appear too.
        .onAppear {
            guard let item = libraryModel.pendingNavigationItem else { return }
            TJFLog("handoff: mac consumed pre-subscription item \(item.name)")
            selectedTab = .home
            navigationPath.append(item)
            libraryModel.pendingNavigationItem = nil
        }
    }

    @ViewBuilder
    private func macTabContent(_ tab: MareaTab) -> some View {
        switch tab {
        case .home:
            // Programmatic path so the mac handoff can push DetailView too —
            // the consumer lives on sidebarLayout (mac used to drop
            // pendingNavigationItem on the floor: nothing navigated).
            NavigationStack(path: $navigationPath) {
                scrollContent
                    .navigationDestination(for: JellyfinMediaItem.self) { item in
                        detailDestination(for: item)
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
                    .navigationDestination(for: CategoryChip.self) { chip in
                        LibraryGridView(
                            title: chip.title,
                            parentId: chip.parentId,
                            includeTypes: chip.includeTypes,
                            serverURL: serverURL,
                            token: token,
                            userId: userId
                        )
                    }
                    #endif
            }
            // m7 (mac mirror): belt-and-braces clear when the stack empties —
            // DetailView normally consumes the position at read time.
            .onChange(of: navigationPath) { _, path in
                if path.isEmpty { libraryModel.pendingNavigationPosition = nil }
            }
        case .search:
            SearchView(serverURL: serverURL, token: token, userId: userId)
        case .explore:
            ExploreView(
                libraryModel: libraryModel,
                serverURL: serverURL,
                token: token,
                userId: userId
            )
        case .saved:
            SavedView(
                serverURL: serverURL,
                token: token,
                userId: userId
            )
        case .profile:
            ProfileView(userName: userName, onLogout: onLogout, serverURL: serverURL, token: token, userId: userId)
        }
    }
    #endif

    // MARK: - Scroll Content (shared)

    #if os(iOS) || os(macOS)
    /// Trending shelves — nil discovery (tvOS/visionOS or no config) = empty.
    @ViewBuilder
    private var trendingShelf: some View {
        if let discovery {
            ForEach(discovery.trendingRows) { row in
                DiscoveryRowView(row: row, discovery: discovery)
            }
        }
    }

    /// Homogeneous "para ti" shelves (series/movies/anime kept apart).
    @ViewBuilder
    private var forYouShelf: some View {
        if let discovery {
            ForEach(discovery.forYouRows) { row in
                DiscoveryRowView(row: row, discovery: discovery)
            }
        }
    }
    #endif

    private var scrollContent: some View {
        // Resume ids feed the card badges ("Siguiente episodio") on every row.
        let resumeIds = Set(
            libraryModel.rows.first(where: { $0.title == "Estás viendo" })?.items.map(\.id) ?? []
        )
        #if os(iOS) || os(macOS)
        let picks = LibraryRecommender.recommend(from: libraryModel.allItems)
        #endif
        let scroll = ScrollView {
            ZStack(alignment: .top) {
                VStack(alignment: .leading, spacing: MareaTheme.Spacing.lg) {
                    // E4: dead token — the retry button can never succeed, so the
                    // banner (and the empty-state button) offer a real way out.
                    if libraryModel.sessionExpired {
                        HStack(spacing: 12) {
                            Label("Sesión expirada", systemImage: "person.crop.circle.badge.exclamationmark")
                                .foregroundStyle(.orange)
                            Spacer()
                            Button("Cerrar sesión", action: onLogout)
                                .buttonStyle(.bordered)
                                .tint(MareaTheme.Colors.accent)
                        }
                        .padding(.horizontal, MareaTheme.Spacing.xl)
                    }

                    if libraryModel.isLoading && libraryModel.rows.isEmpty {
                        // Shimmering placeholders shaped like the real content —
                        // the layout is already there when the rows land.
                        VStack(alignment: .leading, spacing: MareaTheme.Spacing.lg) {
                            SkeletonRowView()
                            SkeletonRowView()
                            SkeletonRowView()
                        }
                        .padding(.top, MareaTheme.Spacing.lg)
                    } else if let error = libraryModel.errorMessage, libraryModel.rows.isEmpty {
                        VStack(spacing: 16) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.largeTitle)
                                .foregroundStyle(.orange)
                            Text(error)
                                .multilineTextAlignment(.center)
                            if libraryModel.sessionExpired {
                                Button("Cerrar sesión", action: onLogout)
                                    .buttonStyle(.borderedProminent)
                                    .tint(MareaTheme.Colors.accent)
                            } else {
                                Button("Reintentar") { Task { await libraryModel.load() } }
                                    .buttonStyle(.borderedProminent)
                                    .tint(MareaTheme.Colors.accent)
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.top, 60)
                    } else {
                        if !heroSeries.isEmpty {
                            FeaturedHeroView(
                                items: heroSeries,
                                serverURL: serverURL,
                                onPrimaryAction: openHero,
                                onMoreInfo: openHeroDetail,
                                header: { heroHeader(onArtwork: true) },
                                overscrollAmount: heroOverscroll
                            )
                        } else {
                            heroHeader(onArtwork: false)
                                .padding(.horizontal, MareaTheme.Spacing.lg)
                                .padding(.top, MareaTheme.Spacing.sm)
                        }

                        #if os(iOS) || os(macOS)
                        if libraryModel.rows.isEmpty {
                            trendingShelf
                            categoryChips
                        }
                        #endif

                        let homeRows = libraryModel.rows.filter { $0.title == "Estás viendo" }
                            + libraryModel.rows.filter { $0.title != "Estás viendo" }
                        ForEach(Array(homeRows.enumerated()), id: \.element.id) { index, row in
                            RowSection(
                                title: displayTitle(for: row.title),
                                items: row.items,
                                wide: row.title == "Estás viendo",
                                badgeFor: {
                                    CardBadge.badge(
                                        for: $0,
                                        resumeItems: resumeIds,
                                        verifiedNewSeasonIDs: libraryModel.verifiedNewSeasonIDs
                                    )
                                },
                                imageURL: { libraryModel.imageURL(for: $0, wide: row.title == "Estás viendo") },
                                fallbackImageURL: row.title == "Estás viendo"
                                    ? { libraryModel.posterURL(for: $0) }
                                    : nil,
                                onPlayDirect: { item in directItem = item },
                                onSeeAll: seeAllAction(for: row.title),
                                animatesEntrance: !libraryModel.hasLoaded
                            )

                            // Keep the editorial order of the reference: local
                            // picks and fresh trending content both sit high, just
                            // after the continue-watching shelf.
                            #if os(iOS) || os(macOS)
                            if index == 0 {
                                // Apple TV-style hierarchy: resume the current
                                // watchlist directly under the featured artwork,
                                // then browse categories and recommendations.
                                categoryChips
                                if !picks.isEmpty {
                                    recommendationsRow(picks, resumeIds: resumeIds)
                                }
                                trendingShelf
                            }
                            #endif
                        }

                        #if os(iOS) || os(macOS)
                        if libraryModel.rows.isEmpty && !picks.isEmpty {
                            recommendationsRow(picks, resumeIds: resumeIds)
                        }
                        #endif
                    }

                    // "Para ti" shelves: homogeneous rows after the library.
                    #if os(iOS) || os(macOS)
                    forYouShelf
                    #endif
                }
                // Counter the rubber-band translation so the hero stays anchored
                // to the top edge while it expands: no empty gap above it. At
                // rest (or while scrolling normally) the value is 0.
                .offset(y: -heroOverscroll)
            }
            .background {
                // Reads the content's top edge relative to the scroll view.
                // At rest at the top it is 0; dragging past the top edge makes
                // it positive (elastic overscroll). iOS 17 / macOS 14 safe.
                // Sits OUTSIDE the counter-offset on purpose: measuring the
                // offset view would cancel itself into a feedback loop.
                GeometryReader { proxy in
                    Color.clear.preference(
                        key: ScrollOffsetKey.self,
                        value: proxy.frame(in: .named(Self.scrollSpace)).minY
                    )
                }
            }
        }
        let monitoredScroll: AnyView
        if #available(iOS 18, macOS 15, tvOS 18, visionOS 2, *) {
            // Read the native rubber-band offset directly. Preference frames
            // can stay pinned to the scroll content's layout origin while the
            // rendered content is being stretched, which leaves a black gap.
            monitoredScroll = AnyView(
                scroll
                    .onScrollGeometryChange(for: CGFloat.self) { geometry in
                        max(0, geometry.contentInsets.top - geometry.contentOffset.y)
                    } action: { _, pull in
                        updateHeroOverscroll(pull)
                    }
            )
        } else {
            monitoredScroll = AnyView(
                scroll
                    .coordinateSpace(name: Self.scrollSpace)
                    .onPreferenceChange(ScrollOffsetKey.self) { value in
                        updateHeroOverscroll(value)
                    }
            )
        }
        let base = monitoredScroll
            .background(MareaTheme.Colors.background)
            // The pull gesture is gone on purpose: freshness is automatic on
            // appear and the header button is the explicit fallback.
            .onAppear {
                Task {
                    await libraryModel.refreshIfStale()
                    // Refresh resume whenever Home reappears (tab switch, pop back
                    // from DetailView) so "Estás viendo" is never stale.
                    await libraryModel.refreshResume()
                }
            }

        #if os(macOS)
        return base.overlay {
            if let directItem {
                DirectPlayer(
                    item: directItem,
                    serverURL: serverURL,
                    token: token,
                    userId: userId,
                    onClosed: closeDirectPlayer,
                    onOpenRelated: openRelatedFromDirectPlayer
                )
                .ignoresSafeArea()
            }
        }
        // Same rule as the DetailView player: this overlay sits inside the
        // split view's detail column, so the sidebar must collapse while a
        // direct-from-home playback covers the window (SplitViewState).
        .onChange(of: directItem) { _, item in
            if item != nil {
                SplitViewState.shared.collapseForPlayer()
            } else {
                SplitViewState.shared.restore()
            }
        }
        #else
        let configuredBase = base
            #if os(iOS)
            .ignoresSafeArea(.container, edges: .top)
            #endif

        return configuredBase.fullScreenCover(item: $directItem) { item in
            DirectPlayer(
                item: item,
                serverURL: serverURL,
                token: token,
                userId: userId,
                onClosed: closeDirectPlayer,
                onOpenRelated: openRelatedFromDirectPlayer
            )
        }
        #endif
    }

    // MARK: - Premium home pieces

    /// Brand header integrated into the hero artwork. The action pill is the
    /// same real one used before (settings, downloads) — only its
    /// placement moved, so nothing here is decorative.
    private func heroHeader(onArtwork: Bool) -> some View {
        HStack(spacing: 11) {
            #if !os(macOS)
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 0) {
                    Text("This")
                        .font(.title.bold())
                        .foregroundStyle(onArtwork ? Color.white : Color.primary)
                    Text("Frame")
                        .font(.title.bold())
                        .foregroundStyle(MareaTheme.Colors.crimsonFrame)
                }
                Text("Inicio")
                    .font(.headline)
                    .foregroundStyle(onArtwork ? Color.white.opacity(0.68) : Color.secondary)
            }
            #endif

            Spacer()

            HomeActionPill(
                userName: userName,
                serverURL: serverURL,
                token: token,
                userId: userId,
                onLogout: onLogout
            )
        }
    }

    /// Movies and series that can carry the banner: resumable series lead,
    /// then local recommendations (with their real metadata), then newly
    /// added series from the server rows. Every entry maps to a Jellyfin item.
    private var heroSeries: [FeaturedSeries] {
        let resumeRows = ["Estás viendo", "Nuevos episodios"]
        let resumeEpisodes = resumeRows
            .compactMap { title in libraryModel.rows.first(where: { $0.title == title }) }
            .flatMap(\.items)
            .filter { $0.type == "Episode" && $0.resumePositionSeconds != nil }

        var result: [FeaturedSeries] = []
        var seen = Set<String>()

        func append(
            _ media: JellyfinMediaItem,
            resumeEpisode: JellyfinMediaItem? = nil,
            reason: String?
        ) {
            guard media.type == "Movie" || media.type == "Series" else { return }
            guard seen.insert(media.id).inserted else { return }
            guard media.hasImage
                || !(media.backdropImageTags ?? []).isEmpty
                || resumeEpisode != nil
            else { return }
            result.append(FeaturedSeries(
                media: media,
                resumeEpisode: resumeEpisode,
                reason: reason
            ))
        }

        // 1. Series the viewer is already watching (most immediate action).
        for episode in resumeEpisodes where result.count < 2 {
            guard let series = libraryModel.allItems.first(where: {
                $0.type == "Series" && $0.name == episode.seriesName
            }) else { continue }
            append(series, resumeEpisode: episode, reason: "Continuar viendo")
        }

        // 2. Local recommendations — movies and series, with metadata.
        #if os(iOS) || os(macOS)
        for pick in LibraryRecommender.recommend(from: libraryModel.allItems) where result.count < 4 {
            append(pick.item, reason: "Recomendado para ti")
        }
        #endif

        // 3. Catalogue recommendations: titles the viewer does NOT own yet.
        //    Metadata-only entries carry the same hero treatment (overview,
        //    rating, genres, trailer) and open CatalogDetailView.
        #if os(iOS) || os(macOS)
        if let discovery {
            let catalogue = (discovery.forYouRows + discovery.trendingRows)
                .flatMap(\.items)
                .filter { $0.jellyfinId == nil }
            for entry in catalogue where result.count < 4 {
                guard !seen.contains(entry.id) else { continue }
                seen.insert(entry.id)
                result.append(FeaturedSeries(catalog: entry, reason: "Del catálogo"))
            }
        }
        #endif

        // 4. Newest / recently added series from the server rows.
        for title in ["Últimos agregados", "Series", "Visto recientemente"] {
            guard result.count < 5,
                  let row = libraryModel.rows.first(where: { $0.title == title }) else { continue }
            for series in row.items where result.count < 5 {
                append(
                    series,
                    resumeEpisode: resumeEpisodes.first(where: { $0.seriesName == series.name }),
                    reason: "Serie nueva"
                )
            }
        }

        return result
    }

    private func openHero(_ item: FeaturedSeries) {
        if let catalog = item.catalog {
            #if os(iOS) || os(macOS)
            navigationPath.append(catalog)
            #endif
            return
        }
        guard let media = item.media else { return }
        if let episode = item.resumeEpisode {
            directItem = episode
        } else {
            // Movies open their detail screen too (cast, synopsis, actions),
            // exactly like series: the hero never starts a video by itself.
            navigationPath.append(media)
        }
    }

    private func openHeroDetail(_ item: FeaturedSeries) {
        if let catalog = item.catalog {
            #if os(iOS) || os(macOS)
            navigationPath.append(catalog)
            #endif
            return
        }
        if let media = item.media {
            navigationPath.append(media)
        }
    }

    private func displayTitle(for rowTitle: String) -> String {
        rowTitle == "Estás viendo" ? "Continuar viendo" : rowTitle
    }

    #if os(iOS) || os(macOS)
    private func recommendationsRow(
        _ picks: [LibraryRecommendation],
        resumeIds: Set<String>
    ) -> some View {
        RowSection(
            title: "Recomendado para ti",
            items: picks.map(\.item),
            badgeFor: {
                CardBadge.badge(
                    for: $0,
                    resumeItems: resumeIds,
                    verifiedNewSeasonIDs: libraryModel.verifiedNewSeasonIDs
                )
            },
            imageURL: { libraryModel.imageURL(for: $0, wide: false) },
            onPlayDirect: { item in directItem = item },
            subtitle: picks.first?.reason,
            animatesEntrance: !libraryModel.hasLoaded
        )
    }

    /// Netflix-style category chips (Películas, Series, …) — each opens the
    /// paginated grid for that server view.
    private var categoryChips: some View {
        Group {
            if !libraryModel.categoryChips.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: MareaTheme.Spacing.sm) {
                        ForEach(libraryModel.categoryChips) { chip in
                            NavigationLink(value: chip) {
                                ChipView(title: chip.title)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, MareaTheme.Spacing.xl)
                }
                #if os(tvOS)
                // PX-02: the chip strip is a focus section of its own.
                .focusSection()
                #endif
            }
        }
    }

    #endif

    /// "Ver todo" target for a row backed by a server view. Rows without a
    /// matching category (resume, recently-watched) get no link. tvOS and
    /// visionOS have no LibraryGridView — always nil there.
    private func seeAllAction(for rowTitle: String) -> (() -> Void)? {
        #if os(iOS) || os(macOS)
        guard let chip = libraryModel.categoryChips.first(where: { $0.id == rowTitle }) else {
            return nil
        }
        return { navigationPath.append(chip) }
        #else
        return nil
        #endif
    }

    /// Big featured carousel on top of Home — up to 5 hero cards, swipable,
    /// with a "Reproducir" CTA that resumes playback directly.
    /// Player dismissed: back to this screen, then refresh progress rows
    /// once the reportStopped request has had time to land.
    private func updateHeroOverscroll(_ value: CGFloat) {
        let pull = max(0, value)
        if pull == 0, heroOverscroll > 0 {
            // Let the composition settle back with the same spring as the
            // platform's rubber band.
            withAnimation(MareaMotion.standard) { heroOverscroll = 0 }
        } else {
            // Follow the live pull directly; the hero applies its own bounded
            // visual response so large drags remain controlled.
            heroOverscroll = pull
        }
    }

    private func closeDirectPlayer() {
        directItem = nil
        Task {
            try? await Task.sleep(for: .seconds(2))
            await libraryModel.refreshResume(force: true)
        }
    }

    private func openRelatedFromDirectPlayer(_ item: JellyfinMediaItem) {
        directItem = nil
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(250))
            navigationPath.append(item)
        }
    }
}
