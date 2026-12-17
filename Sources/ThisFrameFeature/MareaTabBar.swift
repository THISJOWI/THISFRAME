import SwiftUI

/// Top-level content areas. Account is NOT one of them: it is opened from the
/// avatar (`HomeActionPill`) or the macOS sidebar's separate entry.
enum MareaTab: Int, CaseIterable, Hashable {
    case home
    case explore
    case search
    case saved
    case profile

    var icon: String {
        switch self {
        case .home: "house.fill"
        case .explore: "square.grid.2x2.fill"
        case .search: "magnifyingglass"
        case .saved: "bookmark.fill"
        case .profile: "person.crop.circle.fill"
        }
    }

    var label: String {
        switch self {
        case .home: "Inicio"
        case .explore: "Explorar"
        case .search: "Buscar"
        case .saved: "Guardados"
        case .profile: "Cuenta"
        }
    }

    var activeColor: Color {
        MareaTheme.Colors.crimsonFrame
    }
}

// Custom MareaTabBar replaced by native SwiftUI TabView (iOS 26+).
// Native TabView automatically provides: floating glass material, selection blob,
// minimize on scroll, search tab role, and all Liquid Glass animations.
// See ThisFrameRootView.swift for the TabView implementation.
