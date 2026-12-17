import Foundation

/// User-provided integration settings: TMDB metadata key plus the Radarr and
/// Sonarr endpoint + API key pairs.
///
/// Storage split by sensitivity: API keys live in the Keychain, URLs (not
/// secrets) in `UserDefaults` — the same split `@AppStorage` already uses for
/// playback preferences.
public struct IntegrationConfig: Sendable {
    public enum DefaultsKey {
        public static let radarrURL = "com.thisjellyfix.integration.radarrURL"
        public static let sonarrURL = "com.thisjellyfix.integration.sonarrURL"
        public static let downloadHistory = "com.thisjellyfix.integration.downloadHistory"
    }

    public enum KeychainKey {
        public static let tmdbApiKey = "com.thisjellyfix.integration.tmdbApiKey"
        public static let radarrApiKey = "com.thisjellyfix.integration.radarrApiKey"
        public static let sonarrApiKey = "com.thisjellyfix.integration.sonarrApiKey"
    }

    /// Suite identifier for the shared App Group. Kept as an alias of
    /// `AppGroup.identifier` for callers that already reference it.
    public static let appGroupSuite = AppGroup.identifier

    /// The only `UserDefaults` this type reads or writes: the App Group suite
    /// (or whatever store the caller injects).
    private let defaults: UserDefaults
    private let keychain: any KeychainStoring

    /// - Parameter legacyDefaults: pre-App-Group store. Its URL values are
    ///   copied into `defaults` once and then removed, so a device upgrading
    ///   from an older build keeps its Radarr/Sonarr endpoints without two
    ///   stores that can diverge.
    public init(
        defaults: UserDefaults = AppGroup.sharedDefaults,
        keychain: any KeychainStoring = KeychainStore(service: "com.thisjellyfix.integration"),
        legacyDefaults: UserDefaults = .standard
    ) {
        self.defaults = defaults
        self.keychain = keychain
        Self.migrateLegacyURLs(from: legacyDefaults, to: defaults)
    }

    // MARK: - TMDB

    public var tmdbApiKey: String? {
        get { keychain.read(key: KeychainKey.tmdbApiKey) }
        nonmutating set { setSecret(newValue, key: KeychainKey.tmdbApiKey) }
    }

    /// True when a metadata provider can be queried.
    public var hasMetadataProvider: Bool { !(tmdbApiKey ?? "").isEmpty }

    // MARK: - Radarr

    public var radarrURL: URL? {
        get { url(defaults.string(forKey: DefaultsKey.radarrURL)) }
        nonmutating set { defaults.set(newValue?.absoluteString, forKey: DefaultsKey.radarrURL) }
    }

    public var radarrApiKey: String? {
        get { keychain.read(key: KeychainKey.radarrApiKey) }
        nonmutating set { setSecret(newValue, key: KeychainKey.radarrApiKey) }
    }

    // MARK: - Sonarr

    public var sonarrURL: URL? {
        get { url(defaults.string(forKey: DefaultsKey.sonarrURL)) }
        nonmutating set { defaults.set(newValue?.absoluteString, forKey: DefaultsKey.sonarrURL) }
    }

    public var sonarrApiKey: String? {
        get { keychain.read(key: KeychainKey.sonarrApiKey) }
        nonmutating set { setSecret(newValue, key: KeychainKey.sonarrApiKey) }
    }

    // MARK: - Download history

    /// JSON-encoded download panel entries. Persisted so leaving the app
    /// doesn't wipe the history. Not cleared by `reset()`: history is not
    /// a credential.
    public var downloadHistoryData: Data? {
        defaults.data(forKey: DefaultsKey.downloadHistory)
    }

    public func saveDownloadHistory(_ data: Data) {
        defaults.set(data, forKey: DefaultsKey.downloadHistory)
    }

    public func clearDownloadHistory() {
        defaults.removeObject(forKey: DefaultsKey.downloadHistory)
    }

    // MARK: - Queries

    /// A service is usable only when both endpoint and key are present.
    public func isConfigured(service: DownloadService) -> Bool {
        switch service {
        case .radarr:
            return radarrURL != nil && !(radarrApiKey ?? "").isEmpty
        case .sonarr:
            return sonarrURL != nil && !(sonarrApiKey ?? "").isEmpty
        }
    }

    /// Endpoint for a configured service, `nil` when not configured.
    public func baseURL(service: DownloadService) -> URL? {
        isConfigured(service: service) ? (service == .radarr ? radarrURL : sonarrURL) : nil
    }

    /// API key for a configured service, `nil` when not configured.
    public func apiKey(service: DownloadService) -> String? {
        isConfigured(service: service) ? (service == .radarr ? radarrApiKey : sonarrApiKey) : nil
    }

    public func reset() {
        tmdbApiKey = nil
        radarrURL = nil
        radarrApiKey = nil
        sonarrURL = nil
        sonarrApiKey = nil
    }

    // MARK: - Private

    /// Move URL values written by older builds to the standard domain into
    /// the canonical store. Idempotent: the canonical value always wins and
    /// the legacy key is removed only after it was copied.
    private static func migrateLegacyURLs(from legacy: UserDefaults, to canonical: UserDefaults) {
        guard legacy !== canonical else { return }
        for key in [DefaultsKey.radarrURL, DefaultsKey.sonarrURL] {
            let legacyValue = legacy.object(forKey: key)
            if canonical.object(forKey: key) == nil, let legacyValue {
                canonical.set(legacyValue, forKey: key)
            }
            // Drop it even when the canonical value won: a stale legacy value
            // would otherwise resurrect later if the canonical key is cleared.
            if legacyValue != nil { legacy.removeObject(forKey: key) }
        }
    }

    private func setSecret(_ value: String?, key: String) {
        do {
            if let value, !value.isEmpty {
                try keychain.save(key: key, value: value)
            } else {
                try keychain.delete(key: key)
            }
        } catch {
            // A silently dropped secret is invisible: the field looks filled
            // and the service just reports "no key" later.
            TJFLog("Keychain \(key) failed: \(error.localizedDescription)")
        }
    }

    /// Normalize the stored endpoint: trim whitespace, drop a trailing slash
    /// so `appendingPathComponent("api/v3/…")` never produces a double slash.
    private func url(_ raw: String?) -> URL? {
        guard let raw else { return nil }
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if !trimmed.contains("://") { trimmed = "http://" + trimmed }
        while trimmed.hasSuffix("/") { trimmed.removeLast() }
        return URL(string: trimmed)
    }
}
