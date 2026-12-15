#if os(iOS) || os(macOS)
import SwiftUI
import ThisJellyFixCore
import ThisJellyFixDiscovery

/// Detail screen for a catalogue item that is NOT in the Jellyfin library.
///
/// It mirrors the library `DetailView`: same immersive backdrop hero, scrim,
/// typography and metadata line. Only the primary action changes with state
/// (already owned → nothing to request; queue → status; otherwise request).
struct CatalogDetailView: View {
    let item: CatalogItem
    /// Jellyfin connection, when the caller has one: needed to add the title
    /// to a playlist (or to request its download from a list).
    var serverURL: URL? = nil
    var token: String? = nil
    var userId: String? = nil
    @Environment(DiscoveryModel.self) private var discovery: DiscoveryModel?
    @Environment(\.dismiss) private var dismiss

    @State private var showOptions = false
    @State private var showAddToList = false
    @State private var isSubmitting = false
    @State private var errorMessage: String?
    @State private var confirmingRemove = false
    /// Cast and crew from TMDB, so catalogue-only titles show the same row
    /// as library ones. Empty when no metadata provider is configured.
    @State private var credits: [CreditPerson] = []
    /// Transient explanation under the provider info button.
    @State private var showProviderHint = false
    @State private var overscroll: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let scrollSpace = "catalogDetailScroll"

    private var state: DownloadState? {
        discovery?.coordinator.entries.first { entry in
            (entry.tmdbId != nil && entry.tmdbId == item.tmdbId) || entry.title == item.title
        }?.state
    }

    private var hasActiveDownload: Bool {
        guard let state else { return false }
        return state.isFinished == false || state == .available
    }

