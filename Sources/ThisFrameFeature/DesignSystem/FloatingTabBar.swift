#if os(iOS)
import SwiftUI

/// Floating glass tab bar for iOS 17–25.
///
/// Content areas live in the pill; **Buscar** is a separate control beside it,
/// the usual iOS pattern of a distinct search entry instead of one more tab.
/// iOS 26+ keeps the native TabView (with `role: .search`) instead.
struct FloatingTabBar: View {
    @Binding var selection: MareaTab
    /// Timestamp of the last search tap, for double-tap detection.
    @State private var lastSearchTap: Date?
    private let doubleTapInterval: TimeInterval = 0.45

    /// The capsule that moves from one tab to the next.
    @Namespace private var tabNamespace

    /// The system may ask for no animation at all.
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var tabs: [MareaTab] { [.home, .explore, .saved] }

    var body: some View {
        HStack(spacing: MareaTheme.Spacing.sm) {
            HStack(spacing: MareaTheme.Spacing.lg) {
                ForEach(tabs, id: \.self) { tab in
                    tabButton(tab)
                }
            }
            .padding(.horizontal, MareaTheme.Spacing.lg)
            .padding(.vertical, MareaTheme.Spacing.sm)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(
                Capsule()
                    .strokeBorder(MareaTheme.Colors.borderGlow, lineWidth: 0.5)
            )
            .shadow(color: .black.opacity(0.25), radius: 8, y: 3)

            searchButton
        }
        .padding(.horizontal, MareaTheme.Spacing.xl)
        .animation(
            MareaMotion.resolve(MareaMotion.standard, reduceMotion: reduceMotion),
            value: selection
        )
    }

    private func tabButton(_ tab: MareaTab) -> some View {
        Button {
            selection = tab
        } label: {
            ZStack {
                // The selection blob slides between tabs instead of the icon
                // simply changing colour. With "reduce motion" it appears
                // in place.
                if selection == tab {
                    Capsule()
                        .fill(MareaTheme.Colors.glass)
                        .matchedGeometryEffect(id: "tab.selection", in: tabNamespace)
                }
                VStack(spacing: 2) {
                    Image(systemName: tab.icon)
                        .font(.system(size: 20, weight: .medium))
                    Text(tab.label)
                        .font(.caption2)
                }
                .foregroundStyle(
                    selection == tab ? MareaTheme.Colors.accentText : Color.secondary
                )
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.plain)
    }

    private var searchButton: some View {
        Button {
            let now = Date()
            let isSecondTap = selection == .search
                && lastSearchTap.map { now.timeIntervalSince($0) <= doubleTapInterval } == true
            if isSecondTap {
                // Double tap on the already-active search tab: focus the field
                // and raise the keyboard without any extra interaction.
                SearchFocusCenter.shared.request()
                lastSearchTap = nil
            } else {
                lastSearchTap = now
            }
            if selection != .search {
                selection = .search
            }
        } label: {
            VStack(spacing: 2) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 20, weight: .medium))
                Text("Buscar")
                    .font(.caption2)
            }
            .foregroundStyle(
                selection == .search ? MareaTheme.Colors.accentText : Color.secondary
            )
            .frame(width: 62, height: 52)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(
                Capsule()
                    .strokeBorder(MareaTheme.Colors.borderGlow, lineWidth: 0.5)
            )
            .shadow(color: .black.opacity(0.25), radius: 8, y: 3)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Buscar")
    }
}
#endif
