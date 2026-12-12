import XCTest
@testable import ThisJellyFixCore

/// Minimal in-memory Keychain for the session store tests.
private final class MemoryKeychain: KeychainStoring, @unchecked Sendable {
    private var storage: [String: String] = [:]
    private let lock = NSLock()

    func save(key: String, value: String) throws {
        lock.lock(); defer { lock.unlock() }
        storage[key] = value
    }

    func read(key: String) -> String? {
        lock.lock(); defer { lock.unlock() }
        return storage[key]
    }

    func delete(key: String) throws {
        lock.lock(); defer { lock.unlock() }
        storage.removeValue(forKey: key)
    }

    func deleteAll() throws {
        lock.lock(); defer { lock.unlock() }
        storage.removeAll()
    }
}

final class ServerSessionStoreTests: XCTestCase {
    private let serverA = URL(string: "https://a.example.com:8096")!
    private let serverB = URL(string: "https://b.example.com")!

    private func session(for url: URL, token: String = "tok") -> ServerSession {
        ServerSession(serverURL: url, token: token, userId: "u1", userName: "Joel")
    }

    func testSaveAndLoadRoundTrip() throws {
        let keychain = MemoryKeychain()
        try ServerSessionStore.save(session(for: serverA), to: keychain)

        let loaded = ServerSessionStore.load(serverURL: serverA, from: keychain)
        XCTAssertEqual(loaded?.token, "tok")
        XCTAssertEqual(loaded?.userId, "u1")
        XCTAssertEqual(loaded?.userName, "Joel")
    }

    func testSessionsAreIndependentPerServer() throws {
        let keychain = MemoryKeychain()
        try ServerSessionStore.save(session(for: serverA, token: "token-a"), to: keychain)
        try ServerSessionStore.save(session(for: serverB, token: "token-b"), to: keychain)

        XCTAssertEqual(ServerSessionStore.load(serverURL: serverA, from: keychain)?.token, "token-a")
        XCTAssertEqual(ServerSessionStore.load(serverURL: serverB, from: keychain)?.token, "token-b")
    }

    func testTrailingSlashAndCaseShareIdentity() throws {
        let keychain = MemoryKeychain()
        try ServerSessionStore.save(session(for: URL(string: "https://A.Example.com/")!), to: keychain)

        XCTAssertNotNil(ServerSessionStore.load(serverURL: URL(string: "https://a.example.com")!, from: keychain))
    }

    func testDeleteOnlyAffectsTargetServer() throws {
        let keychain = MemoryKeychain()
        try ServerSessionStore.save(session(for: serverA), to: keychain)
        try ServerSessionStore.save(session(for: serverB), to: keychain)

        try ServerSessionStore.delete(serverURL: serverA, from: keychain)

        XCTAssertNil(ServerSessionStore.load(serverURL: serverA, from: keychain))
        XCTAssertNotNil(ServerSessionStore.load(serverURL: serverB, from: keychain))
    }

    func testDeleteAllRemovesEverySession() throws {
        let keychain = MemoryKeychain()
        try ServerSessionStore.save(session(for: serverA), to: keychain)
        try ServerSessionStore.save(session(for: serverB), to: keychain)

        try ServerSessionStore.deleteAll(from: keychain)

        XCTAssertNil(ServerSessionStore.load(serverURL: serverA, from: keychain))
        XCTAssertNil(ServerSessionStore.load(serverURL: serverB, from: keychain))
    }

    func testMigratesLegacyGlobalsToCurrentServer() {
        let keychain = MemoryKeychain()
        try? keychain.save(key: KeychainKey.serverURL, value: serverA.absoluteString)
        try? keychain.save(key: KeychainKey.accessToken, value: "legacy-token")
        try? keychain.save(key: KeychainKey.userId, value: "legacy-user")
        try? keychain.save(key: KeychainKey.userName, value: "Legacy")

        ServerSessionStore.migrateLegacyIfNeeded(keychain: keychain)

        let migrated = ServerSessionStore.load(serverURL: serverA, from: keychain)
        XCTAssertEqual(migrated?.token, "legacy-token")
        XCTAssertEqual(migrated?.userId, "legacy-user")
        // Consumed: a later server switch must not resurrect the globals.
        XCTAssertNil(keychain.read(key: KeychainKey.accessToken))
        XCTAssertNil(keychain.read(key: KeychainKey.userId))
        XCTAssertNil(keychain.read(key: KeychainKey.userName))
        // Legacy globals never land on another server.
        XCTAssertNil(ServerSessionStore.load(serverURL: serverB, from: keychain))
    }

    func testMigrationIsIdempotentAndKeepsExistingSession() throws {
        let keychain = MemoryKeychain()
        try keychain.save(key: KeychainKey.serverURL, value: serverA.absoluteString)
        try keychain.save(key: KeychainKey.accessToken, value: "stale-global")
        try ServerSessionStore.save(session(for: serverA, token: "real"), to: keychain)

        ServerSessionStore.migrateLegacyIfNeeded(keychain: keychain)

        XCTAssertEqual(ServerSessionStore.load(serverURL: serverA, from: keychain)?.token, "real")
    }

    func testMigrationWithoutCurrentServerDoesNothing() {
        let keychain = MemoryKeychain()
        try? keychain.save(key: KeychainKey.accessToken, value: "orphan")

        ServerSessionStore.migrateLegacyIfNeeded(keychain: keychain)

        // No server to attribute it to: keep the material, do not guess.
        XCTAssertEqual(keychain.read(key: KeychainKey.accessToken), "orphan")
    }
}
