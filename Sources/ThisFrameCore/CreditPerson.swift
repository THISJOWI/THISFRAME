import Foundation

/// One person in a title's credits, normalized across Jellyfin and TMDB so
/// the same row renders library items and catalogue-only items.
public struct CreditPerson: Identifiable, Sendable, Hashable {
    public let id: String
    public let name: String
    /// Character played (actors, seiyus) or the job (producer, director…).
    public let role: String?
    /// Department / person type: "Actor", "Producer", "Director", "Writer"…
    public let kind: String?
    public let imageURL: URL?

    public init(
        id: String,
        name: String,
        role: String? = nil,
        kind: String? = nil,
        imageURL: URL? = nil
    ) {
        self.id = id
        self.name = name
        self.role = role
        self.kind = kind
        self.imageURL = imageURL
    }
}

/// A person entry of Jellyfin's `/Items/{id}/People` payload.
public struct JellyfinPerson: Decodable, Sendable, Identifiable, Equatable {
    public let id: String
    public let name: String
    /// Character name for actors (seiyus included), or the job title.
    public let role: String?
    /// Person type: Actor, Director, Producer, Writer, GuestStar…
    public let type: String?
    public let primaryImageTag: String?

    enum CodingKeys: String, CodingKey {
        case id = "Id"
        case name = "Name"
        case role = "Role"
        case type = "Type"
        case primaryImageTag = "PrimaryImageTag"
    }

    /// Normalized credit, with the avatar resolved against the server.
    public func credit(serverURL: URL) -> CreditPerson {
        var imageURL: URL?
        if primaryImageTag != nil {
            imageURL = serverURL
                .appendingPathComponent("Items/\(id)/Images/Primary")
                .appending(queryItems: [
                    URLQueryItem(name: "fillWidth", value: "160"),
                    URLQueryItem(name: "fillHeight", value: "160"),
                    URLQueryItem(name: "quality", value: "90"),
                ])
        }
        return CreditPerson(id: id, name: name, role: role, kind: type, imageURL: imageURL)
    }
}
