import Foundation
import Security

// MARK: - Per-server session
//
// BUG (SEC-01): the session used to live in four GLOBAL Keychain keys
// (`accessToken`, `userId`, `userName`, `serverURL`). `AuthModel` restored
// them without knowing which server they belonged to, so switching servers
// reused the previous server's token and library.
//
// A `ServerSession` is bound to ONE canonical server identity
// (`SavedServersStore.dedupeKey`) and stored under its own Keychain account.
// The legacy globals are migration material only: they are consumed once,
// assigned to the server recorded in `KeychainKey.serverURL`, and removed.

/// Token + user for a single Jellyfin server.
public struct ServerSession: Codable, Equatable, Sendable {
    /// Canonical server URL this session belongs to.
    public let serverURL: URL
    public let token: String
    public let userId: String
    public let userName: String

    public init(serverURL: URL, token: String, userId: String, userName: String) {
        self.serverURL = serverURL
        self.token = token
        self.userId = userId
        self.userName = userName
    }
}

// MARK: - Store

/// Keychain-backed storage for per-server sessions.
///
/// Layout:
/// - one JSON blob per server under `com.thisjellyfix.auth.session.<identity>`
/// - an index (`com.thisjellyfix.auth.sessionIndex`) with the identities that
///   have a blob, so `deleteAll` never has to enumerate the whole Keychain.
///
/// No token ever touches `UserDefaults`; everything stays in the Keychain.
public enum ServerSessionStore {
    public static let keyPrefix = "com.thisjellyfix.auth.session."
    public static let indexKey = "com.thisjellyfix.auth.sessionIndex"

    /// Canonical identity of a server (lowercased, no trailing slash).
    public static func identity(for serverURL: URL) -> String {
        SavedServersStore.dedupeKey(for: serverURL)
    }

    /// Keychain account used for `serverURL`.
    public static func storageKey(for serverURL: URL) -> String {
        keyPrefix + identity(for: serverURL)
    }

    // MARK: Read / write

    public static func load(serverURL: URL, from keychain: any KeychainStoring) -> ServerSession? {
        guard let raw = keychain.read(key: storageKey(for: serverURL)),
              let data = raw.data(using: .utf8),
              let session = try? JSONDecoder().decode(ServerSession.self, from: data)
        else { return nil }
        // Defensive: a blob written under another server's key must never be
        // handed back (a rename/copy bug would otherwise cross sessions).
        guard identity(for: session.serverURL) == identity(for: serverURL) else {
            TJFLog("session: stored session identity mismatch for \(identity(for: serverURL))")
            return nil
        }
        return session
    }

    public static func save(_ session: ServerSession, to keychain: any KeychainStoring) throws {
        let data = try JSONEncoder().encode(session)
        guard let raw = String(data: data, encoding: .utf8) else {
            throw KeychainError.saveFailed(errSecParam)
        }
        try keychain.save(key: storageKey(for: session.serverURL), value: raw)
        var index = loadIndex(from: keychain)
        let id = identity(for: session.serverURL)
        if !index.contains(id) {
            index.append(id)
            persistIndex(index, to: keychain)
        }
    }

    /// Removes the session of ONE server. Other servers keep theirs.
    public static func delete(serverURL: URL, from keychain: any KeychainStoring) throws {
        try keychain.delete(key: storageKey(for: serverURL))
        var index = loadIndex(from: keychain)
        index.removeAll { $0 == identity(for: serverURL) }
        persistIndex(index, to: keychain)
    }

    /// Removes every stored session ("sign out everywhere" / account reset).
    public static func deleteAll(from keychain: any KeychainStoring) throws {
        for id in loadIndex(from: keychain) {
            try keychain.delete(key: keyPrefix + id)
        }
        try keychain.delete(key: indexKey)
    }

    // MARK: Legacy migration

    /// Consumes the pre-isolation global keys exactly once.
    ///
    /// The legacy globals recorded no server, so the only safe assignment is
    /// the server `KeychainKey.serverURL` points at (both were written by the
    /// same `login()`). They are removed afterwards so a later server switch
    /// can never resurrect them.
    public static func migrateLegacyIfNeeded(keychain: any KeychainStoring) {
        let legacyKeys = [KeychainKey.accessToken, KeychainKey.userId, KeychainKey.userName]

        guard let serverString = keychain.read(key: KeychainKey.serverURL),
              let serverURL = (try? ServerAddress.normalizedURL(from: serverString))
                ?? URL(string: serverString)
        else {
            // No "current server" → the legacy blob cannot be attributed.
            // Leave it untouched: the next launch may still have the pointer.
            return
        }

        // Already migrated (or a real session exists): the globals are stale.
        if load(serverURL: serverURL, from: keychain) != nil {
            removeLegacyGlobals(keychain)
            return
        }

        guard let token = keychain.read(key: KeychainKey.accessToken), !token.isEmpty,
              let userId = keychain.read(key: KeychainKey.userId),
              let userName = keychain.read(key: KeychainKey.userName)
        else {
            removeLegacyGlobals(keychain)
            return
        }

        do {
            try save(
                ServerSession(serverURL: serverURL, token: token, userId: userId, userName: userName),
                to: keychain
            )
            removeLegacyGlobals(keychain)
            TJFLog("session: migrated legacy session to \(identity(for: serverURL))")
        } catch {
            // Rollback contract: keep the legacy keys intact so the user is
            // not logged out by a failed migration.
            TJFLog("session: legacy migration failed — keeping legacy keys: \(error.localizedDescription)")
        }
    }

    private static func removeLegacyGlobals(_ keychain: any KeychainStoring) {
        for key in [KeychainKey.accessToken, KeychainKey.userId, KeychainKey.userName] {
            try? keychain.delete(key: key)
        }
    }

    // MARK: Index

    private static func loadIndex(from keychain: any KeychainStoring) -> [String] {
        guard let raw = keychain.read(key: indexKey),
              let data = raw.data(using: .utf8),
              let ids = try? JSONDecoder().decode([String].self, from: data)
        else { return [] }
        return ids
    }

    private static func persistIndex(_ ids: [String], to keychain: any KeychainStoring) {
        guard let data = try? JSONEncoder().encode(ids),
              let raw = String(data: data, encoding: .utf8)
        else { return }
        do { try keychain.save(key: indexKey, value: raw) }
        catch { TJFLog("session: index update failed: \(error.localizedDescription)") }
    }
}
