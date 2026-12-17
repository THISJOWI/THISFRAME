import SwiftUI
import ThisJellyFixCore
import ThisJellyFixPlayback
import AVKit
#if os(iOS)
import AVFoundation
import UIKit
#elseif os(macOS)
import AppKit
#endif

// MARK: - Auto-advance Countdown Card

/// Netflix-style "next episode" card shown while the countdown runs. A
/// single button: it advances now, and the countdown shows how long until it
/// happens on its own. Tapping the screen anywhere still cancels it.
struct AutoAdvanceCard: View {
    let countdown: Double
    let onPlayNow: () -> Void

    var body: some View {
        Button(action: onPlayNow) {
            HStack(spacing: 8) {
                Image(systemName: "forward.end.fill")
                    .font(.subheadline)
                Text("Siguiente episodio")
                    .font(.subheadline.weight(.semibold))
                Text("\(Int(countdown.rounded(.up)))s")
                    .font(.caption.weight(.bold).monospacedDigit())
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(.white.opacity(0.18), in: Capsule())
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.black.opacity(0.6), in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Siguiente episodio en \(Int(countdown.rounded(.up))) segundos")
        .accessibilityHint("Pasa ya al siguiente episodio")
    }
}

// MARK: - Skip Segment Overlay

/// Netflix-style skip button(s) shown when the playhead is inside an
/// intro / recap / credits segment.
struct SkipSegmentOverlay: View {
    let segment: SegmentMarker
    let countdown: Double?
    let hasNextEpisode: Bool
    let onSkip: () -> Void
    let onPlayNext: () -> Void

    var body: some View {
        VStack(alignment: .trailing, spacing: 10) {
            if segment.type == .credits {
                // Ending: only "next episode" remains, no skip-to-end.
                if hasNextEpisode {
                    skipButton(label: "Siguiente episodio", icon: "forward.end.fill", action: onPlayNext)
                }
            } else {
                skipButton(label: label, icon: "fastforward", action: onSkip)
            }

            if let countdown {
                Text("Auto en \(Int(countdown.rounded(.up)))s")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.7))
            }
        }
    }

    private var label: String {
        switch segment.type {
        case .intro: "Saltar intro"
        case .recap: "Saltar resumen"
        case .credits: "Saltar créditos"
        }
    }

    /// Capsule pill matching the reference's bottom-right skip control:
    /// translucent gray fill, no hard border, white label.
    private func skipButton(label: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.subheadline)
                Text(label)
                    .font(.subheadline.weight(.semibold))
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .background(.gray.opacity(0.55), in: Capsule())
            .foregroundStyle(.white)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Post-playback related shelf

/// Netflix-style "what's next" shelf shown when a title reaches its natural
/// end: downloaded library titles related to what just finished.
struct PostPlaybackOverlay: View {
    let items: [JellyfinMediaItem]
    let serverURL: URL?
    let onPlay: (JellyfinMediaItem) -> Void
    let onDismiss: () -> Void

    var body: some View {
        ZStack(alignment: .bottom) {
            LinearGradient(
                colors: [.black.opacity(0.35), .black.opacity(0.94)],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()
            .contentShape(Rectangle())
            .onTapGesture(perform: onDismiss)

            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("A continuación")
                            .font(.title3.bold())
                            .foregroundStyle(.white)
                        Text("Descargados y relacionados con lo que acabas de ver")
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.7))
                    }
                    Spacer()
                    Button(action: onDismiss) {
                        Image(systemName: "xmark")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.white)
                            .frame(width: 34, height: 34)
                            .background(.white.opacity(0.16), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Cerrar recomendaciones")
                }
                .padding(.horizontal, 20)

                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 10) {
                        ForEach(items) { item in
                            Button {
                                onPlay(item)
                            } label: {
                                MediaCardView(
                                    item: item,
                                    imageURL: imageURL(for: item),
                                    revealWithRow: false
                                )
                            }
                            .mareaCardButtonStyle()
                        }
                    }
                    .padding(.horizontal, 20)
                    .scrollTargetLayout()
                }
                .scrollTargetBehavior(.viewAligned)
            }
            .padding(.top, 22)
            .padding(.bottom, 22)
            .background(
                MareaTheme.Colors.background.opacity(0.96),
                in: UnevenRoundedRectangle(
                    topLeadingRadius: 22,
                    bottomLeadingRadius: 0,
                    bottomTrailingRadius: 0,
                    topTrailingRadius: 22
                )
            )
        }
    }

    private func imageURL(for item: JellyfinMediaItem) -> URL? {
        guard let serverURL else { return nil }
        return item.artworkURL(serverURL: serverURL)
    }
}
