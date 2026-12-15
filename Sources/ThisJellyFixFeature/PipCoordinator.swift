#if os(iOS)
import AVFoundation
import AVKit
import Observation
import ThisJellyFixCore
import ThisJellyFixPlayback
import UIKit

/// Everything the root view needs to rebuild the fullscreen player for a
/// floating PiP window whose original view is already gone.
struct PipContext {
    let itemId: String
    let serverURL: URL
    let token: String
    let userId: String
    let playSessionId: String?
    let streamURL: URL
    let title: String
    let mediaStreams: [MediaStream]
    /// Series name (episodes) or nil (movies) — the second controls line and
    /// the fallback for external subtitle search on restore.
    let subtitle: String?
    /// Audio served (`MediaStream.index`) so the restored picker maps
    /// engine↔server without re-guessing by language.
    let audioServerIndex: Int?
    /// Jellyfin media type of the playing item ("Movie", "Episode", …).
    let mediaType: String
}

/// Native picture-in-picture orchestration.
///
/// Replaces `PipSession` + `PipPreload` (the VLC→AVPlayer handoff with its
/// HLS pre-resolve, muted preload player, freeze/unfreeze and background
/// watchdogs). There is now ONE AVPlayer: `AVPlaybackEngine.playerLayer` is
/// handed to `AVPictureInPictureController`, and the system starts/stops the
/// window itself (`canStartPictureInPictureAutomaticallyFromInline`).
///
/// The only real job left is lifetime: the fullscreen view model must keep
/// living (progress reporting!) while its view is gone and the window floats.
/// The view model is retained here until restore (re-presented by the root)
/// or close (stopped + reported once).
///
/// `@Observable` so the root's `PipLayerHostView(isActive:)` re-renders when a
/// session floats (the layer must be embedded the render it becomes active).
@MainActor
@Observable
final class PipCoordinator: NSObject {
    static let shared = PipCoordinator()

    /// Root's always-alive layer host — the floating layer lives here once
    /// the fullscreen player view is dismissed. (Not observable: it never
    /// changes while the host exists.)
    @ObservationIgnored
    weak var hostView: UIView?

    /// Engine whose layer feeds the window (configured once per engine).
    private var controller: AVPictureInPictureController?
    private var configuredEngine: AVPlaybackEngine?

    /// Retained while floating: owns the engine, the timer and reporting.
    private(set) var floatingVM: PlayerViewModel?
    private(set) var floatingContext: PipContext?

    /// The on-screen player (set while its view is attached).
    @ObservationIgnored
    weak var liveVM: PlayerViewModel?

    /// The system window is up (or about to be — delegate lags the call).
    private(set) var windowStarted = false

    private var autoStartEnabled = true
    private var restoring = false
    private var programmaticStop = false
    /// AVKit delivers the start delegate callback asynchronously. Remember an
    /// issued start so teardown can stop it once it becomes active.
    private var startPending = false
    private var stopAfterStart = false
    /// A controller's content source is its player layer. Keep the current
    /// controller until its PiP window has stopped before installing a new one.
    private var pendingEngine: AVPlaybackEngine?

    private var restoreHandlers: [UUID: (Double) -> Bool] = [:]
    private var closedHandlers: [UUID: () -> Void] = [:]

    var isFloating: Bool { floatingVM != nil }
    var isActive: Bool { windowStarted || startPending || isFloating }
    var isWindowActive: Bool { controller?.isPictureInPictureActive ?? false }

    /// Layer the root host should embed while floating.
    var currentLayer: CALayer? { floatingVM?.engine.renderingLayer }

    static let liveHandlerPriority: Int = 100

    // MARK: - Configuration

    /// Create the controller for the engine's layer. Idempotent.
    func configure(engine: AVPlaybackEngine) {
        guard configuredEngine !== engine else { return }
        if let controller, controller.isPictureInPictureActive || windowStarted || startPending {
            pendingEngine = engine
            TJFLog("pip: defer controller replacement until current window stops")
            requestStopForPendingReplacement(controller)
            return
        }
        installController(for: engine)
    }

