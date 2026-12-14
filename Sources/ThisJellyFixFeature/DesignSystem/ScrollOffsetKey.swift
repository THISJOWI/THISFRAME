import SwiftUI

/// Content's top edge relative to its scroll view.
///
/// At rest at the top it is `0`. Dragging past the top edge makes it
/// positive (elastic overscroll); scrolling down normally makes it negative.
/// Screens use it to anchor their hero while the rubber band pulls and to
/// drive an expansion effect.
struct ScrollOffsetKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}
