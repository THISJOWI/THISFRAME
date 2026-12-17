#if os(iOS) || os(macOS)
import SwiftUI
import ThisJellyFixCore
import ThisJellyFixDiscovery
import ThisJellyFixNetworking
#if os(iOS)
import UIKit
#endif

/// Profile section for the external services: TMDB key, Radarr/Sonarr
/// endpoint + key, and a connection test per service.
///
/// URLs live in UserDefaults (`@AppStorage`-compatible keys); API keys go
/// straight to the Keychain through `IntegrationConfig`.
struct IntegrationsSection: View {
    @Environment(DiscoveryModel.self) private var discovery: DiscoveryModel
    /// Editable text, mirrored from `IntegrationConfig` on appear. The config
    /// is the single source of truth: nothing here reads `UserDefaults`
    /// directly, so the UI and the rest of the app can never disagree.
    @State private var radarrURL = ""
    @State private var sonarrURL = ""
    /// Scheme that actually answered for each service. Typed addresses have no
    /// scheme (`radarr.local:7878`): http is assumed until a connection test
    /// proves https (or the user typed one explicitly).
    @State private var serviceSchemes: [DownloadService: String] = [:]

    @State private var tmdbKey = ""
    @State private var radarrKey = ""
    @State private var sonarrKey = ""

    @State private var showTmdbKey = false
    @State private var showRadarrKey = false
    @State private var showSonarrKey = false

    @State private var testing: DownloadService?
    @State private var testResult: [DownloadService: Bool] = [:]
    /// Why the last test failed. Without it every cause (Red local, ATS,
    /// key rejected, dead tunnel) looked like the same red label.
    @State private var testFailure: [DownloadService: String] = [:]
    @State private var tmdbTesting = false
    @State private var tmdbResult: Bool?

    private let config = IntegrationConfig()

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Integraciones")
                .font(.headline)

            tmdbSection
            Divider()
            serviceSection(.radarr)
            Divider()
            serviceSection(.sonarr)

