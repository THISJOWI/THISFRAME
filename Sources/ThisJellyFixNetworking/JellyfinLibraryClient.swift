import Foundation
import ThisJellyFixCore

// MARK: - Response Wrappers

struct JellyfinItemsResponse: Decodable {
    let items: [JellyfinMediaItem]
    enum CodingKeys: String, CodingKey {
        case items = "Items"
    }
}

struct JellyfinViewsResponse: Decodable {
    let items: [LibraryView]
    enum CodingKeys: String, CodingKey {
        case items = "Items"
    }
}

struct JellyfinSeasonsResponse: Decodable {
    let items: [JellyfinSeason]
    enum CodingKeys: String, CodingKey {
        case items = "Items"
    }
}

struct JellyfinEpisodesResponse: Decodable {
    let items: [JellyfinEpisode]
    enum CodingKeys: String, CodingKey {
        case items = "Items"
    }
}

struct JellyfinPeopleResponse: Decodable {
    let items: [JellyfinPerson]
    enum CodingKeys: String, CodingKey {
        case items = "Items"
    }
}

// MARK: - Protocol

public protocol JellyfinLibraryProviding: Sendable {
    func fetchViews(userId: String, serverURL: URL, token: String) async throws -> [LibraryView]
    func fetchItems(userId: String, serverURL: URL, token: String, parentId: String?, includeTypes: String?, limit: Int, orderBy: String, filters: String?, startIndex: Int?) async throws -> [JellyfinMediaItem]
    func searchItems(userId: String, serverURL: URL, token: String, query: String, includeTypes: String?, limit: Int) async throws -> [JellyfinMediaItem]
    func fetchSeasons(userId: String, serverURL: URL, token: String, seriesId: String) async throws -> [JellyfinSeason]
    func fetchEpisodes(userId: String, serverURL: URL, token: String, seriesId: String, seasonId: String) async throws -> [JellyfinEpisode]
    func fetchResumeItems(userId: String, serverURL: URL, token: String, limit: Int) async throws -> [JellyfinMediaItem]
    /// Next unwatched episode per series (GET /Shows/NextUp). Returns episodes
    /// whose parent series has progress or was recently watched — used to keep
    /// a series visible in "Estás viendo" after the previous episode finishes.
    func fetchNextUp(userId: String, serverURL: URL, token: String, limit: Int) async throws -> [JellyfinMediaItem]
    /// Cast and crew of an item (GET /Users/{userId}/Items/{itemId}/People).
    func fetchPeople(userId: String, serverURL: URL, token: String, itemId: String) async throws -> [JellyfinPerson]
}

public extension JellyfinLibraryProviding {
    /// Convenience overload: rows load unpaged (`startIndex: nil`) by default.
    func fetchItems(userId: String, serverURL: URL, token: String, parentId: String?, includeTypes: String?, limit: Int, orderBy: String, filters: String?) async throws -> [JellyfinMediaItem] {
        try await fetchItems(
            userId: userId, serverURL: serverURL, token: token,
            parentId: parentId, includeTypes: includeTypes, limit: limit,
            orderBy: orderBy, filters: filters, startIndex: nil
        )
    }

    /// Default no-op so test stubs that only implement the old protocol shape
    /// still compile without needing to add fetchNextUp.
    func fetchNextUp(userId: String, serverURL: URL, token: String, limit: Int) async throws -> [JellyfinMediaItem] {
        return []
    }

    /// Default no-op so test stubs stay small; the real client implements it.
    func fetchPeople(userId: String, serverURL: URL, token: String, itemId: String) async throws -> [JellyfinPerson] {
        return []
    }
}


public struct JellyfinLibraryClient: JellyfinLibraryProviding {
    private let session: any JellyfinNetworkSession

    public init(session: any JellyfinNetworkSession = URLSession.shared) {
        self.session = session
    }

    public func fetchViews(userId: String, serverURL: URL, token: String) async throws -> [LibraryView] {
        let url = serverURL.appendingPathComponent("Users/\(userId)/Views")
        let data = try await fetchData(from: url, token: token)
        let response = try JSONDecoder().decode(JellyfinViewsResponse.self, from: data)
        return response.items
    }

