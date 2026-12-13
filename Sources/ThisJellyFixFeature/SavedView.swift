import SwiftUI
import ThisJellyFixCore

/// Guardados: quick access to Favorites and Lists/Collections. One mental
/// category per segment instead of the same title scattered across screens.
struct SavedView: View {
    let serverURL: URL
    let token: String
    let userId: String

    @State private var segment: Segment = .favorites

    private enum Segment: String, CaseIterable, Hashable {
        case favorites = "Favoritos"
        case lists = "Listas"
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("Guardados", selection: $segment) {
                    ForEach(Segment.allCases, id: \.self) { segment in
                        Text(segment.rawValue).tag(segment)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 20)
                .padding(.vertical, MareaTheme.Spacing.md)

                switch segment {
                case .favorites:
                    ScrollView {
                        FavoritesView(
                            serverURL: serverURL,
                            token: token,
                            userId: userId,
                            embedded: true
                        )
                        .padding(.horizontal, 20)
                    }
                case .lists:
                    // Only one segment is mounted at a time, so the two
                    // embedded views never register conflicting destinations.
                    ListsView(
                        serverURL: serverURL,
                        token: token,
                        userId: userId,
                        showsNavigationStack: false
                    )
                }
            }
            .background(MareaTheme.Colors.surfaceOverlay)
            .navigationTitle("Guardados")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
        }
    }
}
