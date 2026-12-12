import Foundation
import Observation
import ThisJellyFixCore
import ThisJellyFixNetworking

@MainActor
@Observable
final class AuthModel {
    // MARK: - Login fields
    var username = ""
    var password = ""
    var isAuthenticating = false
    var errorMessage: String?

    // MARK: - Auth state
    var isAuthenticated = false
    var currentUser: JellyfinUser?
    /// Session token cached in memory at restore/login. Views read THIS
    /// instead of the Keychain: a `KeychainStore().read` inside a SwiftUI
    /// `body` re-ran SecItemCopyMatching on every re-render — the per-frame
    /// driver of the keychain prompt storm.
    private(set) var token: String?
    /// Server whose session is currently loaded. Every read/write of the
    /// Keychain is scoped to this identity (SEC-01).
    private(set) var activeServerURL: URL?

    // MARK: - Dependencies
    private let authClient: any JellyfinAuthenticating
    private let keychain: any KeychainStoring
    private let revoker: any JellyfinSessionRevoking
    private let deviceId: String

    init(
        authClient: any JellyfinAuthenticating = JellyfinAuthClient(),
        keychain: any KeychainStoring = KeychainStore(),
        deviceId: String? = nil,
        revoker: any JellyfinSessionRevoking = JellyfinSessionRevoker()
    ) {
        self.authClient = authClient
        self.keychain = keychain
        self.revoker = revoker
        self.deviceId = deviceId ?? DeviceIdentifier(keychain: keychain).current()

        // One-shot upgrade of the pre-isolation global keys into a
        // server-scoped session.
        ServerSessionStore.migrateLegacyIfNeeded(keychain: keychain)

        // Restore synchronously (Keychain reads, no network) so the FIRST
        // frame is already Home. Restoring after first paint flashed LoginView
        // and rebuilt the whole tree three times on every launch.
        //
        // The stored session is loaded for the server the user was last on,
        // never for "whatever server happens to be selected later".
        if let urlString = keychain.read(key: KeychainKey.serverURL),
           let serverURL = (try? ServerAddress.normalizedURL(from: urlString))
            ?? URL(string: urlString) {
            activate(serverURL: serverURL)
        }
    }

    // MARK: - Server binding

    /// Loads the session belonging to `serverURL` (or clears it when that
    /// server has none). Synchronous and side-effect free: switching servers
    /// must never reuse the previous server's token.
    func activate(serverURL: URL) {
        activeServerURL = serverURL
        errorMessage = nil

        guard let session = ServerSessionStore.load(serverURL: serverURL, from: keychain),
              !session.token.isEmpty
        else {
            token = nil
            currentUser = nil
            isAuthenticated = false
            return
        }

        token = session.token
        currentUser = JellyfinUser(id: session.userId, name: session.userName)
        isAuthenticated = true
    }

    /// True when `serverURL` has a stored session that has not been activated.
    func hasStoredSession(for serverURL: URL) -> Bool {
        ServerSessionStore.load(serverURL: serverURL, from: keychain) != nil
    }

    /// Drops the in-memory session WITHOUT touching the Keychain (the user
    /// disconnected from the current server; its credential stays available
    /// if they pick it again).
    func deactivate() {
        activeServerURL = nil
        token = nil
        currentUser = nil
        isAuthenticated = false
        errorMessage = nil
    }

    // MARK: - Login