    var body: some View {
        let scroll = ScrollView {
            ZStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 20) {
                    hero

                    VStack(alignment: .leading, spacing: 16) {
                        if let errorMessage {
                            Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                                .font(.footnote)
                                .foregroundStyle(.orange)
                        }
                        if let state, !item.isInLibrary, hasActiveDownload {
                            activeDownload(state)
                        }
                        if let overview = item.overview, !overview.isEmpty {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("Sinopsis").font(.headline)
                                Text(overview)
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                        }

                        CreditsRowView(title: "Reparto", people: credits)
                    }
                    .padding(.horizontal, 24)
                    .padding(.bottom, 24)
                }
                .offset(y: -overscroll)
            }
            .background {
                GeometryReader { proxy in
                    Color.clear.preference(
                        key: ScrollOffsetKey.self,
                        value: proxy.frame(in: .named(Self.scrollSpace)).minY
                    )
                }
            }
        }
        // Inside a ViewBuilder an `if` is a view branch, so the assignments
        // cannot live there: build the AnyView in a plain closure instead.
        let observedScroll: AnyView = {
            if #available(iOS 18, macOS 15, *) {
                return AnyView(
                    scroll.onScrollGeometryChange(for: CGFloat.self) { geometry in
                        max(0, geometry.contentInsets.top - geometry.contentOffset.y)
                    } action: { _, pull in
                        updateOverscroll(pull)
                    }
                )
            } else {
                return AnyView(
                    scroll
                        .coordinateSpace(name: Self.scrollSpace)
                        .onPreferenceChange(ScrollOffsetKey.self) { value in
                            updateOverscroll(value)
                        }
                )
            }
        }()
        observedScroll
        .background(MareaTheme.Colors.background)
        .ignoresSafeArea(edges: .top)
        .refreshable {
            // The download state lives in the service, not in this view:
            // re-reading it is what makes the button honest again.
            await discovery?.refreshDownloads()
        }
        .task { await loadCredits() }
        .navigationTitle("")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        #endif
        .sheet(isPresented: $showOptions) {
            DownloadOptionsSheet(item: item) { options in
                Task { await submit(options: options) }
            }
        }
        .sheet(isPresented: $showAddToList) {
            if let serverURL, let token, let userId {
                AddToPlaylistPickerView(
                    itemId: item.jellyfinId ?? "",
                    serverURL: serverURL,
                    token: token,
                    userId: userId,
                    // Catalogue-only title: the list choice requests the
                    // download instead of adding an unknown id.
                    onRequestDownload: item.isInLibrary ? nil : { try await requestDownload() }
                )
            }
        }
        .alert("¿Quitar de la cola?", isPresented: $confirmingRemove) {
            Button("Quitar", role: .destructive) { Task { await remove() } }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("Se eliminará la entrada de Radarr/Sonarr. Los archivos ya descargados no se borran.")
        }
    }

    private func updateOverscroll(_ value: CGFloat) {
        let pull = max(0, value)
        if pull == 0, overscroll > 0 {
            withAnimation(MareaMotion.standard) { overscroll = 0 }
        } else {
            overscroll = pull
        }
    }

    // MARK: - Hero

    /// Same composition as the library detail: full-bleed artwork, bottom
    /// scrim melting into the app background, eyebrow + heavy title + metadata
    /// + actions anchored bottom-leading.
    private var hero: some View {
        let pull = reduceMotion ? 0 : min(overscroll, 220)
        let expandedHeroHeight = heroHeight + pull * 0.6

        return GeometryReader { proxy in
            ZStack(alignment: .bottomLeading) {
                MareaImageView(
                    url: item.backdropURL ?? item.posterURL,
                    placeholder: String(item.title.prefix(1)),
                    width: 0,
                    height: 0,
                    fallbackURL: item.posterURL
                )

                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0),
                        .init(color: .black.opacity(0.12), location: 0.38),
                        .init(color: .black.opacity(0.62), location: 0.72),
                        .init(color: .black.opacity(0.92), location: 0.9),
                        .init(color: MareaTheme.Colors.background, location: 1),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )

                VStack(alignment: .leading, spacing: 14) {
                    Text(item.kind == .movie ? "PELÍCULA" : "SERIE")
                        .font(.caption.weight(.bold))
                        .tracking(1.5)
                        .foregroundStyle(.white.opacity(0.7))

                    Text(item.title)
                        .font(.title2.weight(.heavy))
                        .foregroundStyle(.white)
                        .lineLimit(2)
                        .minimumScaleFactor(0.72)
                        .fixedSize(horizontal: false, vertical: true)
                        .shadow(color: .black.opacity(0.4), radius: 8, y: 3)

                    Text(metadataLine)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.white.opacity(0.82))
                        .lineLimit(2)

                    heroActions
                        .padding(.top, 2)
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 26)
                .frame(maxWidth: 760, alignment: .leading)
            }
            .frame(width: proxy.size.width, height: expandedHeroHeight)
            .clipped()
        }
        .frame(height: expandedHeroHeight)
    }

    private var heroHeight: CGFloat {
        #if os(macOS)
        520
        #else
        460
        #endif
    }

    private var metadataLine: String {
        var parts: [String] = []
        if let year = item.year { parts.append(String(year)) }
        parts.append(item.kind == .movie ? "Película" : "Serie")
        parts.append(item.isInLibrary ? "Ya en tu biblioteca" : "Catálogo")
        return parts.joined(separator: " · ")
    }

    // MARK: - Actions

    @ViewBuilder
    private var heroActions: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                // Info (why requesting is unavailable) → add to list → trailer.
                if !item.isInLibrary, !(discovery?.hasDownloadService ?? false) {
                    providerHint
                }
                if serverURL != nil, token != nil, userId != nil {
                    heroIconButton("text.badge.plus", label: "Añadir a lista") {
                        showAddToList = true
                    }
                }
                YouTubeTrailerButton(
                    title: item.title,
                    tmdbId: item.tmdbId,
                    kind: item.kind
                )
            }
            HStack(spacing: 12) {
            if item.isInLibrary {
                heroBadge("En tu biblioteca", icon: "checkmark.seal.fill")
            } else if (discovery?.hasDownloadService ?? false), !hasActiveDownload {
                Button {
                    Task { await submit(options: nil) }
                } label: {
                    heroCapsule(
                        isSubmitting ? "Enviando…" : "Solicitar",
                        icon: "arrow.down.circle.fill",
                        filled: true
                    )
                }
                .buttonStyle(.plain)
                .disabled(isSubmitting)

                Button {
                    showOptions = true
                } label: {
                    heroCapsule("Opciones", icon: "slider.horizontal.3", filled: false)
                }
                .buttonStyle(.plain)
                .disabled(isSubmitting)
            }
            }
        }
    }

    /// Primary capsule: accent fill + icon disc, mirroring DetailView.
    private func heroCapsule(_ title: String, icon: String, filled: Bool) -> some View {
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(filled ? .white.opacity(0.18) : MareaTheme.Colors.glass)
                    .frame(width: 36, height: 36)
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(filled ? .white : .primary)
            }
            Text(title)
                .font(.headline)
                .foregroundStyle(filled ? .white : .primary)
        }
        .padding(.leading, 8)
        .padding(.trailing, 18)
        .padding(.vertical, 7)
        .frame(minWidth: 150, minHeight: 52)
        .background(filled ? MareaTheme.Colors.accent : MareaTheme.Colors.glass, in: Capsule())
        .shadow(color: filled ? MareaTheme.Colors.accent.opacity(0.3) : .clear, radius: 10, y: 4)
        .contentShape(Capsule())
    }

    private func heroBadge(_ title: String, icon: String) -> some View {
        Label(title, systemImage: icon)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(.black.opacity(0.3), in: Capsule())
            .overlay(Capsule().strokeBorder(.white.opacity(0.24), lineWidth: 0.5))
    }

    /// Info button instead of a permanent label: the reason appears only for
    /// a moment after tapping, so the hero stays clean.
    private var providerHint: some View {
        HStack(spacing: 6) {
            Button {
                toggleProviderHint()
            } label: {
                heroIconLabel("info.circle")
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Por qué no puedo solicitarlo")

            if showProviderHint {
                Text("Falta configurar el proveedor")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(.black.opacity(0.45), in: Capsule())
                    .overlay(Capsule().strokeBorder(.white.opacity(0.24), lineWidth: 0.5))
                    .transition(.opacity.combined(with: .move(edge: .leading)))
            }
        }
    }

    /// Icon-only hero action: a translucent disc that reads on any artwork.
    private func heroIconLabel(_ icon: String) -> some View {
        Image(systemName: icon)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.white)
            .padding(10)
            .background(.black.opacity(0.3), in: Circle())
            .overlay(Circle().strokeBorder(.white.opacity(0.24), lineWidth: 0.5))
    }

    private func heroIconButton(
        _ icon: String,
        label: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            heroIconLabel(icon)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    /// The hint stays until the button is tapped again.
    private func toggleProviderHint() {
        withAnimation(MareaMotion.standard) { showProviderHint.toggle() }
    }

    @ViewBuilder
    private func activeDownload(_ state: DownloadState) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            switch state {
            case .submitting:
                label("Enviando orden al servicio…", "paperplane.fill", .gray)
            case .queued:
                label("En cola de descarga", "clock.fill", .orange)
            case .downloading(let progress):
                VStack(alignment: .leading, spacing: 6) {
                    label("Descargando · \(Int(progress))%", "arrow.down.circle.fill", MareaTheme.Colors.accent)
                    ProgressView(value: progress, total: 100)
                        .tint(MareaTheme.Colors.accent)
                }
            case .paused(let progress):
                label("Pausada · \(Int(progress))%", "pause.fill", .gray)
            case .completed:
                label("Descarga terminada — aparecerá en tu biblioteca", "checkmark.circle.fill", .green)
            case .available:
                label("Disponible en tu biblioteca", "play.circle.fill", .green)
            case .failed(let reason):
                label("Fallo: \(reason)", "exclamationmark.triangle.fill", .red)
            }

            if state == .available || state == .completed {
                Button("Hecho") { dismiss() }
                    .buttonStyle(.borderedProminent)
                    .tint(MareaTheme.Colors.accent)
            } else if case .failed = state {
                Button("Reintentar") {
                    Task { await submit(options: nil) }
                }
                .buttonStyle(.borderedProminent)
                .tint(MareaTheme.Colors.accent)
            } else {
                Button("Quitar de la cola", role: .destructive) {
                    confirmingRemove = true
                }
                .buttonStyle(.bordered)
            }
        }
    }

    private func label(_ text: String, _ icon: String, _ color: Color) -> some View {
        Label(text, systemImage: icon)
            .font(.subheadline.weight(.medium))
            .foregroundStyle(color)
    }

    // MARK: - Actions

    private func submit(options: AddOptions?) async {
        guard !isSubmitting else { return }
        isSubmitting = true
        errorMessage = nil
        defer { isSubmitting = false }
        do {
            guard let discovery else { return }
            try await discovery.submit(item, options: options)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Thrown when a catalogue-only title cannot be requested because no
    /// download service is configured.
    private struct DownloadUnavailableError: LocalizedError {
        var errorDescription: String? { "No hay servicio de descargas configurado." }
    }

    /// Request the download of a title that is not in the library yet, from
    /// the "add to list" flow.
    private func requestDownload() async throws {
        guard let discovery else { throw DownloadUnavailableError() }
        try await discovery.submit(item, options: nil)
    }

    private func remove() async {
        await discovery?.coordinator.removeEntries(matching: item)
    }

    /// TMDB credits for catalogue-only titles (and for owned ones whose
    /// detail screen is this one). Silent when no provider is configured.
    private func loadCredits() async {
        guard credits.isEmpty else { return }
        guard let tmdbId = item.tmdbId else { return }
        let key = IntegrationConfig().tmdbApiKey
        guard let key, !key.isEmpty else { return }
        credits = (try? await TMDBMetadataProvider(apiKey: key)
            .credits(tmdbId: tmdbId, kind: item.kind)) ?? []
    }
}
#endif
