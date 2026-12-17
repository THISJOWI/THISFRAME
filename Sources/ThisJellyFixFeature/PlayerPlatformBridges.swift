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

#if os(iOS)
// MARK: - Orientation Lock

extension UIApplication {
    private struct Keys {
        static var orientationLock: UInt8 = 0
    }

    public var tjf_orientationLock: UIInterfaceOrientationMask {
        get {
            (objc_getAssociatedObject(self, &Keys.orientationLock) as? UIInterfaceOrientationMask) ?? .portrait
        }
        set {
            objc_setAssociatedObject(self, &Keys.orientationLock, newValue, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        }
    }
}

// App Delegate must implement this to support orientation lock:
// func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
//     return orientationLock
// }
#endif

// MARK: - AVPlayer Layer Bridge (Cross-platform)

// The engine owns one AVPlayerLayer; these containers only parent it while a
// fullscreen mount exists. CALayers never intercept pointer events, so no
// hit-testing pass-through tricks are needed (that was a VLC drawable thing).

#if os(macOS)
struct PlayerLayerBridge: NSViewRepresentable {
    let viewModel: PlayerViewModel

    func makeNSView(context: Context) -> PlayerLayerContainer {
        PlayerLayerContainer()
    }

    func updateNSView(_ nsView: PlayerLayerContainer, context: Context) {
        nsView.host(viewModel.engine.renderingLayer)
    }
}

class PlayerLayerContainer: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        wantsLayer = true
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        // Return nil so ALL mouse events pass through to SwiftUI views on top.
        nil
    }

    override func layout() {
        super.layout()
        layer?.sublayers?.forEach { $0.frame = bounds }
    }

    func host(_ layer: CALayer?) {
        guard let layer else { return }
        if layer.superlayer !== self.layer {
            layer.removeFromSuperlayer()
            self.layer?.addSublayer(layer)
        }
        layer.frame = bounds
    }
}
#else
struct PlayerLayerBridge: UIViewRepresentable {
    let viewModel: PlayerViewModel

    func makeUIView(context: Context) -> PlayerLayerContainerView {
        PlayerLayerContainerView()
    }

    func updateUIView(_ uiView: PlayerLayerContainerView, context: Context) {
        uiView.host(viewModel.engine.renderingLayer)
    }
}

class PlayerLayerContainerView: UIView {
    override func layoutSubviews() {
        super.layoutSubviews()
        layer.sublayers?.forEach { $0.frame = bounds }
    }

    func host(_ layer: CALayer?) {
        guard let layer else { return }
        if layer.superlayer !== self.layer {
            layer.removeFromSuperlayer()
            self.layer.addSublayer(layer)
        }
        layer.frame = bounds
    }
}
#endif

// MARK: - Controls Overlay

/// System AirPlay route picker (AVKit). Native glyph, opens the receiver
/// list — picking an Apple TV hands video+audio over through AVPlayer's
/// built-in external playback.
#if os(iOS)
struct AirPlayRoutePicker: UIViewRepresentable {
    /// true when the system route sheet is up — the caller must keep the
    /// controls alive (unmounting this view mid-presentation kills the
    /// picker: every later tap does nothing).
    var onPresentingChanged: (Bool) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onPresentingChanged: onPresentingChanged)
    }

    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.tintColor = .white
        view.activeTintColor = .systemBlue
        view.prioritizesVideoDevices = true
        view.delegate = context.coordinator
        return view
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {
        context.coordinator.onPresentingChanged = onPresentingChanged
    }

    final class Coordinator: NSObject, AVRoutePickerViewDelegate {
        var onPresentingChanged: (Bool) -> Void

        init(onPresentingChanged: @escaping (Bool) -> Void) {
            self.onPresentingChanged = onPresentingChanged
        }

        func routePickerViewWillBeginPresentingRoutes(_ routePickerView: AVRoutePickerView) {
            TJFLog("airplay: picker presenting BEGIN")
            // An INACTIVE audio session makes the receiver list come back empty
            // (engine only activates on play()). Activate here so the sheet
            // lists Apple TVs even when the user taps AirPlay while paused.
            do {
                try AVAudioSession.sharedInstance().setActive(true)
            } catch {
                TJFLog("airplay: session activate FAILED \(error)")
            }
            onPresentingChanged(true)
        }

        func routePickerViewDidEndPresentingRoutes(_ routePickerView: AVRoutePickerView) {
            TJFLog("airplay: picker presenting END")
            onPresentingChanged(false)
        }
    }
}
#endif

