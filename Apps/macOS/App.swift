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
        .commands {
            // ⌘, opens the account/settings destination of the main window
            // (the app has no separate Settings scene).
            CommandGroup(replacing: .appSettings) {
                Button("Ajustes…") {
                    NotificationCenter.default.post(name: .tjfOpenSettings, object: nil)
                }
                .keyboardShortcut(",", modifiers: .command)
            }
        }
    }
}
