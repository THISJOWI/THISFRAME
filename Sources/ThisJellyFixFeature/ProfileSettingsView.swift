import SwiftUI
import ThisJellyFixCore
import ThisJellyFixNetworking

/// Detailed profile configuration: avatar, name, favorites, lists, watched.
///
/// Reached by tapping the account card on ProfileView. Also hosts the
/// "Ajustes de la app" row that opens `SettingsView`.
struct ProfileSettingsView: View {
    let userName: String
    var onLogout: () -> Void = {}
    var serverURL: URL? = nil
    var token: String? = nil
    var userId: String? = nil
    /// The avatar sheet shows a "Listo" button; the tab destination does not
    /// (there is nothing to dismiss).
    var showsDoneButton: Bool = true

    @Environment(\.dismiss) private var dismiss
    /// Present when the account screen is hosted under the app root (iOS,
    /// macOS, tvOS). The downloads entry only exists where DownloadsView does.
    @Environment(DiscoveryModel.self) private var discovery: DiscoveryModel?

    @State private var profile: JellyfinUserProfile?
    @State private var displayName: String = ""
    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var showingEditName = false

    private let userClient: any JellyfinUserProviding

    private var avatarURL: URL? {
        guard let serverURL, let userId, let token, !token.isEmpty else { return nil }
        return serverURL
            .appendingPathComponent("Users/\(userId)/Images/Primary")
            .appending(queryItems: [URLQueryItem(name: "api_key", value: token)])
    }

