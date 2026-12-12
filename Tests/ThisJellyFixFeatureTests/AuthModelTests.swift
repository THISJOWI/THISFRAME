import XCTest
import ThisJellyFixCore
import ThisJellyFixNetworking
@testable import ThisJellyFixFeature

@MainActor
final class AuthModelTests: XCTestCase {
    private let serverURL = URL(string: "http://localhost:8096")!

    private func makeKeychain() -> MockKeychain {
        MockKeychain(storage: [
            // Legacy pre-isolation globals, consumed by the one-shot
            // migration into the server-scoped session.
            KeychainKey.accessToken: "stored-token",
            KeychainKey.userId: "u1",
            KeychainKey.userName: "Joel",
            KeychainKey.serverURL: serverURL.absoluteString,
        ])
    }

    func testRestoreSessionInvalidTokenClearsKeychainAndReturnsFalse() async {
        let keychain = makeKeychain()
        let authClient = MockAuthClient(
            validateTokenResult: .failure(AuthError.invalidCredentials)
        )
        let model = AuthModel(authClient: authClient, keychain: keychain, deviceId: "dev-1")

        let restored = await model.restoreSession(serverURL: serverURL)

        XCTAssertFalse(restored)
        XCTAssertNil(ServerSessionStore.load(serverURL: serverURL, from: keychain))
        XCTAssertFalse(model.isAuthenticated)
        XCTAssertNil(model.currentUser)
        XCTAssertEqual(authClient.validateTokenCallCount, 1)
    }

    func testRestoreSessionValidTokenPopulatesUserAndReturnsTrue() async {
        let keychain = makeKeychain()
        let authClient = MockAuthClient(
            validateTokenResult: .success(JellyfinUser(id: "u1", name: "Joel"))
        )
        let model = AuthModel(authClient: authClient, keychain: keychain, deviceId: "dev-1")

        let restored = await model.restoreSession(serverURL: serverURL)

        XCTAssertTrue(restored)
        XCTAssertTrue(model.isAuthenticated)
        XCTAssertEqual(model.currentUser?.name, "Joel")
        XCTAssertEqual(model.currentUser?.id, "u1")
        // Valid session keeps the stored token, now scoped to its server.
        XCTAssertEqual(
            ServerSessionStore.load(serverURL: serverURL, from: keychain)?.token,
            "stored-token"
        )
    }

    func testRestoreSessionTransientNetworkFailureKeepsSession() async {
        let keychain = makeKeychain()
        let authClient = MockAuthClient(
            validateTokenResult: .failure(AuthError.networkError("offline"))
        )
        let model = AuthModel(authClient: authClient, keychain: keychain, deviceId: "dev-1")

        let restored = await model.restoreSession(serverURL: serverURL)

        // Offline is not a logout: the user keeps their session.
        XCTAssertTrue(restored)
        XCTAssertTrue(model.isAuthenticated)
        XCTAssertEqual(
            ServerSessionStore.load(serverURL: serverURL, from: keychain)?.token,
            "stored-token"
        )
    }

    func testSessionsAreIsolatedPerServer() async {
        let otherURL = URL(string: "https://other.example.com")!
        let keychain = makeKeychain()
        try? ServerSessionStore.save(
            ServerSession(serverURL: otherURL, token: "other-token",
                          userId: "u2", userName: "Ana"),
            to: keychain
        )
        let authClient = MockAuthClient(
            validateTokenResult: .success(JellyfinUser(id: "u1", name: "Joel"))
        )
        let model = AuthModel(authClient: authClient, keychain: keychain, deviceId: "dev-1",
                              revoker: MockSessionRevoker())

        model.activate(serverURL: otherURL)
        XCTAssertEqual(model.token, "other-token")
        XCTAssertEqual(model.currentUser?.name, "Ana")

        model.activate(serverURL: serverURL)
        XCTAssertEqual(model.token, "stored-token")
        XCTAssertEqual(model.currentUser?.name, "Joel")

        // Logging out of one server must not touch the other's credential.
        model.logout()
        XCTAssertNil(ServerSessionStore.load(serverURL: serverURL, from: keychain))
        XCTAssertEqual(
            ServerSessionStore.load(serverURL: otherURL, from: keychain)?.token,
            "other-token"
        )
    }

    func testServerWithoutSessionIsNotAuthenticated() {
        let keychain = MockKeychain(storage: [:])
        let model = AuthModel(
            authClient: MockAuthClient(validateTokenResult: .success(JellyfinUser(id: "u1", name: "Joel"))),
            keychain: keychain,
            deviceId: "dev-1"
        )

        model.activate(serverURL: serverURL)

        XCTAssertFalse(model.isAuthenticated)
        XCTAssertNil(model.token)
        XCTAssertNil(model.currentUser)
    }
}
