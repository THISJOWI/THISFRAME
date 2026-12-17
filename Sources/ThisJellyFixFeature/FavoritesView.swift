import SwiftUI
import ThisJellyFixCore
import ThisJellyFixNetworking

struct FavoritesView: View {
    let serverURL: URL
    let token: String
    let userId: String
    /// Embedded in Profile & Settings: no NavigationStack/ScrollView of its
    /// own, so the host screen owns scrolling and navigation.
    var embedded: Bool = false

    @State private var favoriteMovies: [JellyfinMediaItem] = []
    @State private var favoriteSeries: [JellyfinMediaItem] = []
    @State private var isLoading = true
    @State private var errorMessage: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let libraryClient: any JellyfinLibraryProviding

    init(
        serverURL: URL,
        token: String,
        userId: String,
        embedded: Bool = false,
        libraryClient: any JellyfinLibraryProviding = JellyfinLibraryClient()
    ) {
        self.serverURL = serverURL
        self.token = token
        self.userId = userId
        self.embedded = embedded
        self.libraryClient = libraryClient
    }

    var body: some View {
        if embedded {
            content
                .navigationDestination(for: JellyfinMediaItem.self) { item in
                    DetailView(
                        item: item,
                        serverURL: serverURL,
                        token: token,
                        userId: userId
                    )
                }
                .task { await loadFavorites() }
        } else {
            NavigationStack {
                ScrollView {
                    content
                }
                .background(MareaTheme.Colors.background)
                .refreshable { await loadFavorites() }
                .navigationTitle("Favoritos")
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .navigationDestination(for: JellyfinMediaItem.self) { item in
                    DetailView(
                        item: item,
                        serverURL: serverURL,
                        token: token,
                        userId: userId
                    )
                }
                .task { await loadFavorites() }
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        Group {
            if isLoading {
                ProgressView("Cargando favoritos…")
                    .frame(maxWidth: .infinity)
                    .padding(.top, embedded ? 36 : 80)
            } else if let errorMessage {
                VStack(spacing: 12) {
                    Image(systemName: "wifi.exclamationmark")
                        .font(.system(size: 38))
                        .foregroundStyle(.secondary)
                    Text(errorMessage)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    Button("Reintentar") { Task { await loadFavorites() } }
                        .buttonStyle(.bordered)
                        .tint(MareaTheme.Colors.accent)
                }
                .frame(maxWidth: .infinity)
                .padding(.top, embedded ? 36 : 80)
            } else if favoriteMovies.isEmpty && favoriteSeries.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "heart.slash")
                        .font(.system(size: 44))
                        .foregroundStyle(MareaTheme.Colors.accent.opacity(0.6))
                    Text("Sin favoritos aún")
                        .font(.headline)
                        .foregroundStyle(.secondary)
                    Text("Marca contenido como favorito en Jellyfin")
                        .font(.subheadline)
                        .foregroundStyle(.tertiary)
                }
                .frame(maxWidth: .infinity)
                .padding(.top, embedded ? 36 : 80)
            } else {
                VStack(alignment: .leading, spacing: MareaTheme.Spacing.lg) {
                    if !favoriteSeries.isEmpty {
                        favoritesSection(
                            title: "Series",
                            icon: "tv",
                            items: favoriteSeries,
                            accent: MareaTheme.Colors.accent
                        )
                    }
                    if !favoriteMovies.isEmpty {
                        favoritesSection(
                            title: "Películas",
                            icon: "film",
                            items: favoriteMovies,
                            accent: MareaTheme.Colors.crimsonFrame
                        )
                    }
                }
            }
        }
        .padding(.horizontal, MareaTheme.Spacing.md)
        .padding(.top, embedded ? 12 : 16)
        .padding(.bottom, embedded ? 24 : 16)
    }

    private func favoritesSection(
        title: String,
        icon: String,
        items: [JellyfinMediaItem],
        accent: Color
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(accent)
                Text(title)
                    .font(.title3.bold())
                Text("\(items.count)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(MareaTheme.Colors.surface, in: Capsule())
                Spacer()
            }

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 10) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { _, item in
                        NavigationLink(value: item) {
                            MediaCardView(
                                item: item,
                                imageURL: imageURL(for: item),
                                // Cards appear already in place while scrolling.
                                revealWithRow: false
                            )
                        }
                        .mareaCardButtonStyle()
                        .scrollTransition(.interactive, axis: .horizontal) { content, phase in
                            content
                                .scaleEffect(reduceMotion || phase.isIdentity ? 1 : 0.955)
                                .opacity(phase.isIdentity ? 1 : 0.82)
                        }
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.viewAligned)
            .scrollClipDisabled()
        }
    }

    private func loadFavorites() async {
        isLoading = true
        defer { isLoading = false }

        do {
            async let moviesTask = libraryClient.fetchItems(
                userId: userId, serverURL: serverURL, token: token,
                parentId: nil, includeTypes: "Movie",
                limit: 30, orderBy: "DateCreated", filters: "IsFavorite"
            )
            async let seriesTask = libraryClient.fetchItems(
                userId: userId, serverURL: serverURL, token: token,
                parentId: nil, includeTypes: "Series",
                limit: 30, orderBy: "DateCreated", filters: "IsFavorite"
            )

            let (movies, series) = try await (moviesTask, seriesTask)
            // No global animation here: a `withAnimation` around the whole
            // assignment re-animates every card in the strip.
            favoriteMovies = movies
            favoriteSeries = series
            errorMessage = nil
        } catch {
            errorMessage = "No se pudieron cargar los favoritos. Comprueba la conexión e inténtalo de nuevo."
        }
    }

    private func imageURL(for item: JellyfinMediaItem) -> URL? {
        item.artworkURL(serverURL: serverURL)
    }
}