    init(
        userName: String,
        onLogout: @escaping () -> Void = {},
        serverURL: URL? = nil,
        token: String? = nil,
        userId: String? = nil,
        showsDoneButton: Bool = true,
        userClient: any JellyfinUserProviding = JellyfinUserClient()
    ) {
        self.userName = userName
        self.onLogout = onLogout
        self.serverURL = serverURL
        self.token = token
        self.userId = userId
        self.showsDoneButton = showsDoneButton
        self.userClient = userClient
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    if isLoading {
                        ProgressView("Cargando perfil…")
                            .frame(maxWidth: .infinity)
                            .padding(.top, 100)
                    } else if let errorMessage {
                        VStack(spacing: 12) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.system(size: 48))
                                .foregroundStyle(.secondary)
                            Text(errorMessage)
                                .foregroundStyle(.secondary)
                            Button("Reintentar") { Task { await loadProfile() } }
                                .buttonStyle(.bordered)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.top, 100)
                    } else {
                        profileHeader

                        serverGroup

                        playbackGroup

                        appearanceGroup

                        if let serverURL, let token, let userId {
                            organizationGroup(serverURL: serverURL, token: token, userId: userId)
                        }

                        #if os(iOS) || os(macOS)
                        if let discovery {
                            downloadsGroup(discovery: discovery)
                        }
                        #endif

                        advancedGroup

                        // Sign-out is a separate, secondary action at the end.
                        Button {
                            onLogout()
                            dismiss()
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "rectangle.portrait.and.arrow.right")
                                Text("Cerrar sesión")
                            }
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 15)
                            .background(Color.red.opacity(0.14), in: RoundedRectangle(cornerRadius: 14))
                            .foregroundStyle(.red)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 24)
                #if os(macOS)
                // Wide sheet: keep the settings column readable instead of
                // stretching every row across the whole window.
                .frame(maxWidth: 720)
                .frame(maxWidth: .infinity)
                #endif
            }
            .background(MareaTheme.Colors.background)
            .navigationTitle("Cuenta")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                if showsDoneButton {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Listo") { dismiss() }
                    }
                }
            }
            .task { await loadProfile() }
            .sheet(isPresented: $showingEditName) {
                EditProfileNameView(
                    currentName: displayName,
                    userId: userId ?? "",
                    serverURL: serverURL ?? URL(string: "http://localhost")!,
                    token: token ?? "",
                    onSaved: { newName in
                        displayName = newName
                    }
                )
            }
        }
    }

    @ViewBuilder
    private var profileHeader: some View {
        HStack(spacing: 14) {
            AsyncImage(url: avatarURL) { phase in
                switch phase {
                case .success(let image):
                    image
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                default:
                    Image(systemName: "person.fill")
                        .font(.system(size: 28))
                        .foregroundStyle(MareaTheme.Colors.accent)
                }
            }
            .frame(width: 64, height: 64)
            .clipShape(Circle())

            VStack(alignment: .leading, spacing: 4) {
                Text(displayName.isEmpty ? (profile?.name ?? userName) : displayName)
                    .font(.title3.bold())
                    .lineLimit(1)

                if let profile, profile.isAdministrator {
                    Label("Administrador", systemImage: "shield.fill")
                        .font(.caption2)
                        .foregroundStyle(MareaTheme.Colors.accentText)
                }

                if let serverURL {
                    Label(serverURL.host ?? serverURL.absoluteString, systemImage: "server.rack")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 0)

            Button {
                showingEditName = true
            } label: {
                Image(systemName: "pencil")
                    .font(.caption.bold())
                    .foregroundStyle(.tertiary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Editar nombre")
        }

        Divider()
    }

    // MARK: - Account groups
    //
    // Five mental groups (Cuenta y servidor = header, Reproducción,
    // Apariencia, Organización, Avanzado) with sign-out kept apart. Rows are
    // plain grouped lists, not a stack of decorated cards.

    private var serverGroup: some View {
        group("Servidor") {
            Button {
                NotificationCenter.default.post(name: .tjfSwitchServer, object: nil)
                dismiss()
            } label: {
                settingsRowLabel(
                    icon: "arrow.triangle.2.circlepath",
                    title: "Cambiar de servidor",
                    subtitle: serverURL?.host
                )
            }
            .buttonStyle(.plain)
            .disabled(serverURL == nil)
        }
    }

    private var playbackGroup: some View {
        group("Reproducción") {
            settingsRow(
                icon: "play.circle",
                title: "Reproducción",
                subtitle: "Saltos, introducción y resumen"
            ) {
                SettingsSectionScreen(title: "Reproducción") {
                    VStack(spacing: 16) {
                        SkipSettingsSection()
                        SeekSettingsSection()
                    }
                }
            }

            rowDivider

            settingsRow(
                icon: "captions.bubble",
                title: "Audio y subtítulos",
                subtitle: "Tamaño, idioma y proveedores"
            ) {
                SettingsSectionScreen(title: "Audio y subtítulos") {
                    VStack(spacing: 16) {
                        SubtitleSizeSettingsSection()
                        LanguageSettingsSection()
                        #if os(iOS) || os(macOS)
                        SubtitleProvidersSection()
                        #endif
                    }
                }
            }
        }
    }

    private var appearanceGroup: some View {
        group("Apariencia") {
            settingsRow(
                icon: "circle.lefthalf.filled",
                title: "Tema",
                subtitle: "Claro, oscuro o según el sistema"
            ) {
                SettingsSectionScreen(title: "Apariencia") {
                    AppearanceSettingsSection()
                }
            }
        }
    }

    private var advancedGroup: some View {
        group("Avanzado") {
            settingsRow(
                icon: "wrench.and.screwdriver",
                title: "Integraciones y diagnóstico",
                subtitle: nil
            ) {
                SettingsSectionScreen(title: "Avanzado") {
                    VStack(spacing: 16) {
                        DiagnosticsSection()
                        #if os(iOS) || os(macOS)
                        IntegrationsSection()
                        #endif
                    }
                }
            }
        }
    }

    private func organizationGroup(
        serverURL: URL,
        token: String,
        userId: String
    ) -> some View {
        group("Organización") {
            NavigationLink {
                ScrollView {
                    FavoritesView(
                        serverURL: serverURL,
                        token: token,
                        userId: userId,
                        embedded: true
                    )
                    // The embedded favorites already inset their own content;
                    // this extra margin gives the profile destination the
                    // same airy side spacing as the rest of the account rows.
                    .padding(.horizontal, 12)
                }
                .background(MareaTheme.Colors.background)
                .navigationTitle("Favoritos")
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
            } label: {
                settingsRowLabel(icon: "heart", title: "Favoritos", subtitle: nil)
            }
            .buttonStyle(.plain)

            rowDivider

            NavigationLink {
                ListsView(
                    serverURL: serverURL,
                    token: token,
                    userId: userId,
                    showsNavigationStack: false
                )
            } label: {
                settingsRowLabel(icon: "list.bullet", title: "Listas y colecciones", subtitle: nil)
            }
            .buttonStyle(.plain)
        }
    }

    #if os(iOS) || os(macOS)
    /// Downloads live in the account screen too, not only behind the Home
    /// toolbar button: the queue is something the user checks from Perfil.
    private func downloadsGroup(discovery: DiscoveryModel) -> some View {
        group("Descargas") {
            NavigationLink {
                DownloadsView()
                    .environment(discovery)
            } label: {
                settingsRowLabel(
                    icon: "arrow.down.circle",
                    title: "Descargas",
                    subtitle: "Cola y progreso de Radarr/Sonarr"
                )
            }
            .buttonStyle(.plain)
        }
    }
    #endif

    /// A titled grouped card. The only decoration is the group title; rows
    /// inside are native-looking and separated by dividers.
    private func group<Content: View>(
        _ title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased())
                .font(.caption.weight(.bold))
                .tracking(1.1)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)

            VStack(spacing: 0) { content() }
                .background(MareaTheme.Colors.overlayFill, in: RoundedRectangle(cornerRadius: 16))
                .overlay(
                    RoundedRectangle(cornerRadius: 16)
                        .strokeBorder(MareaTheme.Colors.borderGlow, lineWidth: 0.5)
                )
        }
    }

    private func settingsRow<Destination: View>(
        icon: String,
        title: String,
        subtitle: String?,
        @ViewBuilder destination: () -> Destination
    ) -> some View {
        NavigationLink {
            destination()
        } label: {
            settingsRowLabel(icon: icon, title: title, subtitle: subtitle)
        }
        .buttonStyle(.plain)
    }

    /// Plain icon + title (+ optional subtitle). No colored icon box: the
    /// account screen was carrying more decoration than information.
    private func settingsRowLabel(
        icon: String,
        title: String,
        subtitle: String?
    ) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(MareaTheme.Colors.accentText)
                .frame(width: 24)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                if let subtitle {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }

            Spacer(minLength: 8)

            Image(systemName: "chevron.right")
                .font(.caption.bold())
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
        .contentShape(Rectangle())
    }

    private var rowDivider: some View {
        Divider()
            .padding(.leading, 56)
    }

    // MARK: - Actions

    private func loadProfile() async {
        guard let serverURL, let userId, let token else {
            isLoading = false
            displayName = userName
            return
        }

        isLoading = true
        defer { isLoading = false }

        do {
            profile = try await userClient.fetchProfile(
                userId: userId,
                serverURL: serverURL,
                token: token
            )
            displayName = profile?.name ?? userName
            errorMessage = nil
        } catch {
            displayName = userName
            errorMessage = error.localizedDescription
        }
    }
}