#if os(macOS)
struct AirPlayRoutePicker: NSViewRepresentable {
    var onPresentingChanged: (Bool) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onPresentingChanged: onPresentingChanged)
    }

    func makeNSView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        // macOS has no tintColor — per-state button colors instead.
        view.setRoutePickerButtonColor(.white, for: .normal)
        view.setRoutePickerButtonColor(.white, for: .normalHighlighted)
        view.setRoutePickerButtonColor(.systemBlue, for: .active)
        view.setRoutePickerButtonColor(.systemBlue, for: .activeHighlighted)
        view.isRoutePickerButtonBordered = false
        view.delegate = context.coordinator
        return view
    }

    func updateNSView(_ nsView: AVRoutePickerView, context: Context) {
        context.coordinator.onPresentingChanged = onPresentingChanged
    }

    final class Coordinator: NSObject, AVRoutePickerViewDelegate {
        var onPresentingChanged: (Bool) -> Void

        init(onPresentingChanged: @escaping (Bool) -> Void) {
            self.onPresentingChanged = onPresentingChanged
        }

        func routePickerViewWillBeginPresentingRoutes(_ routePickerView: AVRoutePickerView) {
            TJFLog("airplay: picker presenting BEGIN")
            onPresentingChanged(true)
        }

        func routePickerViewDidEndPresentingRoutes(_ routePickerView: AVRoutePickerView) {
            TJFLog("airplay: picker presenting END")
            onPresentingChanged(false)
        }
    }
}
#endif
// MARK: - macOS Floating Close Button Window
#if os(macOS)
/// A SwiftUI-friendly wrapper that manages a floating NSPanel for the close button.
/// After toggleFullScreen, SwiftUI overlay buttons lose hit testing. This bypasses
/// the issue by placing the close button in its own window above the player.
struct CloseButtonWindowRepresentable: NSViewRepresentable {
    let isVisible: Bool
    let onClose: () -> Void