    func login(serverURL: URL) async {
        isAuthenticating = true
        errorMessage = nil
        defer { isAuthenticating = false }

        do {
            let result = try await authClient.authenticate(
                username: username,
                password: password,
                serverURL: serverURL,
                deviceId: deviceId
            )

            let session = ServerSession(
                serverURL: serverURL,
                token: result.accessToken,
                userId: result.user.id,
                userName: result.user.name
            )

            // Snapshot any previous session for THIS server so a failed write
            // cannot strand the user without a working credential.
            let previous = ServerSessionStore.load(serverURL: serverURL, from: keychain)

            do {
                // "Current server" is written first so the session blob is
                // never orphaned from the pointer the next launch reads.
                try keychain.save(key: KeychainKey.serverURL, value: serverURL.absoluteString)
                try ServerSessionStore.save(session, to: keychain)
            } catch {
                if let previous {
                    try? ServerSessionStore.save(previous, to: keychain)
                } else {
                    try? ServerSessionStore.delete(serverURL: serverURL, from: keychain)
                    try? keychain.delete(key: KeychainKey.serverURL)
                }
                throw error
            }

            activeServerURL = serverURL
            currentUser = result.user
            token = result.accessToken
            isAuthenticated = true

            // Clear form
            password = ""
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - Restore session

    func restoreSession(serverURL: URL) async -> Bool {
        guard let session = ServerSessionStore.load(serverURL: serverURL, from: keychain),
              !session.token.isEmpty
        else {
            if activeServerURL?.absoluteString == serverURL.absoluteString {
                token = nil
                currentUser = nil
                isAuthenticated = false
            }
            return false
        }

        do {
            let user = try await authClient.validateToken(
                userId: session.userId, serverURL: serverURL, token: session.token, deviceId: deviceId
            )
            self.activeServerURL = serverURL
            self.token = session.token
            currentUser = user.name.isEmpty
                ? JellyfinUser(id: user.id, name: session.userName, primaryImageTag: user.primaryImageTag)
                : user
            isAuthenticated = true

            // Refresh the cached profile (name/avatar can change server-side).
            if user.id != session.userId || user.name != session.userName {
                try? ServerSessionStore.save(
                    ServerSession(serverURL: serverURL, token: session.token,
                                  userId: user.id, userName: user.name),
                    to: keychain
                )
            }
            return true
        } catch let authError as AuthError {
            switch authError {
            case .invalidCredentials, .serverError(401):
                // The token is genuinely dead: evict it so the next launch
                // does not retry a rejected credential.
                TJFLog("restoreSession: token rejected — clearing session for \(SavedServersStore.dedupeKey(for: serverURL))")
                clearSession(serverURL: serverURL, revokeOnServer: false)
                return false
            case .networkError, .serverError, .invalidResponse:
                // Transient (offline, 5xx, captive portal). Keeping the
                // session lets the user in offline instead of being logged
                // out by a flaky network (SEC-10).
                TJFLog("restoreSession: transient failure — keeping session: \(authError.localizedDescription)")
                activate(serverURL: serverURL)
                return isAuthenticated
            }
        } catch {
            TJFLog("restoreSession: transient failure — keeping session: \(error.localizedDescription)")
            activate(serverURL: serverURL)
            return isAuthenticated
        }
    }

    // MARK: - Logout

    func logout() {
        guard let serverURL = activeServerURL ?? currentKeychainServerURL() else {
            clearInMemoryState()
            removeLegacyGlobals()
            SpotlightIndexer.shared.deleteAll()
            return
        }
        let revokedToken = token
        clearSession(serverURL: serverURL, revokeOnServer: true, fallbackToken: revokedToken)
        SpotlightIndexer.shared.deleteAll()
    }

    /// Removes ONE server's session. Other servers keep theirs.
    private func clearSession(
        serverURL: URL,
        revokeOnServer: Bool,
        fallbackToken: String? = nil
    ) {
        let tokenToRevoke = fallbackToken ?? token

        do { try ServerSessionStore.delete(serverURL: serverURL, from: keychain) }
        catch { TJFLog("logout: session delete failed: \(error.localizedDescription)") }
        // The "current server" pointer only describes the session being
        // cleared; a stale pointer would resurrect it on the next launch.
        if currentKeychainServerURL().map({ SavedServersStore.dedupeKey(for: $0) })
            == SavedServersStore.dedupeKey(for: serverURL) {
            try? keychain.delete(key: KeychainKey.serverURL)
        }
        removeLegacyGlobals()

        if activeServerURL.map({ SavedServersStore.dedupeKey(for: $0) })
            == SavedServersStore.dedupeKey(for: serverURL) {
            clearInMemoryState()
        }

        if revokeOnServer, let tokenToRevoke, !tokenToRevoke.isEmpty {
            let revoker = self.revoker
            let deviceId = self.deviceId
            // Fire-and-forget: the UI must not wait for a server that may be
            // offline. The local credential is already gone.
            Task.detached(priority: .utility) {
                await revoker.revokeSession(serverURL: serverURL, token: tokenToRevoke, deviceId: deviceId)
            }
        }
    }

    private func clearInMemoryState() {
        currentUser = nil
        token = nil
        activeServerURL = nil
        isAuthenticated = false
        username = ""
        password = ""
        errorMessage = nil
    }

    private func currentKeychainServerURL() -> URL? {
        guard let raw = keychain.read(key: KeychainKey.serverURL) else { return nil }
        return (try? ServerAddress.normalizedURL(from: raw)) ?? URL(string: raw)
    }

    /// Pre-isolation leftovers that could re-authenticate a cleared server.
    private func removeLegacyGlobals() {
        for key in [KeychainKey.accessToken, KeychainKey.userId, KeychainKey.userName] {
            do { try keychain.delete(key: key) }
            catch { TJFLog("logout: keychain delete \(key) failed: \(error.localizedDescription)") }
        }
    }
}