    public func fetchItems(
        userId: String,
        serverURL: URL,
        token: String,
        parentId: String?,
        includeTypes: String?,
        limit: Int,
        orderBy: String,
        filters: String?,
        startIndex: Int? = nil
    ) async throws -> [JellyfinMediaItem] {
        var components = URLComponents(
            url: serverURL.appendingPathComponent("Users/\(userId)/Items"),
            resolvingAgainstBaseURL: false
        )!

        var queryItems = [
            URLQueryItem(name: "OrderBy", value: orderBy),
            URLQueryItem(name: "Descending", value: "true"),
            URLQueryItem(name: "Limit", value: String(limit)),
            // Jellyfin 10.11 groups movies into collections server-side: a
            // query without this param HIDES every movie that belongs to a
            // BoxSet behind the collection card ("no aparecen algunas pelis
            // porque están en una colección"). False = show the movies.
            URLQueryItem(name: "collapseBoxSetItems", value: "false"),
            // Descend into subfolders of the view (collections, genre
            // folders) — without it movies inside a subfolder vanish too.
            URLQueryItem(name: "Recursive", value: "true"),
            // Novelty badges are date-verified (NoveltyClassifier); the DTO
            // omits DateCreated/DateLastMediaAdded/Overview/Genres/ProviderIds
            // unless explicitly requested via Fields.
            URLQueryItem(
                name: "Fields",
                value: "DateCreated,DateLastMediaAdded,Overview,Genres,ProviderIds"
            ),
        ]

        if let parentId {
            queryItems.append(URLQueryItem(name: "ParentId", value: parentId))
        }
        if let includeTypes {
            queryItems.append(URLQueryItem(name: "IncludeItemTypes", value: includeTypes))
        }
        if let filters {
            queryItems.append(URLQueryItem(name: "Filters", value: filters))
        }
        if let startIndex {
            queryItems.append(URLQueryItem(name: "StartIndex", value: String(startIndex)))
        }

        components.queryItems = queryItems

        let data = try await fetchData(from: components.url!, token: token)
        let response = try JSONDecoder().decode(JellyfinItemsResponse.self, from: data)
        return response.items
    }

    public func fetchSeasons(userId: String, serverURL: URL, token: String, seriesId: String) async throws -> [JellyfinSeason] {        var components = URLComponents(
            url: serverURL.appendingPathComponent("Shows/\(seriesId)/Seasons"),
            resolvingAgainstBaseURL: false
        )!
        components.queryItems = [
            URLQueryItem(name: "userId", value: userId),
            // Season creation dates are the only verifiable "Nueva temporada"
            // signal (NoveltyClassifier.hasVerifiedNewSeason).
            URLQueryItem(name: "Fields", value: "DateCreated"),
        ]

        let data = try await fetchData(from: components.url!, token: token)
        let response = try JSONDecoder().decode(JellyfinSeasonsResponse.self, from: data)
        return response.items
    }

    public func fetchEpisodes(userId: String, serverURL: URL, token: String, seriesId: String, seasonId: String) async throws -> [JellyfinEpisode] {
        var components = URLComponents(
            url: serverURL.appendingPathComponent("Shows/\(seriesId)/Episodes"),
            resolvingAgainstBaseURL: false
        )!
        components.queryItems = [
            URLQueryItem(name: "userId", value: userId),
            URLQueryItem(name: "seasonId", value: seasonId),
        ]

        let data = try await fetchData(
            from: components.url!, token: token,
            // An episode's playback state lives on the server and changes
            // there — including when it was played from another client. A
            // cached answer would show a stale progress (or a stale "watched"
            // mark), so this request must always reach Jellyfin.
            cachePolicy: .reloadIgnoringLocalCacheData
        )
        let response = try JSONDecoder().decode(JellyfinEpisodesResponse.self, from: data)
        return response.items
    }

    public func fetchPeople(userId: String, serverURL: URL, token: String, itemId: String) async throws -> [JellyfinPerson] {
        // The user id is part of the signature for symmetry with the rest of
        // the client; the People endpoint itself is item-scoped.
        _ = userId
        let url = serverURL.appendingPathComponent("Items/\(itemId)/People")
        let data = try await fetchData(from: url, token: token)
        let response = try JSONDecoder().decode(JellyfinPeopleResponse.self, from: data)
        return response.items
    }

    public func searchItems(userId: String, serverURL: URL, token: String, query: String, includeTypes: String?, limit: Int) async throws -> [JellyfinMediaItem] {        var components = URLComponents(
            url: serverURL.appendingPathComponent("Users/\(userId)/Items"),
            resolvingAgainstBaseURL: false
        )!
        var queryItems = [
            URLQueryItem(name: "searchTerm", value: query),
            URLQueryItem(name: "Limit", value: String(limit)),
            URLQueryItem(name: "Recursive", value: "true"),
        ]
        if let includeTypes {
            queryItems.append(URLQueryItem(name: "IncludeItemTypes", value: includeTypes))
        }
        components.queryItems = queryItems
        let data = try await fetchData(from: components.url!, token: token)
        let response = try JSONDecoder().decode(JellyfinItemsResponse.self, from: data)
        return response.items
    }

