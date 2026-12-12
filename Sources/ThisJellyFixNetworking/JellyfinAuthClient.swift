import Foundation
import ThisJellyFixCore

// MARK: - Result Model

public struct AuthenticationResult: Decodable, Sendable, Equatable {
    public let user: JellyfinUser
    public let accessToken: String
    public let serverId: String

    enum CodingKeys: String, CodingKey {
        case user = "User"
        case accessToken = "AccessToken"
        case serverId = "ServerId"
    }
}

// MARK: - Errors

public enum AuthError: LocalizedError, Equatable {
    case invalidCredentials
    case networkError(String)
    case serverError(Int)
    case invalidResponse

    public var errorDescription: String? {
        switch self {
        case .invalidCredentials:
            "Usuario o contraseña incorrectos."
        case .networkError(let message):
            "Error de red: \(message)"
        case .serverError(let code):
            "Error del servidor (código \(code))."
        case .invalidResponse:
            "El servidor devolvió una respuesta inesperada."
        }
    }
}

// MARK: - Network Protocol

public protocol JellyfinNetworkSession: Sendable {
    func data(for request: URLRequest) async throws -> (Data, URLResponse)
}

extension URLSession: JellyfinNetworkSession {}

// MARK: - Auth Protocol

public protocol JellyfinAuthenticating: Sendable {
    func authenticate(
        username: String,
        password: String,
        serverURL: URL,
        deviceId: String
    ) async throws -> AuthenticationResult

    /// Validates a stored token against `GET /Users/{id}` and returns the
    /// fresh user the server reports. 401 means the token is gone.
    func validateToken(
        userId: String,
        serverURL: URL,
        token: String,
        deviceId: String
    ) async throws -> JellyfinUser
}

// MARK: - Session revocation

/// Server-side logout. Separate from `JellyfinAuthenticating` on purpose:
/// adding a requirement there would break every existing conformer/mock.
public protocol JellyfinSessionRevoking: Sendable {
    /// Best-effort `POST /Sessions/Logout`. Never throws — logout must keep
    /// working offline and must never be blocked by a dead server.
    func revokeSession(serverURL: URL, token: String, deviceId: String) async
}

public struct JellyfinSessionRevoker: JellyfinSessionRevoking {
    private let session: any JellyfinNetworkSession

    public init(session: any JellyfinNetworkSession = URLSession.shared) {
        self.session = session
    }

    public func revokeSession(serverURL: URL, token: String, deviceId: String) async {
        var request = URLRequest(url: serverURL.appendingPathComponent("Sessions/Logout"))
        request.httpMethod = "POST"
        request.timeoutInterval = 8
        // Token travels in headers, never in the URL (SEC-02).
        request.setValue(token, forHTTPHeaderField: "X-Emby-Token")
        request.setValue(Self.authorizationHeader(deviceId: deviceId, token: token),
                         forHTTPHeaderField: "Authorization")
        do {
            let (_, response) = try await session.data(for: request)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                TJFLog("logout: server revocation returned \(http.statusCode)")
            }
        } catch {
            TJFLog("logout: server revocation failed — \(error.localizedDescription)")
        }
    }

    private static func authorizationHeader(deviceId: String, token: String) -> String {
        "MediaBrowser Client=\"thisjellyfix\", Device=\"\(deviceOS)\", DeviceId=\"\(deviceId)\", Version=\"0.1\", Token=\"\(token)\""
    }

    private static var deviceOS: String {
        #if os(macOS)
        "macOS"
        #elseif os(iOS)
        "iOS"
        #elseif os(tvOS)
        "tvOS"
        #elseif os(visionOS)
        "visionOS"
        #else
        "unknown"
        #endif
    }
}

// MARK: - Implementation

public struct JellyfinAuthClient: JellyfinAuthenticating {
    private let session: any JellyfinNetworkSession

    public init(session: any JellyfinNetworkSession = URLSession.shared) {
        self.session = session
    }

    public func authenticate(
        username: String,
        password: String,
        serverURL: URL,
        deviceId: String
    ) async throws -> AuthenticationResult {
        let endpoint = serverURL.appendingPathComponent("Users/AuthenticateByName")

        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(
            authorizationHeader(deviceId: deviceId),
            forHTTPHeaderField: "Authorization"
        )

        let body = ["Username": username, "Pw": password]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let data: Data
        let response: URLResponse

        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw AuthError.networkError(error.localizedDescription)
        }

        guard let httpResponse = response as? HTTPURLResponse else {
            throw AuthError.invalidResponse
        }

        switch httpResponse.statusCode {
        case 200:
            break
        case 401:
            throw AuthError.invalidCredentials
        default:
            throw AuthError.serverError(httpResponse.statusCode)
        }

        do {
            return try JSONDecoder().decode(AuthenticationResult.self, from: data)
        } catch {
            throw AuthError.invalidResponse
        }
    }

    public func validateToken(
        userId: String,
        serverURL: URL,
        token: String,
        deviceId: String
    ) async throws -> JellyfinUser {
        let endpoint = serverURL.appendingPathComponent("Users/\(userId)")

        var request = URLRequest(url: endpoint)
        request.timeoutInterval = 15
        request.setValue(
            authorizationHeader(deviceId: deviceId, token: token),
            forHTTPHeaderField: "Authorization"
        )

        let data: Data
        let response: URLResponse

        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw AuthError.networkError(error.localizedDescription)
        }

        guard let httpResponse = response as? HTTPURLResponse else {
            throw AuthError.invalidResponse
        }

        switch httpResponse.statusCode {
        case 200:
            break
        case 401:
            throw AuthError.invalidCredentials
        default:
            throw AuthError.serverError(httpResponse.statusCode)
        }

        do {
            return try JSONDecoder().decode(JellyfinUser.self, from: data)
        } catch {
            throw AuthError.invalidResponse
        }
    }

    // MARK: - Private

    private func authorizationHeader(deviceId: String) -> String {
        "MediaBrowser Client=\"thisjellyfix\", Device=\"\(deviceOS)\", DeviceId=\"\(deviceId)\", Version=\"0.1\""
    }

    private func authorizationHeader(deviceId: String, token: String) -> String {
        "MediaBrowser Client=\"thisjellyfix\", Device=\"\(deviceOS)\", DeviceId=\"\(deviceId)\", Version=\"0.1\", Token=\"\(token)\""
    }

    private var deviceOS: String {
        #if os(macOS)
        "macOS"
        #elseif os(iOS)
        "iOS"
        #elseif os(tvOS)
        "tvOS"
        #elseif os(visionOS)
        "visionOS"
        #else
        "unknown"
        #endif
    }
}