    func makeNSView(context: Context) -> NSView {
        let hostView = NSView()
        DispatchQueue.main.async {
            context.coordinator.createWindow(hostView: hostView, onClose: onClose)
            if isVisible {
                context.coordinator.show()
            }
        }
        return hostView
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        if isVisible {
            context.coordinator.show()
        } else {
            context.coordinator.hide()
        }
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.close()
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    class Coordinator {
        private var panel: NSPanel?
        private var onClose: (() -> Void)?
        private var playerWindowObserver: NSObjectProtocol?
        private var frameObservation: NSKeyValueObservation?
        private weak var playerWindow: NSWindow?
        private var closed = false

        func createWindow(hostView: NSView, onClose: @escaping () -> Void) {
            self.onClose = onClose

            let panel = NSPanel(
                contentRect: NSRect(x: 0, y: 0, width: 36, height: 36),
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: true
            )
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.level = .floating
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            panel.hidesOnDeactivate = false
            panel.isMovableByWindowBackground = true
            panel.isReleasedWhenClosed = false
            panel.animationBehavior = .utilityWindow

            let button = NSButton(frame: NSRect(x: 0, y: 0, width: 36, height: 36))
            button.bezelStyle = .circular
            button.isBordered = false
            button.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: "Close")
            button.contentTintColor = .white
            button.imagePosition = .imageOnly
            button.target = self
            button.action = #selector(closeClicked)
            button.wantsLayer = true
            button.layer?.backgroundColor = NSColor(white: 0, alpha: 0.5).cgColor
            button.layer?.cornerRadius = 18

            panel.contentView = button
            self.panel = panel
        }

        func show() {
            guard let panel else { return }

            // Don't re-show after user clicked close
            if closed { return }

            // Find or re-find the player window (handles fullscreen window changes)
            if let pw = playerWindow, !pw.isVisible {
                // Player window changed (e.g. fullscreen transition) — find the new one
                self.playerWindow = findPlayerWindow()
            } else if playerWindow == nil {
                self.playerWindow = findPlayerWindow()
            }

            guard let playerWindow else { return }

            // Observe frame changes to reposition panel when window moves/resizes/fullscreens
            frameObservation?.invalidate()
            frameObservation = playerWindow.observe(\.frame) { [weak self] window, _ in
                Task { @MainActor in
                    self?.repositionPanel()
                }
            }

            // Also listen for fullscreen transitions which may change the window
            if playerWindowObserver == nil {
                playerWindowObserver = NotificationCenter.default.addObserver(
                    forName: NSWindow.didEnterFullScreenNotification,
                    object: nil,
                    queue: .main
                ) { [weak self] notification in
                    if let window = notification.object as? NSWindow,
                       window.title == playerWindow.title || window === playerWindow {
                        self?.playerWindow = window
                        self?.frameObservation?.invalidate()
                        self?.frameObservation = window.observe(\.frame) { [weak self] _, _ in
                            Task { @MainActor in
                                self?.repositionPanel()
                            }
                        }
                        // Reposition after a brief delay to let fullscreen animation settle
                        Task { @MainActor in
                            try? await Task.sleep(for: .milliseconds(300))
                            self?.repositionPanel()
                        }
                    }
                }
            }

            repositionPanel()
            panel.orderFront(nil)
        }

        func hide() {
            panel?.orderOut(nil)
        }

        func close() {
            frameObservation?.invalidate()
            frameObservation = nil
            if let obs = playerWindowObserver {
                NotificationCenter.default.removeObserver(obs)
                playerWindowObserver = nil
            }
            panel?.orderOut(nil)
            panel = nil
            playerWindow = nil
        }

        @objc private func closeClicked() {
            onClose?()
            panel?.orderOut(nil)
        }

        private func repositionPanel() {
            guard let panel, let playerWindow else { return }
            let origin = NSPoint(
                x: playerWindow.frame.origin.x + 16,
                y: playerWindow.frame.origin.y + playerWindow.frame.height - 52
            )
            panel.setFrameOrigin(origin)
        }

        /// Find the window that contains the VLC video player.
        /// During fullscreen, the window may be a different NSWindow instance.
        private func findPlayerWindow() -> NSWindow? {
            // Prefer the key window if it's playing video
            if let key = NSApp.keyWindow, key.contentView?.superview != nil {
                return key
            }
            // Fallback: find any visible window that could be the player
            return NSApp.windows.first {
                $0.isVisible && $0.level == .normal
            }
        }
    }
}
#endif

// MARK: - PiP Layer Host (iOS)

#if os(iOS)
/// Embeds the `AVPlayerLayer` of the active `PipCoordinator` session into the
/// ROOT view's hierarchy (always alive) so the system PiP window keeps a layer
/// inside the window even after the fullscreen player was dismissed. The system
/// window takes over rendering once it starts; while the app is foregrounded the
/// layer mirrors the floating window's content (same AVPlayer — nothing is
/// paused or re-prepared).
struct PipLayerHostView: UIViewRepresentable {
    let isActive: Bool

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = false
        // Registered up front: the coordinator attaches the layer synchronously
        // when a session floats, so the host must already be known by then.
        PipCoordinator.shared.hostView = view
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        PipCoordinator.shared.hostView = uiView
        guard isActive, let layer = PipCoordinator.shared.currentLayer else {
            uiView.layer.sublayers?.forEach { $0.removeFromSuperlayer() }
            return
        }
        if layer.superlayer !== uiView.layer {
            uiView.layer.sublayers?.forEach { $0.removeFromSuperlayer() }
            layer.frame = uiView.bounds
            uiView.layer.addSublayer(layer)
        } else {
            layer.frame = uiView.bounds
        }
    }
}
#endif