    private func installController(for engine: AVPlaybackEngine) {
        guard AVPictureInPictureController.isPictureInPictureSupported() else {
            TJFLog("pip: not supported on this device")
            return
        }
        let controller = AVPictureInPictureController(
            contentSource: .init(playerLayer: engine.playerLayer)
        )
        controller.canStartPictureInPictureAutomaticallyFromInline = autoStartEnabled
        controller.delegate = self
        self.controller = controller
        configuredEngine = engine
        TJFLog("pip: configured (autoStart=\(autoStartEnabled))")
    }

    private func requestStopForPendingReplacement(_ controller: AVPictureInPictureController) {
        if controller.isPictureInPictureActive {
            programmaticStop = true
            controller.stopPictureInPicture()
        } else if startPending {
            stopAfterStart = true
        }
    }

    private func installPendingEngineIfReady() {
        guard let engine = pendingEngine else { return }
        pendingEngine = nil
        installController(for: engine)
    }

    /// Gate the system auto-start on the handoff policy: a player the user
    /// paused (or one with an error) must not float itself away on background.
    /// Read by iOS at the background transition, so updating it on every
    /// policy change is enough.
    func setAutoStartEnabled(_ enabled: Bool) {
        autoStartEnabled = enabled
        controller?.canStartPictureInPictureAutomaticallyFromInline = enabled
    }

    // MARK: - Start / stop

    /// Manual start (controls button) or safety-net start after background.
    /// - Returns: true when the start was issued (or the window is already active).
    @discardableResult
    func start() -> Bool {
        guard pendingEngine == nil else {
            TJFLog("pip: start refused — previous window is stopping")
            return false
        }
        guard let controller else {
            TJFLog("pip: start refused — no controller")
            return false
        }
        guard !controller.isPictureInPictureActive else { return true }
        guard controller.isPictureInPicturePossible else {
            TJFLog("pip: start refused — not possible (playing=\(liveVM?.isPlaying ?? floatingVM?.isPlaying ?? false))")
            return false
        }
        TJFLog("pip: startPictureInPicture")
        startPending = true
        stopAfterStart = false
        controller.startPictureInPicture()
        return true
    }

    /// Programmatic stop (user returned to the app / new playback starting).
    /// `didStop` skips its close logic for this one.
    func stop() {
        guard let controller else { return }
        if !controller.isPictureInPictureActive {
            if startPending { stopAfterStart = true }
            return
        }
        TJFLog("pip: programmatic stop")
        programmaticStop = true
        controller.stopPictureInPicture()
    }

    // MARK: - Floating (fullscreen view gone)

    /// Take ownership of `vm` for the floating window: pin its layer into the
    /// root host and open the window if it isn't already open.
    /// The VM keeps its timer running — progress reporting must not pause
    /// just because the cover was dismissed.
    /// - Returns: true when the session is floating (window active or start
    ///   issued); false → caller must stop playback itself (no ghost session:
    ///   a `true` with no window left playback running invisible until the
    ///   system failed it and stopped it — the "PiP desaparece solo" bug).
    func float(_ vm: PlayerViewModel) -> Bool {
        guard AVPictureInPictureController.isPictureInPictureSupported(),
              let ctx = vm.makePipContext()
        else {
            TJFLog("pip: float refused — supported=false ctx=\(vm.makePipContext() != nil)")
            return false
        }
        guard controller != nil else {
            TJFLog("pip: float refused — no controller (engine never configured)")
            return false
        }

        if controller?.isPictureInPictureActive == true {
            attachLayerToHost(vm.engine)
            floatingVM = vm
            floatingContext = ctx
            TJFLog("pip: float with window already active item=\(ctx.itemId)")
            windowStarted = true
            return true
        }
        // Window not active: only claim the session when the start can actually
        // be issued. `isPictureInPicturePossible` is false while the item has
        // no video / is still loading — claiming then created a floatingVM
        // with no window; the later `failedToStart` stopped playback out of
        // nowhere. Subtitle changes never touch the item, so they cannot flip
        // this gate (single-renderer overlay invariant).
        guard controller?.isPictureInPicturePossible == true else {
            TJFLog("pip: float refused — start not possible yet (item not ready), stopping instead")
            return false
        }
        attachLayerToHost(vm.engine)
        floatingVM = vm
        floatingContext = ctx

        TJFLog("pip: float → start window item=\(ctx.itemId) pos=\(String(format: "%.1f", vm.currentTime))s")
        guard start() else {
            // Start could not be issued: release the claim so the caller stops
            // cleanly instead of leaving a windowless "floating" session.
            floatingVM = nil
            floatingContext = nil
            detachLayerFromHost()
            return false
        }
        return true
    }

