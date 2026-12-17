import XCTest
@testable import ThisJellyFixCore

final class IntegrationConfigTests: XCTestCase {
    private var defaults: UserDefaults!
    private var keychain: InMemoryKeychain!
    private var config: IntegrationConfig!

    private var suiteName: String!
    /// Stand-in for the pre-App-Group standard domain. Never the real
    /// `UserDefaults.standard`: the test host persists it across runs.
    private var legacy: UserDefaults!
    private var legacySuiteName: String!

    override func setUp() {
        super.setUp()
        suiteName = "IntegrationConfigTests.\(UUID().uuidString)"
        legacySuiteName = "IntegrationConfigTests.legacy.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        legacy = UserDefaults(suiteName: legacySuiteName)
        keychain = InMemoryKeychain()
        config = IntegrationConfig(defaults: defaults, keychain: keychain, legacyDefaults: legacy)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        legacy.removePersistentDomain(forName: legacySuiteName)
        super.tearDown()
    }

    // MARK: - Empty by default

    func testEmptyByDefault() {
        XCTAssertNil(config.tmdbApiKey)
        XCTAssertNil(config.radarrURL)
        XCTAssertNil(config.radarrApiKey)
        XCTAssertNil(config.sonarrURL)
        XCTAssertNil(config.sonarrApiKey)
        XCTAssertFalse(config.hasMetadataProvider)
        XCTAssertFalse(config.isConfigured(service: .radarr)
            && config.isConfigured(service: .sonarr))
    }

    // MARK: - TMDB key (secret → Keychain)

    func testTmdbApiKeyRoundTrip() {
        config.tmdbApiKey = "tmdb-secret"
        XCTAssertEqual(config.tmdbApiKey, "tmdb-secret")
        XCTAssertTrue(config.hasMetadataProvider)
        XCTAssertEqual(keychain.read(key: IntegrationConfig.KeychainKey.tmdbApiKey), "tmdb-secret")
    }

    func testClearingTmdbKeyRemovesSecret() {
        config.tmdbApiKey = "x"
        config.tmdbApiKey = nil
        XCTAssertNil(config.tmdbApiKey)
        XCTAssertFalse(config.hasMetadataProvider)
        XCTAssertNil(keychain.read(key: IntegrationConfig.KeychainKey.tmdbApiKey))
    }

    // MARK: - Service URLs (non-secret → UserDefaults)

    func testRadarrURLStoredInDefaults() {
        config.radarrURL = URL(string: "http://radarr.local:7878")
        XCTAssertEqual(config.radarrURL, URL(string: "http://radarr.local:7878"))
        XCTAssertEqual(
            defaults.string(forKey: IntegrationConfig.DefaultsKey.radarrURL),
            "http://radarr.local:7878"
        )
    }

    func testURLNormalizationAcceptsTrailingSlashAndMissingScheme() throws {
        config.radarrURL = try XCTUnwrap(URL(string: "http://radarr.local:7878/"))
        XCTAssertEqual(config.radarrURL?.absoluteString, "http://radarr.local:7878")
    }

    func testSettersDoNotWriteLegacyStore() {
        config.radarrURL = URL(string: "http://r:7878")
        config.sonarrURL = URL(string: "http://s:8989")
        XCTAssertNil(legacy.object(forKey: IntegrationConfig.DefaultsKey.radarrURL))
        XCTAssertNil(legacy.object(forKey: IntegrationConfig.DefaultsKey.sonarrURL))
    }

    // MARK: - Legacy migration

    func testLegacyURLMigratesIntoCanonicalStore() {
        legacy.set("http://old-radarr:7878", forKey: IntegrationConfig.DefaultsKey.radarrURL)
        legacy.set("http://old-sonarr:8989", forKey: IntegrationConfig.DefaultsKey.sonarrURL)

        let migrated = IntegrationConfig(defaults: defaults, keychain: keychain, legacyDefaults: legacy)

        XCTAssertEqual(migrated.radarrURL, URL(string: "http://old-radarr:7878"))
        XCTAssertEqual(migrated.sonarrURL, URL(string: "http://old-sonarr:8989"))
        XCTAssertEqual(
            defaults.string(forKey: IntegrationConfig.DefaultsKey.radarrURL),
            "http://old-radarr:7878"
        )
        XCTAssertNil(legacy.object(forKey: IntegrationConfig.DefaultsKey.radarrURL))
        XCTAssertNil(legacy.object(forKey: IntegrationConfig.DefaultsKey.sonarrURL))
    }

