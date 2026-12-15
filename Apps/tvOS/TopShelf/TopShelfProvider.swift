import Foundation
import TVServices
import ThisJellyFixCore
import ThisJellyFixNetworking

/// Top Shelf carousel shown behind THISFRAME on the Apple TV home screen:
/// the series of the connected Jellyfin library, most recently watched first.
///
/// It runs in its own extension process with no UI. Credentials come from the
/// shared Keychain (same access group as the app) and artwork is served by the
/// Jellyfin server, so no app group or local file access is needed.
final class TopShelfProvider: TVTopShelfContentProvider {
    override func loadTopShelfContent(
        completionHandler: @escaping (TVTopShelfContent?) -> Void
    ) {
        Task {
            completionHandler(await Self.makeContent())
        }
    }

    private static func makeContent() async -> TVTopShelfContent? {
        let keychain = KeychainStore()
        guard let serverRaw = keychain.read(key: KeychainKey.serverURL),
              let serverURL = URL(string: serverRaw),
              let token = keychain.read(key: KeychainKey.accessToken),
              !token.isEmpty,
              let userId = keychain.read(key: KeychainKey.userId)
        else { return nil }

        let client = JellyfinLibraryClient()
        guard let items = try? await client.fetchItems(
            userId: userId,
            serverURL: serverURL,
            token: token,
            parentId: nil,
            includeTypes: "Series",
            limit: 12,
            orderBy: "DatePlayed",
            filters: nil
        ), !items.isEmpty else { return nil }

        let carouselItems = items.compactMap { item -> TVTopShelfCarouselItem? in
            guard let image = JellyfinArtwork.url(
                for: item,
                serverURL: serverURL,
                shape: .landscape,
                targetWidth: 1740
            ) else { return nil }

            let shelfItem = TVTopShelfCarouselItem(identifier: item.id)
            shelfItem.title = item.name
            shelfItem.contextTitle = "En tu biblioteca"
            shelfItem.summary = item.overview
            shelfItem.setImageURL(image, for: .screenScale1x)
            shelfItem.setImageURL(image, for: .screenScale2x)
            return shelfItem
        }

        guard !carouselItems.isEmpty else { return nil }
        return TVTopShelfCarouselContent(style: .details, items: carouselItems)
    }
}
