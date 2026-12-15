#if os(iOS) || os(macOS) || os(tvOS) || os(visionOS)
import SwiftUI
import ThisJellyFixCore
import ThisJellyFixDiscovery

/// Opens the best TMDB-matched YouTube trailer in YouTube (or the system
/// browser). The project does not embed web content, as required by AGENTS.md.
struct YouTubeTrailerButton: View {
    let title: String
    let tmdbId: String?
    let kind: CatalogItem.Kind

    @Environment(\.openURL) private var openURL
    @State private var isLoading = false

    var body: some View {
        Button {
            Task { await openTrailer() }
        } label: {
            Group {
                if isLoading {
                    ProgressView().tint(.white)
                } else {
                    Label("Ver tráiler", systemImage: "play.rectangle.fill")
                }
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .frame(minHeight: 44)
            .background(.black.opacity(0.36), in: Capsule())
            .overlay(Capsule().strokeBorder(.white.opacity(0.32), lineWidth: 0.75))
        }
        .mareaCardButtonStyle()
        .disabled(isLoading)
        .accessibilityHint("Abre el tráiler en YouTube")
    }

    @MainActor
    private func openTrailer() async {
        isLoading = true
        defer { isLoading = false }

        if let tmdbId,
           let key = IntegrationConfig().tmdbApiKey,
           !key.isEmpty,
           let trailer = try? await TMDBMetadataProvider(apiKey: key)
                .trailers(tmdbId: tmdbId, kind: kind).first,
           let url = trailer.youtubeURL {
            openURL(url)
            return
        }

        var components = URLComponents(string: "https://www.youtube.com/results")
        components?.queryItems = [URLQueryItem(name: "search_query", value: "\(title) tráiler oficial")]
        if let url = components?.url { openURL(url) }
    }
}
#endif