    func testCanonicalValueWinsAndLegacyIsDiscarded() {
        defaults.set("http://new:7878", forKey: IntegrationConfig.DefaultsKey.radarrURL)
        legacy.set("http://old:7878", forKey: IntegrationConfig.DefaultsKey.radarrURL)

        let migrated = IntegrationConfig(defaults: defaults, keychain: keychain, legacyDefaults: legacy)

        XCTAssertEqual(migrated.radarrURL, URL(string: "http://new:7878"))
        // The stale legacy value is dropped so it cannot resurrect later.
        XCTAssertNil(legacy.object(forKey: IntegrationConfig.DefaultsKey.radarrURL))
    }

    func testMigrationIsIdempotent() {
        legacy.set("http://old:7878", forKey: IntegrationConfig.DefaultsKey.radarrURL)
        _ = IntegrationConfig(defaults: defaults, keychain: keychain, legacyDefaults: legacy)

        let second = IntegrationConfig(defaults: defaults, keychain: keychain, legacyDefaults: legacy)

        XCTAssertEqual(second.radarrURL, URL(string: "http://old:7878"))
        XCTAssertNil(legacy.object(forKey: IntegrationConfig.DefaultsKey.radarrURL))
    }

    // MARK: - Per-service keys

    func testServiceKeysAreIndependent() {
        config.radarrApiKey = "radarr-key"
        config.sonarrApiKey = "sonarr-key"
        XCTAssertEqual(config.radarrApiKey, "radarr-key")
        XCTAssertEqual(config.sonarrApiKey, "sonarr-key")
        XCTAssertEqual(
            keychain.read(key: IntegrationConfig.KeychainKey.radarrApiKey),
            "radarr-key"
        )
        XCTAssertEqual(
            keychain.read(key: IntegrationConfig.KeychainKey.sonarrApiKey),
            "sonarr-key"
        )
    }

    /// Secrets belong to the Keychain only: no API key may ever appear in
    /// either UserDefaults domain (that would leak it into backups/plists).
    func testSecretsNeverLandInUserDefaults() {
        config.tmdbApiKey = "tmdb-secret"
        config.radarrApiKey = "radarr-secret"
        config.sonarrApiKey = "sonarr-secret"

        let stored = (Array(defaults.dictionaryRepresentation().values)
            + Array(legacy.dictionaryRepresentation().values))
            .compactMap { $0 as? String }

        for secret in ["tmdb-secret", "radarr-secret", "sonarr-secret"] {
            XCTAssertFalse(stored.contains(secret), "\(secret) leaked into UserDefaults")
        }
    }

    // MARK: - isConfigured

    func testServiceIsConfiguredOnlyWithURLAndKey() {
        XCTAssertFalse(config.isConfigured(service: .radarr))
        config.radarrURL = URL(string: "http://r:7878")
        XCTAssertFalse(config.isConfigured(service: .radarr))
        config.radarrApiKey = "k"
        XCTAssertTrue(config.isConfigured(service: .radarr))
        XCTAssertFalse(config.isConfigured(service: .sonarr))
    }

    func testSonarrIsConfigured() {
        config.sonarrURL = URL(string: "http://s:8989")
        config.sonarrApiKey = "k"
        XCTAssertTrue(config.isConfigured(service: .sonarr))
    }

    // MARK: - Reset

    func testResetClearsEverything() {
        config.tmdbApiKey = "t"
        config.radarrURL = URL(string: "http://r:7878")
        config.radarrApiKey = "k"
        config.sonarrURL = URL(string: "http://s:8989")
        config.sonarrApiKey = "k2"
        config.reset()
        XCTAssertNil(config.tmdbApiKey)
        XCTAssertNil(config.radarrURL)
        XCTAssertNil(config.radarrApiKey)
        XCTAssertNil(config.sonarrURL)
        XCTAssertNil(config.sonarrApiKey)
        XCTAssertFalse(config.hasMetadataProvider)
    }
}

// MARK: - Test doubles

final class InMemoryKeychain: KeychainStoring, @unchecked Sendable {
    private var store: [String: String] = [:]
    private let lock = NSLock()

    func save(key: String, value: String) throws {
        lock.lock(); defer { lock.unlock() }
        store[key] = value
    }

    func read(key: String) -> String? {
        lock.lock(); defer { lock.unlock() }
        return store[key]
    }

    func delete(key: String) throws {
        lock.lock(); defer { lock.unlock() }
        store[key] = nil
    }

    func deleteAll() throws {
        lock.lock(); defer { lock.unlock() }
        store.removeAll()
    }
}
