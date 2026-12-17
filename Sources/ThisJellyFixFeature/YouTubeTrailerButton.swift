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
    /// Compact circular icon (hero) instead of the labelled capsule.
    var iconOnly: Bool = false

    @Environment(\.openURL) private var openURL
    @State private var isLoading = false

    var body: some View {
        Button {
            Task { await openTrailer() }
        } label: {
            if iconOnly {
                Group {
                    if isLoading {
                        ProgressView().tint(.white)
                    } else {
                        Image(systemName: "play.rectangle.fill")
                            .font(.system(size: 17, weight: .bold))
                            .foregroundStyle(.white)
                    }
                }
                .frame(width: 46, height: 46)
                .background(.black.opacity(0.36), in: Circle())
                .overlay(Circle().strokeBorder(.white.opacity(0.32), lineWidth: 0.75))
                .contentShape(Circle())
            } else {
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
        }
        .mareaCardButtonStyle()
        .disabled(isLoading)
        .accessibilityLabel("Ver tráiler")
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
