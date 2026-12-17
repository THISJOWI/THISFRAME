import Foundation
import ThisJellyFixCore
import ThisJellyFixNetworking

// MARK: - Protocol

/// Metadata source for the discovery UI. Implementations are swappable:
/// adding a provider means adding a type, not touching the UI.
public protocol MetadataProvider: Sendable {
    /// Trending shelf for one media kind: series and movies get their own
    /// row instead of one mixed list.
    func trending(kind: CatalogItem.Kind) async throws -> [CatalogItem]
    func recommendations(tmdbId: String, kind: CatalogItem.Kind) async throws -> [CatalogItem]
    func search(query: String) async throws -> [CatalogItem]
}

/// A YouTube trailer (or teaser) returned by TMDB's videos endpoint.
public struct TMDBTrailer: Sendable, Equatable, Identifiable {
    public let key: String
    public let name: String
    public let type: String
    public let isOfficial: Bool

    public var id: String { key }
    public var youtubeURL: URL? {
        URL(string: "https://www.youtube.com/watch?v=\(key)")
    }
}

// MARK: - Errors

public enum MetadataProviderError: LocalizedError, Equatable {
    case unauthorized
    case serverError(Int)
    case invalidResponse
    case missingConfiguration

    public var errorDescription: String? {
        switch self {
        case .unauthorized: "API key rechazada por el proveedor de metadatos."
        case .serverError(let code): "El proveedor devolvió un error (código \(code))."
        case .invalidResponse: "Respuesta inválida del proveedor de metadatos."
        case .missingConfiguration: "Falta la API key del proveedor de metadatos."
        }
    }
}

// MARK: - TMDB

/// TMDB v3 client. Read-only metadata: trending, recommendations, search.
public struct TMDBMetadataProvider: MetadataProvider {
    public static let imageBase = URL(string: "https://image.tmdb.org/t/p")!

    private let apiKey: String
    private let baseURL: URL
    private let session: any JellyfinNetworkSession

    public init(
        apiKey: String,
        baseURL: URL = URL(string: "https://api.themoviedb.org")!,
        session: any JellyfinNetworkSession = URLSession.shared
    ) {
        self.apiKey = apiKey
        self.baseURL = baseURL
        self.session = session
    }

    public func trending(kind: CatalogItem.Kind) async throws -> [CatalogItem] {
        let media = kind == .movie ? "movie" : "tv"
        let response: PagedResults = try await get("/3/trending/\(media)/day")
        // The kind comes from the endpoint; media_type is just a cross-check.
        return response.results.compactMap { entry in
            guard let entryKind = entry.kind(mediaType: entry.mediaType ?? media) else { return nil }
            return entry.catalogItem(kind: entryKind)
        }
    }

    public func recommendations(tmdbId: String, kind: CatalogItem.Kind) async throws -> [CatalogItem] {
        let path = kind == .movie ? "/3/movie/\(tmdbId)/recommendations" : "/3/tv/\(tmdbId)/recommendations"
        // The recommendations payload has no media_type: kind comes from the endpoint.
        let response: PagedResults = try await get(path)
        return response.results.map { $0.catalogItem(kind: kind) }
    }

    public func search(query: String) async throws -> [CatalogItem] {
        let response: PagedResults = try await get("/3/search/multi", query: [
            URLQueryItem(name: "query", value: query),
        ])
        return response.results.compactMap { entry in
            guard let kind = entry.kind(mediaType: entry.mediaType) else { return nil }
            return entry.catalogItem(kind: kind)
        }
    }

    /// Fetch official YouTube trailers first, with teasers as a fallback.
    public func trailers(tmdbId: String, kind: CatalogItem.Kind) async throws -> [TMDBTrailer] {
        let media = kind == .movie ? "movie" : "tv"
        let response: TMDBVideosResponse = try await get("/3/\(media)/\(tmdbId)/videos")
        return response.results
            .filter { $0.site.caseInsensitiveCompare("YouTube") == .orderedSame && !$0.key.isEmpty }
            .map { TMDBTrailer(key: $0.key, name: $0.name, type: $0.type, isOfficial: $0.official) }
            .sorted { lhs, rhs in
                let leftRank = (lhs.isOfficial ? 2 : 0) + (lhs.type == "Trailer" ? 1 : 0)
                let rightRank = (rhs.isOfficial ? 2 : 0) + (rhs.type == "Trailer" ? 1 : 0)
                return leftRank > rightRank
            }
    }

    /// Cast and crew for a catalogue title, normalized for the shared row.
    /// Actors come first (seiyus are listed as actors with their character),
    /// then the crew: producers, directors, writers…
    public func credits(tmdbId: String, kind: CatalogItem.Kind) async throws -> [CreditPerson] {
        let media = kind == .movie ? "movie" : "tv"
        let response: TMDBCreditsResponse = try await get("/3/\(media)/\(tmdbId)/credits")
        return response.credits
    }