/// Reusable destination shell for settings sections.
private struct SettingsSectionScreen<Content: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        ScrollView {
            content()
                .padding(.vertical, 16)
        }
        .background(MareaTheme.Colors.background)
        .navigationTitle(title)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }
}

/// Edit the user's display name via `POST /Users/{id}`.
private struct EditProfileNameView: View {
    let currentName: String
    let userId: String
    let serverURL: URL
    let token: String
    var onSaved: (String) -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var name: String
    @State private var isSaving = false
    @State private var errorMessage: String?

    private let client: any JellyfinUserProviding

    init(
        currentName: String,
        userId: String,
        serverURL: URL,
        token: String,
        client: any JellyfinUserProviding = JellyfinUserClient(),
        onSaved: @escaping (String) -> Void
    ) {
        self.currentName = currentName
        self.userId = userId
        self.serverURL = serverURL
        self.token = token
        self.client = client
        self.onSaved = onSaved
        _name = State(initialValue: currentName)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Nombre") {
                    TextField("Nombre", text: $name)
                }

                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .foregroundStyle(.red)
                            .font(.caption)
                    }
                }
            }
            .navigationTitle("Editar nombre")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancelar") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Guardar") { Task { await save() } }
                        .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isSaving)
                }
            }
            .overlay {
                if isSaving {
                    ZStack {
                        Color.black.opacity(0.4).ignoresSafeArea()
                        ProgressView("Guardando…")
                    }
                }
            }
        }
    }

    private func save() async {
        isSaving = true
        defer { isSaving = false }

        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        do {
            try await client.updateName(
                userId: userId,
                name: trimmed,
                serverURL: serverURL,
                token: token
            )
            onSaved(trimmed)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