    public func fetchResumeItems(userId: String, serverURL: URL, token: String, limit: Int) async throws -> [JellyfinMediaItem] {
        var components = URLComponents(
            url: serverURL.appendingPathComponent("Users/\(userId)/Items/Resume"),
            resolvingAgainstBaseURL: false
        )!
        components.queryItems = [
            URLQueryItem(name: "Limit", value: String(limit)),
            URLQueryItem(name: "IncludeItemTypes", value: "Movie,Episode"),
            URLQueryItem(name: "Recursive", value: "true"),
        ]

        let data = try await fetchData(
            from: components.url!, token: token,
            // The resume row must reflect what OTHER clients just played: a
            // cached response would keep serving pre-existing progress.
            cachePolicy: .reloadIgnoringLocalCacheData
        )
        // Raw evidence: is the server answering `Items: []` (then the answer
        // lives server-side) or dropping/failing the query?
        if let raw = String(data: data, encoding: .utf8) {
            TJFLog("resume raw (\(raw.count)b): \(raw.prefix(400))")
        }
        let response = try JSONDecoder().decode(JellyfinItemsResponse.self, from: data)
        return response.items
    }

    public func fetchNextUp(userId: String, serverURL: URL, token: String, limit: Int) async throws -> [JellyfinMediaItem] {
        var components = URLComponents(
            url: serverURL.appendingPathComponent("Shows/NextUp"),
            resolvingAgainstBaseURL: false
        )!
        components.queryItems = [
            URLQueryItem(name: "UserId", value: userId),
            URLQueryItem(name: "Limit", value: String(limit)),
            URLQueryItem(name: "Fields", value: "Overview,UserData"),
            // Don't disable: include series where the user already started
            // an episode so the series stays in "Estás viendo".
            URLQueryItem(name: "EnableResumable", value: "true"),
            URLQueryItem(name: "EnableRewatching", value: "false"),
        ]
        let data = try await fetchData(
            from: components.url!, token: token,
            cachePolicy: .reloadIgnoringLocalCacheData
        )
        if let raw = String(data: data, encoding: .utf8) {
            TJFLog("nextUp raw (\(raw.count)b): \(raw.prefix(400))")
        }
        let response = try JSONDecoder().decode(JellyfinItemsResponse.self, from: data)
        return response.items
    }


    // MARK: - Private

    private func fetchData(
        from url: URL,
        token: String,
        cachePolicy: URLRequest.CachePolicy = .useProtocolCachePolicy
    ) async throws -> Data {
        var request = URLRequest(url: url, cachePolicy: cachePolicy)
        request.timeoutInterval = 15
        request.setValue(
            "MediaBrowser Client=\"thisjellyfix\", Device=\"\(deviceOS)\", DeviceId=\"\(DeviceIdentifier().current())\", Version=\"0.1\", Token=\"\(token)\"",
            forHTTPHeaderField: "Authorization"
        )

        let (data, response) = try await session.data(for: request)

        guard let httpResponse = response as? HTTPURLResponse else {
            throw LibraryError.invalidResponse
        }

        switch httpResponse.statusCode {
        case 200: break
        case 401:
            TJFLog("GET \(url.absoluteString) status=401")
            throw LibraryError.unauthorized
        default:
            let bodyStr = String(data: data, encoding: .utf8) ?? "binary"
            TJFLog("GET \(url.absoluteString) status=\(httpResponse.statusCode) body=\(bodyStr.prefix(300))")
            throw LibraryError.serverError(httpResponse.statusCode)
        }

        return data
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

public enum LibraryError: LocalizedError, Equatable {
    case invalidResponse
    case unauthorized
    /// The server understood the request but the user is not allowed to do it
    /// (e.g. renaming a playlist or a user without elevation).
    case forbidden
    case serverError(Int)

    public var errorDescription: String? {
        switch self {
        case .invalidResponse: "Respuesta inválida del servidor."
        case .unauthorized: "Sesión expirada. Inicia sesión de nuevo."
        case .forbidden: "Tu servidor Jellyfin no permite esta acción."
        case .serverError(let code): "Error del servidor (código \(code))."
        }
    }
}