    // MARK: - HTTP

    private func get<T: Decodable>(_ path: String, query: [URLQueryItem] = []) async throws -> T {
        guard !apiKey.isEmpty else { throw MetadataProviderError.missingConfiguration }

        var components = URLComponents(url: baseURL.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        components.queryItems = [URLQueryItem(name: "api_key", value: apiKey)] + query

        var request = URLRequest(url: components.url!, cachePolicy: .reloadIgnoringLocalCacheData)
        request.timeoutInterval = 15

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw MetadataProviderError.invalidResponse
        }

        switch http.statusCode {
        case 200...299:
            return try JSONDecoder().decode(T.self, from: data)
        case 401:
            throw MetadataProviderError.unauthorized
        default:
            throw MetadataProviderError.serverError(http.statusCode)
        }
    }
}

// MARK: - TMDB payloads

private struct PagedResults: Decodable {
    let results: [TMDBEntry]
}

private struct TMDBVideosResponse: Decodable {
    let results: [TMDBVideoEntry]
}

private struct TMDBCreditsResponse: Decodable {
    let cast: [TMDBPersonEntry]
    let crew: [TMDBPersonEntry]

    /// Actors first, then the crew deduplicated by person (TMDB lists one
    /// entry per job, so a producer who also writes would repeat).
    var credits: [CreditPerson] {
        let actors = cast.prefix(24).map { entry in
            CreditPerson(
                id: "cast-\(entry.id)",
                name: entry.name,
                role: entry.character,
                kind: "Actor",
                imageURL: TMDBEntry.imageURL(path: entry.profilePath, size: "w185")
            )
        }

        var seen = Set<Int>()
        let crewMembers = crew.compactMap { entry -> CreditPerson? in
            guard seen.insert(entry.id).inserted else { return nil }
            return CreditPerson(
                id: "crew-\(entry.id)",
                name: entry.name,
                role: entry.job,
                kind: entry.department,
                imageURL: TMDBEntry.imageURL(path: entry.profilePath, size: "w185")
            )
        }

        return actors + crewMembers
    }
}

private struct TMDBPersonEntry: Decodable {
    let id: Int
    let name: String
    let character: String?
    let job: String?
    let department: String?
    let profilePath: String?

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case character
        case job
        case department
        case profilePath = "profile_path"
    }
}

private struct TMDBVideoEntry: Decodable {
    let key: String
    let name: String
    let site: String
    let type: String
    let official: Bool
}

private struct TMDBEntry: Decodable {
    let id: Int
    let mediaType: String?
    let title: String?
    let name: String?
    let overview: String?
    let posterPath: String?
    let backdropPath: String?
    let releaseDate: String?
    let firstAirDate: String?
    let voteAverage: Double?
    let genreIds: [Int]?
    let originalLanguage: String?

    enum CodingKeys: String, CodingKey {
        case id
        case mediaType = "media_type"
        case title
        case name
        case overview
        case posterPath = "poster_path"
        case backdropPath = "backdrop_path"
        case releaseDate = "release_date"
        case firstAirDate = "first_air_date"
        case voteAverage = "vote_average"
        case genreIds = "genre_ids"
        case originalLanguage = "original_language"
    }

    /// media_type comes from trending/search; callers with no media_type
    /// (recommendations) pass the endpoint's kind explicitly.
    func kind(mediaType: String?) -> CatalogItem.Kind? {
        switch mediaType {
        case "movie": return .movie
        case "tv": return .series
        default: return nil
        }
    }

    func catalogItem(kind: CatalogItem.Kind) -> CatalogItem {
        let rawDate = releaseDate ?? firstAirDate
        return CatalogItem(
            id: String(id),
            kind: kind,
            title: title ?? name ?? "",
            year: Self.year(from: rawDate),
            overview: overview,
            posterURL: Self.imageURL(path: posterPath, size: "w500"),
            backdropURL: Self.imageURL(path: backdropPath, size: "w780"),
            tmdbId: String(id),
            imdbId: nil,
            genreIds: genreIds ?? [],
            originalLanguage: originalLanguage,
            voteAverage: voteAverage
        )
    }

    static func year(from date: String?) -> Int? {
        guard let date, date.count >= 4 else { return nil }
        return Int(date.prefix(4))
    }

    static func imageURL(path: String?, size: String) -> URL? {
        guard let path, path.hasPrefix("/") else { return nil }
        return TMDBMetadataProvider.imageBase
            .appendingPathComponent(size)
            .appendingPathComponent(path)
    }
}
