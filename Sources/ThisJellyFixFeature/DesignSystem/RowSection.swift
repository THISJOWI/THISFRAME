import SwiftUI
import ThisJellyFixCore

/// Horizontal content row with a title, optional "Ver todo" link and
/// peek-style scrolling (the next card peeks in from the trailing edge).
struct RowSection: View {
    let title: String
    let items: [JellyfinMediaItem]
    /// Landscape 16:9 cards (resume row) instead of portrait posters.
    var wide: Bool = false
    /// Badge overlay per card (nil = no badge).
    var badgeFor: ((JellyfinMediaItem) -> CardBadge?)? = nil
    /// Builds the poster URL for a card.
    var imageURL: (JellyfinMediaItem) -> URL?
    /// Fallback poster for wide cards whose Thumb/Backdrop frame is missing.
    var fallbackImageURL: ((JellyfinMediaItem) -> URL?)? = nil
    /// Direct playback (episodes/movies) bypasses DetailView.
    var onPlayDirect: ((JellyfinMediaItem) -> Void)? = nil
    /// "Ver todo" handler — nil hides the link (tvOS/visionOS).
    var onSeeAll: (() -> Void)? = nil
    /// Caption under the title (recommendation reason) — nil hides it.
    var subtitle: String? = nil
    /// Entrance motion runs only on the first visit; when the library is
    /// already loaded (returning from detail/player) rows appear in place
    /// instead of re-animating on every appearance.
    var animatesEntrance: Bool = true

    @State private var appeared = false

    var body: some View {
        VStack(alignment: .leading, spacing: MareaTheme.Spacing.sm) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.title2.bold())
                    if let subtitle {
                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer()
                if let onSeeAll {
                    Button(action: onSeeAll) {
                        HStack(spacing: 3) {
                            Text("Ver todo")
                                .font(.subheadline.weight(.semibold))
                            Image(systemName: "chevron.right")
                                .font(.caption.bold())
                        }
                        .foregroundStyle(MareaTheme.Colors.accentText)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, MareaTheme.Spacing.xl)
            content
        }
        .opacity(appeared ? 1 : 0)
        .offset(y: appeared ? 0 : 20)
        .onAppear {
            guard !appeared else { return }
            guard animatesEntrance else {
                appeared = true
                return
            }
            withAnimation(.spring(response: 0.5, dampingFraction: 0.85).delay(0.05)) {
                appeared = true
            }
        }
    }

    /// iPhone/tvOS/visionOS: horizontal peek scrolling (Netflix feel).
    /// macOS: wrapping grid — wide windows fill up instead of one small
    /// strip of posters beside empty space.
    @ViewBuilder
    private var content: some View {
        #if os(macOS)
        if wide {
            horizontalRows
        } else {
            FlowLayoutRows
        }
        #else
        horizontalRows
        #endif
    }

    private var horizontalRows: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            // Plain momentum scrolling, matching the catalogue shelves: no
            // snapping, so a swipe glides instead of stopping card by card.
            LazyHStack(alignment: .top, spacing: MareaTheme.Spacing.md) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    card(for: item, index: index)
                }
            }
            // Same leading inset as the row title above, so posters line up
            // with their section text.
            .padding(.horizontal, MareaTheme.Spacing.xl)
        }
        #if os(tvOS)
        // PX-02: one focus section per row so the remote moves predictably
        // between shelves instead of getting stuck at the row edge.
        .focusSection()
        #endif
    }

    #if os(macOS)
    private var FlowLayoutRows: some View {
        WrapLayout(spacing: MareaTheme.Spacing.md) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                card(for: item, index: index)
            }
        }
        .padding(.horizontal, MareaTheme.Spacing.xl)
    }
    #endif

    @ViewBuilder
    private func card(for item: JellyfinMediaItem, index: Int) -> some View {
        let card = cardView(for: item, index: index)

        if item.type == "Episode", let onPlayDirect {
            // Episodes still start playback directly (resume / next up).
            // Movies open their detail sheet instead: pressing a poster
            // must show cast, synopsis and actions, never start a video.
            Button { onPlayDirect(item) } label: { card }
                .mareaCardButtonStyle()
        } else {
            NavigationLink(value: item) { card }
                .mareaCardButtonStyle()
        }
    }

    private func cardView(for item: JellyfinMediaItem, index: Int) -> AnyView {
        // Cards that appear while the user scrolls are shown already in
        // place: only the first reveal of the row is animated.
        let animates = !appeared

        if wide {
            // "Estás viendo": dedicated panoramic card — 16:9 backdrop with
            // title on the scrim and a progress bar on the lower edge.
            return AnyView(
                ResumeCardView(
                    item: item,
                    imageURL: imageURL(item),
                    fallbackImageURL: fallbackImageURL?(item)
                )
                .cardEntrance(index: index, animates: animates)
            )
        }
        return AnyView(MediaCardView(
            item: item,
            imageURL: imageURL(item),
            wide: wide,
            fallbackImageURL: fallbackImageURL?(item),
            badge: badgeFor?(item),
            appearIndex: index,
            revealWithRow: animates
        ))
    }
}