    /// Drop the floating session WITHOUT stopping playback — the fullscreen
    /// view took the item back (its view re-hosts the layer).
    func releaseFloating() {
        guard isFloating else { return }
        TJFLog("pip: floating session released to fullscreen")
        floatingVM = nil
        floatingContext = nil
        windowStarted = false
    }

    /// Close the floating session AND stop its playback with a stop report.
    /// Called when a new fullscreen playback starts over it (never two live
    /// sessions for the same/other item) — programmatic: no closed handlers.
    func closeFloating() {
        guard let vm = floatingVM else { return }
        TJFLog("pip: closing floating session item=\(floatingContext?.itemId ?? "nil")")
        floatingVM = nil
        floatingContext = nil
        windowStarted = false
        if let controller, controller.isPictureInPictureActive {
            programmaticStop = true
            controller.stopPictureInPicture()
        } else if startPending {
            stopAfterStart = true
        }
        vm.stopSync(reportStop: true)
        detachLayerFromHost()
    }

    // MARK: - Root layer host

    /// Pin `engine`'s layer into the root's always-alive host view so the
    /// system window keeps a layer inside the window hierarchy. Synchronous:
    /// the host registers itself at app start, so it exists by now.
    private func attachLayerToHost(_ engine: AVPlaybackEngine) {
        let layer = engine.renderingLayer
        guard let host = hostView, let layer else { return }
        if layer.superlayer !== host.layer {
            layer.removeFromSuperlayer()
            layer.frame = host.bounds
            host.layer.addSublayer(layer)
        }
    }

    /// Detach a floating layer nobody hosts anymore (session ended without a
    /// fullscreen view taking it back). No-op when the bridge already moved it.
    private func detachLayerFromHost() {
        guard let host = hostView else { return }
        // The root host only ever embeds the player's AVPlayerLayer.
        host.layer.sublayers?.forEach { sub in
            if sub is AVPlayerLayer { sub.removeFromSuperlayer() }
        }
    }

    // MARK: - Handler registry (root view)

    /// - Parameter handler: receives the position, returns true when it took
    ///   the restore (re-presented fullscreen UI).
    @discardableResult
    func addRestoreHandler(_ handler: @escaping (Double) -> Bool) -> UUID {
        let id = UUID()
        restoreHandlers[id] = handler
        return id
    }

    func removeRestoreHandler(_ id: UUID) {
        restoreHandlers[id] = nil
    }

    func addClosedHandler(_ handler: @escaping () -> Void) -> UUID {
        let id = UUID()
        closedHandlers[id] = handler
        return id
    }

    func removeClosedHandler(_ id: UUID) {
        closedHandlers[id] = nil
    }

    @discardableResult
    private func fireRestore(at position: Double) -> Bool {
        // Highest priority first so the live player (when registered) wins
        // over the root's re-present path.
        let ordered = restoreHandlers.sorted { lhs, rhs in
            // Stable order by insertion is not tracked; the live handler is
            // the only one that registers dynamically and claims via its own
            // guard — evaluate all until one takes it.
            lhs.key.uuidString < rhs.key.uuidString
        }
        for (_, handler) in ordered where handler(position) {
            return true
        }
        return false
    }

    private func fireClosed() {
        for handler in closedHandlers.values {
            handler()
        }
    }

