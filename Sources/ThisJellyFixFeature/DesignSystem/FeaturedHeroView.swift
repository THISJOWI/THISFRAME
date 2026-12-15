import SwiftUI
import ThisJellyFixCore

/// A series plus the episode the viewer would resume, if any.
///
/// Home feeds this from the real Jellyfin rows: the series itself comes from
/// the Series / recently-added shelves, the episode from "Estás viendo".
struct FeaturedSeries: Identifiable {
    let series: JellyfinMediaItem
    let resumeEpisode: JellyfinMediaItem?

    var id: String { series.id }
}

/// Cinematic banner at the top of Home, dedicated to recommended series.
///
/// The brand header (icon, wordmark, action pill) is part of the same
/// composition: it sits on the artwork behind a top scrim instead of in a
/// separate bar above it. Artwork, copy and actions all come from Jellyfin.
struct FeaturedHeroView<Header: View>: View {
    let items: [FeaturedSeries]
    let serverURL: URL
    /// Plays the in-progress episode, or opens the series when there is none.
    let onPrimaryAction: (FeaturedSeries) -> Void
    /// Opens the series detail screen.
    let onMoreInfo: (FeaturedSeries) -> Void
    /// Brand header rendered inside the hero (logo, wordmark, action pill).
    @ViewBuilder let header: () -> Header
    /// Overscroll amount (points dragged past the top edge). 0 = normal state.
    /// Drives the elastic expansion inspired by Apple TV's hero overscroll.
    var overscrollAmount: CGFloat = 0

    @State private var selectedID: JellyfinMediaItem.ID?
    /// Auto-rotation pauses for people who asked the system to reduce motion.
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Overscroll actually applied: capped so a violent drag never blows the
    /// hero out of proportion, and zero for people who asked the system to
    /// reduce motion.
    private var effectiveOverscroll: CGFloat {
        reduceMotion ? 0 : min(overscrollAmount, 220)
    }

    /// Height of the hero when expanded by overscroll. Each point of overscroll
    /// adds a fraction of a point to the hero's height, so the drag intensity
    /// maps directly to the visual expansion.
    private var expandedHeight: CGFloat {
        heroHeight + effectiveOverscroll * 0.6
    }

