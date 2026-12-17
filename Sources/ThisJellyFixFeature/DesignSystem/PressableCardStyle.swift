import SwiftUI

/// Press feedback for a poster card: the card shrinks a touch while the
/// finger is down and settles back on release.
struct PressableCardStyle: ButtonStyle {
    /// Scale applied while pressed.
    var pressedScale: CGFloat = 0.96

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? pressedScale : 1)
            .opacity(configuration.isPressed ? 0.88 : 1)
            .brightness(configuration.isPressed ? 0.03 : 0)
            // Reduced motion: the card still reacts, but it does not move.
            .animation(
                MareaMotion.resolve(MareaMotion.standard, reduceMotion: reduceMotion),
                value: configuration.isPressed
            )
    }
}

extension View {
    /// Card button style that stays visible on a TV: `PressableCardStyle` is
    /// touch feedback only, so on tvOS the focus ring is what tells the
    /// viewer which poster the remote is on. The system `.card` style owns
    /// that effect; every other platform keeps the press feedback.
    @ViewBuilder
    func mareaCardButtonStyle() -> some View {
        #if os(tvOS)
        self.buttonStyle(.card)
        #else
        self.buttonStyle(PressableCardStyle())
        #endif
    }
}