    /// Last known position of the floating item (for restore presentation).
    var floatingPosition: Double { floatingVM?.currentTime ?? 0 }
}

// MARK: - AVPictureInPictureControllerDelegate

extension PipCoordinator: AVPictureInPictureControllerDelegate {
    func pictureInPictureControllerDidStartPictureInPicture(
        _ pictureInPictureController: AVPictureInPictureController
    ) {
        startPending = false
        windowStarted = true
        TJFLog("pip: window started")
        // Subtitles only: mirror the overlay selection natively so the
        // system window (AVPlayerLayer only) shows them. PiP start/stop
        // behavior itself is untouched.
        floatingVM?.applyPiPSubtitleMode(active: true)
        liveVM?.applyPiPSubtitleMode(active: true)
        if stopAfterStart {
            stopAfterStart = false
            programmaticStop = true
            TJFLog("pip: start completed after stop request — stopping immediately")
            pictureInPictureController.stopPictureInPicture()
        }
    }

    func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        failedToStartPictureInPictureWithError error: Error
    ) {
        defer { installPendingEngineIfReady() }
        startPending = false
        stopAfterStart = false
        TJFLog("pip: failed to start — \(error.localizedDescription)")
        if programmaticStop {
            programmaticStop = false
            return
        }
        if let vm = floatingVM {
            // The view already left: nothing is playing now. Stop WITH report
            // so the episode's progress is not lost (old watchdog path).
            releaseFloating()
            vm.stopSync(reportStop: true)
            detachLayerFromHost()
            fireClosed()
        }
    }

    func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void
    ) {
        // NOTE: the ObjC block is `void (^)(BOOL restored)` — declaring this
        // parameter as `() -> Void` fails the optional requirement ("nearly
        // matches" warning) and the system never calls it: the window just
        // closed and didStop treated it as a user-close (episode killed).
        restoring = true
        if isFloating {
            let position = floatingPosition
            TJFLog("pip: restore requested at \(String(format: "%.1f", position))s")
            if fireRestore(at: position) {
                completionHandler(true)
                return
            }
            // Nobody could take playback back (another player owns the
            // screen): close instead — a refused restore must not leave a
            // window with nothing behind it.
            TJFLog("pip: restore refused by all handlers → closing")
            let vm = floatingVM
            releaseFloating()
            vm?.stopSync(reportStop: true)
            detachLayerFromHost()
            fireClosed()
            completionHandler(false)
            return
        }
        // Fullscreen view already on screen (inline PiP): nothing to rebuild.
        completionHandler(true)
    }

    func pictureInPictureControllerDidStopPictureInPicture(
        _ pictureInPictureController: AVPictureInPictureController
    ) {
        defer { installPendingEngineIfReady() }
        startPending = false
        stopAfterStart = false
        windowStarted = false
        if restoring {
            restoring = false
            TJFLog("pip: stopped after restore")
            // Back to fullscreen: the overlay is the single renderer again.
            floatingVM?.applyPiPSubtitleMode(active: false)
            liveVM?.applyPiPSubtitleMode(active: false)
            return
        }
        if programmaticStop {
            programmaticStop = false
            TJFLog("pip: stopped programmatically")
            floatingVM?.applyPiPSubtitleMode(active: false)
            liveVM?.applyPiPSubtitleMode(active: false)
            return
        }
        if let vm = floatingVM {
            // User closed the FLOATING window → playback ended.
            TJFLog("pip: floating window closed by user")
            vm.applyPiPSubtitleMode(active: false)
            releaseFloating()
            vm.stopSync(reportStop: true)
            detachLayerFromHost()
            fireClosed()
        } else if let vm = liveVM {
            // User closed PiP while the fullscreen view is on screen →
            // ended playback, dismiss fullscreen (old live-handler behavior).
            TJFLog("pip: window closed by user (live view)")
            vm.applyPiPSubtitleMode(active: false)
            vm.stopSync(reportStop: true)
            vm.onPiPClosed?()
        }
    }
}
#endif