    var body: some View {
        if !items.isEmpty {
            ZStack(alignment: .bottom) {
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 0) {
                        ForEach(items) { item in
                            FeaturedHeroCard(
                                item: item,
                                imageURL: heroImageURL(for: item),
                                posterURL: item.series.artworkURL(serverURL: serverURL, shape: .poster),
                                onPrimaryAction: { onPrimaryAction(item) },
                                onMoreInfo: { onMoreInfo(item) }
                            )
                            .containerRelativeFrame(.horizontal)
                            .id(item.id)
                        }
                    }
                    .scrollTargetLayout()
                }
                .scrollIndicators(.hidden)
                .scrollTargetBehavior(.paging)
                .scrollPosition(id: $selectedID)
                .frame(height: expandedHeight)

                // Top scrim: keeps the integrated brand header and system status bar
                // legible on any artwork. Extends into the status bar on iOS edge-to-edge.
                LinearGradient(
                    stops: [
                        .init(color: .black.opacity(0.72), location: 0),
                        .init(color: .black.opacity(0.35), location: 0.55),
                        .init(color: .clear, location: 1),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 160)
                .allowsHitTesting(false)
                .ignoresSafeArea(.container, edges: .top)
                .frame(maxHeight: .infinity, alignment: .top)

                header()
                    .padding(.horizontal, MareaTheme.Spacing.lg)
                    .padding(.top, headerTopPadding)
                    .frame(maxHeight: .infinity, alignment: .top)

                if items.count > 1 {
                    pageIndicator
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.bottom, 2)
                        .padding(.top, 8)
                }
            }
            .frame(height: expandedHeight)
            // The parent home scroll view already extends under the iOS
            // status bar. Letting this nested hero ignore the safe area too
            // expands its artwork beyond its own bounds during vertical
            // scrolling, exposing the image's edge/backside.
            .clipped()
            .onAppear {
                if selectedID == nil { selectedID = items.first?.id }
            }
            // Automatic rotation: the hero advances on its own so the top of
            // Home is alive without a gesture. Any manual swipe simply moves
            // the selection; the next tick continues from there.
            .task(id: items.map(\.id)) {
                guard items.count > 1, !reduceMotion else { return }
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(7))
                    guard !Task.isCancelled else { break }
                    guard let current = selectedID,
                          let index = items.firstIndex(where: { $0.id == current })
                    else {
                        selectedID = items.first?.id
                        continue
                    }
                    let next = items[(index + 1) % items.count].id
                    withAnimation(.easeInOut(duration: 0.45)) {
                        selectedID = next
                    }
                }
            }
        }
    }

    /// Top padding for the brand header so it clears the iOS status bar
    /// while the artwork stays edge-to-edge behind it.
    private var headerTopPadding: CGFloat {
        #if os(iOS)
        54
        #elseif os(tvOS)
        // The system tab bar floats over the hero: keep the header below it.
        96
        #else
        MareaTheme.Spacing.sm
        #endif
    }

    private func heroImageURL(for item: FeaturedSeries) -> URL? {
        if let url = JellyfinArtwork.url(
            for: item.series,
            serverURL: serverURL,
            shape: .landscape,
            targetWidth: 900
        ) {
            return url
        }
        if let episode = item.resumeEpisode,
           let url = JellyfinArtwork.url(
               for: episode,
               serverURL: serverURL,
               shape: .landscape,
               targetWidth: 900
           ) {
            return url
        }
        return item.series.artworkURL(serverURL: serverURL, shape: .poster)
    }

    private var pageIndicator: some View {
        HStack(spacing: 5) {
            ForEach(items) { item in
                Capsule()
                    .fill(item.id == selectedID ? Color.white : Color.white.opacity(0.35))
                    .frame(width: item.id == selectedID ? 18 : 6, height: 6)
                    .animation(MareaMotion.quick, value: selectedID)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(.black.opacity(0.35), in: Capsule())
        .overlay(Capsule().strokeBorder(.white.opacity(0.16), lineWidth: 0.5))
    }

    private var heroHeight: CGFloat {
        #if os(tvOS)
        // 10-foot UI: a taller, more cinematic banner.
        620
        #elseif os(macOS)
        360
        #elseif os(visionOS)
        440
        #else
        440
        #endif
    }
}

private struct FeaturedHeroCard: View {
    let item: FeaturedSeries
    let imageURL: URL?
    let posterURL: URL?
    let onPrimaryAction: () -> Void
    let onMoreInfo: () -> Void

    private var series: JellyfinMediaItem { item.series }

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            MareaImageView(
                url: imageURL,
                placeholder: String(displayTitle.prefix(1)),
                width: 0,
                height: 0,
                fallbackURL: posterURL
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
            .contentShape(Rectangle())
            .simultaneousGesture(
                TapGesture().onEnded {
                    onMoreInfo()
                }
            )

            // Heavier at the bottom: title and actions stay legible
            // on any artwork and melt into the page background.
            LinearGradient(
                stops: [
                    .init(color: .black.opacity(0.02), location: 0),
                    .init(color: .black.opacity(0.20), location: 0.45),
                    .init(color: .black.opacity(0.78), location: 0.82),
                    .init(color: MareaTheme.Colors.background, location: 1),
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            // Keep the artwork's tap target reachable. This full-card scrim
            // sits above the image in the ZStack, so it must not intercept
            // taps intended to open the series detail.
            .allowsHitTesting(false)

            VStack(alignment: .leading, spacing: 12) {
                Text(displayTitle)
                    .font(.system(size: titleSize, weight: .heavy))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .minimumScaleFactor(0.7)
                    .shadow(color: .black.opacity(0.5), radius: 8, y: 2)

                #if os(tvOS)
                // On a TV there is room for the facts that identify the show.
                if !metadataLine.isEmpty {
                    Text(metadataLine)
                        .font(.title3.weight(.medium))
                        .foregroundStyle(.white.opacity(0.82))
                        .lineLimit(1)
                }
                #endif

                actions
                    .padding(.top, 4)
            }
            .padding(.horizontal, horizontalPadding)
            .padding(.bottom, bottomPadding)
            .frame(maxWidth: maxContentWidth, alignment: .leading)
        }
        .accessibilityElement(children: .contain)
    }

    /// Side by side when the width allows it, stacked on narrow phones so the
    /// labels never truncate or push past the safe area.
    private var actions: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: MareaTheme.Spacing.sm) {
                primaryActionButton
                trailerButton
            }
            VStack(alignment: .leading, spacing: MareaTheme.Spacing.sm) {
                primaryActionButton
                trailerButton
            }
        }
    }

    private var trailerButton: some View {
        YouTubeTrailerButton(
            title: series.name,
            tmdbId: series.tmdbId,
            kind: .series
        )
    }

    private var primaryActionButton: some View {
        Button(action: onPrimaryAction) {
            HStack(spacing: 7) {
                Image(systemName: primaryIcon)
                    .font(.system(size: actionIconSize, weight: .bold))
                Text(primaryLabel)
                    .font(actionFont)
                    .lineLimit(1)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, actionHPadding)
            .padding(.vertical, actionVPadding)
            .background(MareaTheme.Colors.accent, in: Capsule())
            .shadow(color: MareaTheme.Colors.accent.opacity(0.35), radius: 8, y: 3)
            .contentShape(Capsule())
        }
        .mareaCardButtonStyle()
    }

    private var displayTitle: String {
        series.name
    }

    private var primaryLabel: String {
        item.resumeEpisode != nil ? "Continuar" : "Ver episodios"
    }

    private var primaryIcon: String {
        item.resumeEpisode != nil ? "play.fill" : "list.bullet"
    }

    private var titleSize: CGFloat {
        #if os(tvOS)
        54
        #elseif os(macOS) || os(visionOS)
        34
        #else
        22
        #endif
    }

    /// Facts that identify the show, TV-sized.
    private var metadataLine: String {
        var parts: [String] = []
        if let year = series.year { parts.append(String(year)) }
        if let rating = series.officialRating, !rating.isEmpty { parts.append(rating) }
        if let score = series.communityRating {
            parts.append(String(format: "%.1f", score))
        }
        if let genres = series.genres, !genres.isEmpty {
            parts.append(genres.prefix(2).joined(separator: ", "))
        }
        return parts.joined(separator: "  ·  ")
    }

    private var horizontalPadding: CGFloat {
        #if os(tvOS)
        56
        #else
        MareaTheme.Spacing.lg
        #endif
    }

    private var bottomPadding: CGFloat {
        #if os(tvOS)
        56
        #else
        MareaTheme.Spacing.lg
        #endif
    }

    private var maxContentWidth: CGFloat {
        #if os(tvOS)
        1100
        #else
        760
        #endif
    }

    private var actionFont: Font {
        #if os(tvOS)
        .headline.weight(.bold)
        #else
        .subheadline.weight(.bold)
        #endif
    }

    private var actionIconSize: CGFloat {
        #if os(tvOS)
        18
        #else
        13
        #endif
    }

    private var actionHPadding: CGFloat {
        #if os(tvOS)
        24
        #else
        16
        #endif
    }

    private var actionVPadding: CGFloat {
        #if os(tvOS)
        13
        #else
        9
        #endif
    }
}
