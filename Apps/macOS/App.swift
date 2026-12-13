import SwiftUI
import ThisJellyFixFeature

@main
struct ThisFrameMacOSApp: App {
    var body: some Scene {
        WindowGroup {
            ThisFrameRootView()
                .frame(minWidth: 820, minHeight: 560)
        }
        .defaultSize(width: 1280, height: 800)
        .windowResizability(.contentMinSize)
        .windowToolbarStyle(.unifiedCompact)
    }
}