            Text("Las claves se guardan en el Keychain del dispositivo y los cambios se aplican al instante. Radarr/Sonarr deben ser accesibles desde este dispositivo (LAN o túnel).")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(16)
        .background(MareaTheme.Colors.overlayFill, in: RoundedRectangle(cornerRadius: 12))
        .padding(.horizontal, 24)
        .onAppear(perform: load)
        .onChange(of: radarrURL) { _, _ in save() }
        .onChange(of: sonarrURL) { _, _ in save() }
        .onChange(of: tmdbKey) { _, _ in save() }
        .onChange(of: radarrKey) { _, _ in save() }
        .onChange(of: sonarrKey) { _, _ in save() }
    }

    // MARK: - TMDB

    private var tmdbSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            header(
                icon: "sparkles.tv.fill",
                title: "TMDB",
                subtitle: "Metadatos, reparto y recomendaciones",
                status: tmdbStatus
            )

            fieldLabel("API key")
            HStack(spacing: 8) {
                Group {
                    if showTmdbKey {
                        TextField("API key de TMDB", text: $tmdbKey)
                    } else {
                        SecureField("API key de TMDB", text: $tmdbKey)
                    }
                }
                .textFieldStyle(.roundedBorder)
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.never)
                #endif

                visibilityToggle($showTmdbKey)
            }

            HStack(spacing: 10) {
                testButton(title: "Probar", isTesting: tmdbTesting, enabled: !tmdbKey.isEmpty) {
                    Task { await testTmdb() }
                }
            }
        }
    }

    @ViewBuilder
    private var tmdbStatus: some View {
        if let ok = tmdbResult {
            statusPill(
                ok ? "Conectado" : "Key rechazada",
                icon: ok ? "checkmark.circle.fill" : "xmark.circle.fill",
                color: ok ? .green : .red
            )
        } else if !tmdbKey.isEmpty {
            statusPill("Configurado", icon: "checkmark.circle", color: .secondary)
        } else {
            statusPill("Sin configurar", icon: "circle.dashed", color: .secondary)
        }
    }

    // MARK: - Radarr / Sonarr

    private func serviceSection(_ service: DownloadService) -> some View {
        let isRadarr = service == .radarr
        let url = isRadarr ? $radarrURL : $sonarrURL
        let key = isRadarr ? $radarrKey : $sonarrKey
        let show = isRadarr ? $showRadarrKey : $showSonarrKey
        let name = isRadarr ? "Radarr" : "Sonarr"

        return VStack(alignment: .leading, spacing: 10) {
            header(
                icon: isRadarr ? "film.fill" : "tv.fill",
                title: name,
                subtitle: isRadarr ? "Películas" : "Series",
                status: serviceStatus(service)
            )

            fieldLabel("URL del servidor")
            TextField(isRadarr ? "radarr.local:7878" : "sonarr.local:8989", text: url)
                .textFieldStyle(.roundedBorder)
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.never)
                .keyboardType(.URL)
                #endif

            fieldLabel("API key")
            HStack(spacing: 8) {
                Group {
                    if show.wrappedValue {
                        TextField("API key", text: key)
                    } else {
                        SecureField("API key", text: key)
                    }
                }
                .textFieldStyle(.roundedBorder)
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.never)
                #endif

                visibilityToggle(show)
            }

            Text("Encuéntrala en \(name) → Ajustes → General → Seguridad.")
                .font(.caption2)
                .foregroundStyle(.secondary)

            HStack(spacing: 10) {
                testButton(
                    title: "Probar conexión",
                    isTesting: testing == service,
                    enabled: isConfigured(service) && testing == nil
                ) {
                    Task { await test(service) }
                }

                if isConfigured(service) {
                    Button(role: .destructive) {
                        clear(service)
                    } label: {
                        Image(systemName: "trash")
                            .font(.caption)
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.red)
                    .accessibilityLabel("Quitar configuración de \(name)")
                }
            }

            if testResult[service] == false, let reason = testFailure[service], !reason.isEmpty {
                // Say why: the user cannot tell a blocked local network from a
                // rejected key by looking at a label.
                Text(reason)
                    .font(.caption2)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }

            #if os(iOS)
            if testResult[service] == false {
                HStack(spacing: 12) {
                    Button("Permiso de red local") {
                        LocalNetworkAuthorizer.shared.triggerPrompt()
                    }
                    .font(.caption)
                    .buttonStyle(.bordered)
                    .tint(MareaTheme.Colors.accent)

                    Button("Abrir ajustes del sistema") {
                        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
                        UIApplication.shared.open(url)
                    }
                    .font(.caption)
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                }
            }
            #endif
        }
    }

    // MARK: - Small pieces

    private func header(
        icon: String,
        title: String,
        subtitle: String,
        status: some View
    ) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(MareaTheme.Colors.crimsonFrame)
                .frame(width: 30, height: 30)
                .background(
                    MareaTheme.Colors.crimsonFrame.opacity(0.14),
                    in: RoundedRectangle(cornerRadius: 8)
                )

            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Text(subtitle)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)

            status
        }
    }

    @ViewBuilder
    private func serviceStatus(_ service: DownloadService) -> some View {
        if let ok = testResult[service] {
            statusPill(
                ok ? "Conectado" : "Fallo",
                icon: ok ? "checkmark.circle.fill" : "xmark.circle.fill",
                color: ok ? .green : .red
            )
        } else if isConfigured(service) {
            statusPill("Configurado", icon: "checkmark.circle", color: .secondary)
        } else {
            statusPill("Sin configurar", icon: "circle.dashed", color: .secondary)
        }
    }

    private func statusPill(_ text: String, icon: String, color: Color) -> some View {
        Label(text, systemImage: icon)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(color.opacity(0.12), in: Capsule())
    }

    private func fieldLabel(_ text: String) -> some View {
        Text(text.uppercased())
            .font(.caption2.weight(.semibold))
            .tracking(0.6)
            .foregroundStyle(.secondary)
    }

    private func visibilityToggle(_ show: Binding<Bool>) -> some View {
        Button {
            show.wrappedValue.toggle()
        } label: {
            Image(systemName: show.wrappedValue ? "eye.slash" : "eye")
                .frame(width: 24, height: 24)
        }
        .buttonStyle(.borderless)
        .foregroundStyle(.secondary)
        .accessibilityLabel(show.wrappedValue ? "Ocultar clave" : "Mostrar clave")
    }

    private func testButton(
        title: String,
        isTesting: Bool,
        enabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            if isTesting {
                ProgressView().scaleEffect(0.8)
            } else {
                Text(title)
            }
        }
        .buttonStyle(.bordered)
        .tint(MareaTheme.Colors.accent)
        .disabled(!enabled || isTesting)
    }

    // MARK: - State helpers

    private func isConfigured(_ service: DownloadService) -> Bool {
        let rawURL = (service == .radarr ? radarrURL : sonarrURL)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let rawKey = (service == .radarr ? radarrKey : sonarrKey)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return !rawURL.isEmpty && !rawKey.isEmpty
    }

    /// Accepts what people actually paste (`radarr.local:7878`, trailing
    /// slashes) and returns a request-ready URL. The scheme is assumed
    /// (`preferredScheme`, http by default) when it wasn't typed.
    private func normalizedURL(_ raw: String, preferredScheme: String = "http") -> URL? {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }
        if !value.contains("://") { value = preferredScheme + "://" + value }
        while value.hasSuffix("/") { value.removeLast() }
        return URL(string: value)
    }

    /// Address without the scheme: the field shows `radarr.local:7878`, not
    /// `http://radarr.local:7878`.
    private func displayAddress(_ url: URL?) -> String {
        guard var value = url?.absoluteString else { return "" }
        for prefix in ["https://", "http://"] where value.lowercased().hasPrefix(prefix) {
            value.removeFirst(prefix.count)
        }
        while value.hasSuffix("/") { value.removeLast() }
        return value
    }

    private func scheme(for service: DownloadService) -> String {
        serviceSchemes[service] ?? "http"
    }

    private func clear(_ service: DownloadService) {
        switch service {
        case .radarr:
            radarrURL = ""
            radarrKey = ""
        case .sonarr:
            sonarrURL = ""
            sonarrKey = ""
        }
        testResult[service] = nil
        testFailure[service] = nil
    }

    // MARK: - Actions

    private func load() {
        tmdbKey = config.tmdbApiKey ?? ""
        if let url = config.radarrURL { serviceSchemes[.radarr] = url.scheme ?? "http" }
        if let url = config.sonarrURL { serviceSchemes[.sonarr] = url.scheme ?? "http" }
        radarrURL = displayAddress(config.radarrURL)
        radarrKey = config.radarrApiKey ?? ""
        sonarrURL = displayAddress(config.sonarrURL)
        sonarrKey = config.sonarrApiKey ?? ""
        LocalNetworkAuthorizer.shared.triggerPrompt()
    }

    private func save() {
        // Save API keys
        config.tmdbApiKey = tmdbKey.trimmingCharacters(in: .whitespacesAndNewlines)
        config.radarrApiKey = radarrKey.trimmingCharacters(in: .whitespacesAndNewlines)
        config.sonarrApiKey = sonarrKey.trimmingCharacters(in: .whitespacesAndNewlines)
        // Save URLs (scheme assumed unless typed)
        config.radarrURL = normalizedURL(radarrURL, preferredScheme: scheme(for: .radarr))
        config.sonarrURL = normalizedURL(sonarrURL, preferredScheme: scheme(for: .sonarr))
        // Notify discovery model to refresh its configuration (e.g., download buttons)
        discovery.reloadConfiguration()
    }

    @MainActor
    private func test(_ service: DownloadService) async {
        save()
        LocalNetworkAuthorizer.shared.triggerPrompt()
        testing = service
        defer { testing = nil }

        let isRadarr = service == .radarr
        let rawURL = (isRadarr ? radarrURL : sonarrURL).trimmingCharacters(in: .whitespacesAndNewlines)
        let rawKey = (isRadarr ? radarrKey : sonarrKey).trimmingCharacters(in: .whitespacesAndNewlines)
        let name = isRadarr ? "Radarr" : "Sonarr"

        guard !rawURL.isEmpty else {
            testResult[service] = false
            testFailure[service] = "Falta la URL de \(name)."
            return
        }
        guard !rawKey.isEmpty else {
            testResult[service] = false
            testFailure[service] = "Falta la API key de \(name) (encuéntrala en Ajustes → General → Seguridad de \(name))."
            return
        }

        // The user types `host:port`; "authenticate" means finding the scheme
        // that answers. An explicitly typed scheme is tried first, then the
        // other one (http is the common case for a LAN Radarr/Sonarr).
        let typedScheme = rawURL.contains("://")
            ? rawURL.split(separator: ":", maxSplits: 1).first.map { String($0).lowercased() }
            : nil
        let preferred = typedScheme ?? scheme(for: service)
        var schemes = [preferred]
        for candidate in ["http", "https"] where !schemes.contains(candidate) {
            schemes.append(candidate)
        }

        var ok = false
        var lastFailure = "No se pudo conectar con \(name)."
        for candidateScheme in schemes {
            // If a scheme was typed and failed, retry the same address under
            // the other scheme instead of repeating the identical request.
            let addressForTry = (typedScheme == nil || candidateScheme == typedScheme)
                ? rawURL
                : (rawURL.components(separatedBy: "://").last ?? rawURL)
            guard let targetURL = normalizedURL(addressForTry, preferredScheme: candidateScheme) else {
                lastFailure = "La URL no tiene un formato válido."
                continue
            }
            do {
                switch service {
                case .radarr:
                    try await RadarrClient(baseURL: targetURL, apiKey: rawKey).testConnection()
                case .sonarr:
                    try await SonarrClient(baseURL: targetURL, apiKey: rawKey).testConnection()
                }
                ok = true
                lastFailure = ""
                // Remember the scheme that answered: the stored endpoint now
                // carries it and later saves keep it.
                serviceSchemes[service] = targetURL.scheme ?? candidateScheme
                save()
                break
            } catch {
                lastFailure = (error as? LocalizedError)?.errorDescription
                    ?? error.localizedDescription
            }
        }
        testFailure[service] = ok ? nil : lastFailure
        testResult[service] = ok
    }

    @MainActor
    private func testTmdb() async {
        save()
        tmdbTesting = true
        defer { tmdbTesting = false }
        guard let key = config.tmdbApiKey, !key.isEmpty else {
            tmdbResult = false
            return
        }
        do {
            _ = try await TMDBMetadataProvider(apiKey: key).trending(kind: .movie)
            tmdbResult = true
        } catch {
            tmdbResult = false
        }
    }
}
#endif
