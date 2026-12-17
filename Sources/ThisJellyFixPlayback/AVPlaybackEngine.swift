import AVFoundation
import Foundation
import ThisJellyFixCore


/// One-shot continuation gate shared by AVPlayer's seek completion and a
/// deadline so a lost completion callback can never hang a seek.
private final class SeekContinuationGate: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Void, Never>?

    init(_ continuation: CheckedContinuation<Void, Never>) {
        self.continuation = continuation
    }

    func finish() {
        lock.lock()
        let cont = continuation
        continuation = nil
        lock.unlock()
        cont?.resume()
    }
}

/// AVPlayer-based playback engine — the ONLY engine post-VLCKit.
///
/// One AVPlayer + one AVPlayerLayer for the whole app session: `prepare`
/// swaps the item in place, so episode swaps, PiP and the view's hosting
/// layer all share the same instances (the old VLC→AVPlayer handoff, its
/// preload pipeline and watchdogs are gone).
///
/// Hybrid subtitles:
/// - embedded (mov_text/tx3g/webvtt) → `AVMediaSelection` legible group,
///   rendered natively by AVPlayerLayer (Apple: "Selecting a subtitle …
///   displays the associated text within … AVPlayerLayer").
/// - external SRT → owned by the view model (parse + SwiftUI overlay).
/// - ASS/PGS → burned in server-side (device profile `Encode`).
public final class AVPlaybackEngine: PlaybackEngine, @unchecked Sendable {
    /// Shared with the view's hosting layer and the PiP controller.
    public let player: AVPlayer
    public let playerLayer: AVPlayerLayer

    /// Fired on the main actor (VM is @MainActor and subscribes directly).
    public var onStateChanged: ((PlaybackEngineState) -> Void)?

    // MARK: Media selection (embedded tracks)

    private let stateLock = NSLock()
    private var _audioOptions: [AVMediaSelectionOption] = []
    private var _subtitleOptions: [AVMediaSelectionOption] = []
    private var _videoSize: CGSize = .zero
    private var _duration: Double = 0
    private var desiredRate: Float = 1.0
    /// True when an interruption paused playback and the system asked to
    /// resume it. Guarded by `stateLock` (notification threads vs. main).
    private var resumeAfterInterruption = false

    private var itemObservations: [NSKeyValueObservation] = []
    private var playerObservations: [NSKeyValueObservation] = []
    private var endObserver: NSObjectProtocol?
    private var failureObserver: NSObjectProtocol?
    #if os(iOS)
    private var routeObserver: NSObjectProtocol?
    private var interruptionObserver: NSObjectProtocol?
    private var mediaServicesObserver: NSObjectProtocol?
    #endif
    #if !os(visionOS)
    // AirPlay route lifecycle (pure machine, unit-tested in PlaybackTests).
    private let airplayLock = NSLock()
    private var _routeState = AirPlayRouteState()
    /// 10 s deadline from route selection to `isExternalPlaybackActive`.
    private var airplayTimeout: DispatchWorkItem?
    public var onRouteStateChanged: ((AirPlayRouteState) -> Void)?
    public var routeState: AirPlayRouteState {
        airplayLock.lock()
        defer { airplayLock.unlock() }
        return _routeState
    }
    #endif
    private var audioGroup: AVMediaSelectionGroup?
    private var legibleGroup: AVMediaSelectionGroup?
    /// The VM's legible choice (-1 = off/external-overlay). Re-asserted when
    /// the item becomes ready: AVPlayerItem can preselect its own default
    /// legible option AFTER our first explicit deselect — that race is what
    /// drew native subs alongside the external-SRT overlay.
    private var desiredSubtitleIndex: Int?
    /// Overlay language to mirror natively while PiP is active. Persisted
    /// (not folded into `desiredSubtitleIndex`) so a PiP entry that lands
    /// BEFORE the legible group loads can still resolve when the groups
    /// arrive — without this the language was lost and PiP stayed mute.
    private var pipSubtitleLanguage: String?
    /// Bumped on every `prepare` — async track loads from a previous item
    /// must not populate the new item's lists.
    private var generation = 0

    // MARK: Stall watchdog (PLAY-01)
    //
    // `status == .failed` only covers a failure to LOAD. A stream that dies
    // mid-playback (server restart, wifi drop, CDN cut) keeps `status ==
    // .readyToPlay` and just freezes: no error, no spinner, no retry. The
    // watchdog samples the playhead while rate > 0 and turns a frozen item
    // into first a buffering signal and then an actionable failure.
    private let watchdogQueue = DispatchQueue(label: "com.thisjellyfix.playback.watchdog")
    /// Touched only on `watchdogQueue` (and cancelled from `deinit`).
    private var watchdog: DispatchSourceTimer?
    /// Playhead at the previous tick; -1 = no baseline yet.
    private var watchdogLastPosition: Double = -1
    private var watchdogStalledTicks = 0
    private var watchdogBufferingNotified = false
    /// 2 s ticks → spinner after ~6 s, hard failure after ~30 s.
    private let watchdogTickInterval: TimeInterval = 2
    private let watchdogBufferingTicks = 3
    private let watchdogFailureTicks = 15

    public init() {
        player = AVPlayer()
        // Selection is 100% explicit (VM calls selectSubtitleTrack). Left at
        // the default YES, AVPlayer re-enables subtitles per the DEVICE's
        // preferred-language preferences as soon as the item becomes ready —
        // right after our deselect — which is what drew native subs alongside
        // the external-SRT overlay (the "duplicated subtitles" bug).
        player.appliesMediaSelectionCriteriaAutomatically = false
        let emptyCriteria = AVPlayerMediaSelectionCriteria(preferredLanguages: [], preferredMediaCharacteristics: nil)
        player.setMediaSelectionCriteria(emptyCriteria, forMediaCharacteristic: .legible)
        #if !os(visionOS)
        // AirPlay: video routing to Apple TV / AirPlay receivers. Default is
        // true, set explicitly so nobody "optimizes" it away.
        // (API unavailable on visionOS.)
        player.allowsExternalPlayback = true
        #endif
        playerLayer = AVPlayerLayer(player: player)
        // Fit by default; VM applies the persisted fit/fill right after prepare.
        playerLayer.videoGravity = .resizeAspect
        observePlayer()
    }

    deinit {
        itemObservations.forEach { $0.invalidate() }
        playerObservations.forEach { $0.invalidate() }
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
        }
        if let failureObserver {
            NotificationCenter.default.removeObserver(failureObserver)
        }
        #if os(iOS)
        if let routeObserver {
            NotificationCenter.default.removeObserver(routeObserver)
        }
        if let interruptionObserver {
            NotificationCenter.default.removeObserver(interruptionObserver)
        }
        if let mediaServicesObserver {
            NotificationCenter.default.removeObserver(mediaServicesObserver)
        }
        #endif
        watchdogQueue.sync {
            watchdog?.cancel()
            watchdog = nil
        }
        #if !os(visionOS)
        airplayLock.lock()
        airplayTimeout?.cancel()
        airplayTimeout = nil
        airplayLock.unlock()
        #endif
    }

    // MARK: - PlaybackEngine

    public func prepare(_ request: PlaybackRequest) async throws {
        generation += 1
        let gen = generation
        let prepareStartedAt = Date()

        clearItemObservations()
        stopWatchdog()
        // Native legible subtitles are disabled (-1) so AVPlayer never renders
        // duplicate background-less subtitles alongside the black-box overlay.
        // A pending PiP language belongs to the previous item: the VM
        // re-asserts PiP mode for the new item once its own selection lands.
        withStateLock {
            desiredSubtitleIndex = -1
            pipSubtitleLanguage = nil
        }
        notify(.loading)

        // AirPlay diagnostics: what container is being offered to the system —
        // AirPlay video only carries MP4/HLS-class streams; a raw MKV URL
        // makes route selection a silent no-op.
        TJFLog("prepare: ext=\(request.streamURL.pathExtension.isEmpty ? "-" : request.streamURL.pathExtension) path=\(request.streamURL.path.suffix(70))")

        #if !os(visionOS)
        // A pending AirPlay handoff dies with the item swap — surface it
        // instead of silently reverting to local playback (A7).
        if routeState.isConnecting {
            TJFLog("airplay: item replaced while connecting — handoff aborted")
        }
        airplayApply { $0.noteItemReplaced() }
        #endif

        let item = AVPlayerItem(url: request.streamURL)
        // Keep the previous frame until the new one decodes — no black flash
        // on episode swap.
        item.preferredForwardBufferDuration = 5

        observe(item: item, generation: gen, itemID: request.itemID)
        player.replaceCurrentItem(with: item)
        TJFLog("prepare: item attached in \(Int(Date().timeIntervalSince(prepareStartedAt) * 1000)) ms")

        // The track groups load over the NETWORK (metadata round-trips).
        // Must use item.asset directly so loaded AVMediaSelectionGroups match item.
        // Generation-guarded + locked, so it runs detached; the VM re-selects
        // when the groups land (stale generations drop themselves).
        Task { [weak self] in
            await self?.loadTracks(asset: item.asset, generation: gen)
        }
    }

    public func play() {
        #if os(iOS)
        // Activate the playback session before starting: an inactive session
        // is why route changes/picks were occasionally ignored (A5). Category
        // (.playback/.moviePlayback) is configured once at app start.
        do {
            try AVAudioSession.sharedInstance().setActive(true)
        } catch {
            TJFLog("audio session: activate FAILED \(error)")
        }
        #endif
        player.rate = desiredRate
        startWatchdog()
        notify(.playing)
    }

    public func pause() {
        player.pause()
        stopWatchdog()
        notify(.paused)
    }

    public func stop() {
        stopSync()
    }

    public func stopSync() {
        stopWatchdog()
        player.pause()
        clearItemObservations()
        generation += 1 // orphan any in-flight track load
        player.replaceCurrentItem(with: nil)
        #if !os(visionOS)
        // Teardown kills any pending/active handoff state.
        airplayApply { $0.reset() }
        #endif
        stateLock.lock()
        _audioOptions = []
        _subtitleOptions = []
        _videoSize = .zero
        _duration = 0
        desiredSubtitleIndex = nil
        pipSubtitleLanguage = nil
        stateLock.unlock()
        notify(.idle)
    }

    public func seek(to seconds: Double) async {
        // No item yet: the completion handler may never fire for a nil item
        // (checked continuation would hang).
        guard player.currentItem != nil else { return }
        let time = CMTime(seconds: max(0, seconds), preferredTimescale: 600)
        // PLAY-07: `.zero` tolerance forced a byte-exact seek, which on HLS
        // means fetching and decoding to an arbitrary keyframe. A quarter
        // second is imperceptible and lets AVPlayer land on the nearest
        // segment boundary (especially relevant on tvOS/Apple TV).
        let tolerance = CMTime(seconds: 0.25, preferredTimescale: 600)
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            // AVPlayer may never call the completion handler when the item is
            // replaced/stopped mid-seek. Without a timeout the VM stayed
            // `isSeeking` forever and the loading wheel outlived playback.
            let gate = SeekContinuationGate(cont)
            player.seek(to: time, toleranceBefore: tolerance, toleranceAfter: tolerance) { _ in
                gate.finish()
            }
            DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 3) {
                gate.finish()
            }
        }
    }

    public func seekRelative(_ deltaSeconds: Double) async {
        let current = player.currentTime().seconds
        guard current.isFinite else { return }
        await seek(to: current + deltaSeconds)
    }

    public func setPlaybackRate(_ rate: Float) {
        desiredRate = rate
        // Only touch the live rate while actually playing — a paused item
        // would start playing just because the user picked 1.5x.
        if player.timeControlStatus == .playing {
            player.rate = rate
        }
    }

    public func setVideoFill(_ fill: Bool) {
        playerLayer.videoGravity = fill ? .resizeAspectFill : .resizeAspect
    }

    // MARK: Track selection (embedded via AVMediaSelection)

    public var availableAudioTracks: [AudioTrack] {
        stateLock.lock()
        defer { stateLock.unlock() }
        return _audioOptions.enumerated().map { idx, option in
            AudioTrack(
                id: idx,
                name: option.displayName,
                language: Self.languageCode(of: option),
                languageName: nil,
                engineIndex: idx
            )
        }
    }

    public var availableSubtitleTracks: [SubtitleTrack] {
        stateLock.lock()
        defer { stateLock.unlock() }
        return _subtitleOptions.enumerated().map { idx, option in
            SubtitleTrack(
                id: idx,
                name: option.displayName,
                language: Self.languageCode(of: option),
                languageName: nil,
                isExternal: false,
                engineIndex: idx
            )
        }
    }

    public func selectAudioTrack(index: Int) async {
        guard let group = audioGroup else { return }
        let options = withStateLock { _audioOptions }
        guard index >= 0, index < options.count else { return }
        player.currentItem?.select(options[index], in: group)
    }

    public func selectSubtitleTrack(index: Int) async {
        withStateLock { desiredSubtitleIndex = index }
        applySubtitleSelectionNow()
    }

    /// Native legible index best matching `language` (case/region tolerant),
    /// nil when no embedded option matches. Used ONLY for PiP: the system
    /// window renders solely the `AVPlayerLayer`, so the SwiftUI overlay
    /// cannot appear there.
    public func nativeSubtitleIndex(matching language: String?) -> Int? {
        guard let language, !language.isEmpty else { return nil }
        let options = withStateLock { _subtitleOptions }
        // Reuse the tolerant matcher (es-ES ~ es, spa ~ es, names).
        for (idx, option) in options.enumerated() {
            if LanguagePreferences.matches(preferred: language, trackLanguage: Self.languageCode(of: option)) {
                return idx
            }
        }
        return nil
    }

    /// Enter/exit PiP subtitle mode WITHOUT touching PiP itself.
    ///
    /// - active=true: select the embedded legible option matching `language`
    ///   so the system window shows subtitles. No match (external-only SRT,
    ///   bitmap, or subs off) → stay cleared, never guess another language.
    /// - active=false: clear the native selection. The caller restores a
    ///   selected embedded track when fullscreen returns, or keeps it cleared
    ///   for an external SRT fallback.
    public func setPiPSubtitleMode(active: Bool, language: String?) {
        if active {
            withStateLock { pipSubtitleLanguage = language }
            if let language, !language.isEmpty,
               let idx = nativeSubtitleIndex(matching: language) {
                withStateLock { desiredSubtitleIndex = idx }
                TJFLog("subtitles: PiP mode ON native=\(idx) lang=\(language)")
            } else {
                withStateLock { desiredSubtitleIndex = -1 }
                TJFLog("subtitles: PiP mode ON no native match yet lang=\(language ?? "off") — retrying when groups land")
            }
        } else {
            withStateLock {
                pipSubtitleLanguage = nil
                desiredSubtitleIndex = -1
            }
            TJFLog("subtitles: PiP mode OFF — overlay resumes")
        }
        applySubtitleSelectionNow()
    }

    /// Continuous enforcement of the single-renderer invariant.
    ///
    /// AVPlayer can re-preselect a legible option AFTER our explicit select
    /// (its own "apply criteria"/default-selection pass lands late — the
    /// duplicated-subs race, plan §3 H1). Point re-asserts at .ready and at
    /// loadTracks leave that window open for the rest of playback. This is
    /// the cheap periodic check: compare the CURRENT native selection with
    /// the VM's intent and re-apply only on drift. No-op (one media-selection
    /// query, no state change) when nothing moved.
    public func reconcileSubtitleSelection() {
        guard let group = withStateLock({ legibleGroup }) else { return }
        let desired = withStateLock { desiredSubtitleIndex }
        let current = player.currentItem?.currentMediaSelection
            .selectedMediaOption(in: group)

        switch desired {
        case .none, .some(-1):
            // Off/external-overlay is the intent: any native selection is drift.
            if current != nil {
                TJFLog("subtitles: DRIFT detected (native=\(current?.displayName ?? "?") desired=off) — re-clearing")
                applySubtitleSelectionNow()
            }
        case .some(let index):
            let options = withStateLock { _subtitleOptions }
            guard index >= 0, index < options.count else { return }
            // AVMediaSelectionOption equality is object identity within the
            // group — the same option instances back both queries.
            if current != options[index] {
                TJFLog("subtitles: DRIFT detected (native=\(current?.displayName ?? "off") desired=\(options[index].displayName)) — re-asserting")
                applySubtitleSelectionNow()
            }
        }
    }

    /// Apply `desiredSubtitleIndex` to the CURRENT item. `nil` desired with a
    /// legible group present → force off: nothing may render until the VM
    /// explicitly picks a track (kills the item-default flash).
    private func applySubtitleSelectionNow() {
        let desired = withStateLock { desiredSubtitleIndex }
        guard let group = withStateLock({ legibleGroup }) else {
            TJFLog("subtitles: apply skipped — no legible group desired=\(String(describing: desired))")
            return
        }
        guard let desired else {
            player.currentItem?.select(nil, in: group)
            return
        }
        if desired >= 0 {
            let options = withStateLock { _subtitleOptions }
            guard desired < options.count else {
                TJFLog("subtitles: desired[\(desired)] out of range (count \(options.count))")
                return
            }
            player.currentItem?.select(options[desired], in: group)
        } else {
            player.currentItem?.select(nil, in: group)
        }
        // Evidence: whatever the item may have preselected must be gone now.
        let current = player.currentItem?.currentMediaSelection
            .selectedMediaOption(in: group)
        TJFLog("subtitles: applied desired=\(desired) nativeNow=\(current?.displayName ?? "off")")
    }

    // MARK: State accessors

    public var currentTime: Double {
        let t = player.currentTime().seconds
        return t.isFinite && t >= 0 ? t : 0
    }

    public var duration: Double {
        stateLock.lock()
        defer { stateLock.unlock() }
        return _duration
    }

    public var isPlaying: Bool {
        player.timeControlStatus == .playing
    }

    public var videoSize: CGSize {
        stateLock.lock()
        defer { stateLock.unlock() }
        return _videoSize
    }

    public var renderingLayer: CALayer? { playerLayer }

    // MARK: - Private

    private func observePlayer() {
        playerObservations.append(
            player.observe(\.timeControlStatus, options: [.new]) { [weak self] _, _ in
                guard let self else { return }
                // Buffering while rate > 0: surface it so the UI can show the
                // spinner instead of a frozen frame with no explanation.
                // PLAY-02: the same callback must also clear buffering once
                // playback resumes, or the spinner stays forever (nothing else
                // emitted a "playing" signal after a stall).
                if self.player.timeControlStatus == .waitingToPlayAtSpecifiedRate,
                   self.player.rate > 0 {
                    self.notify(.buffering)
                } else if self.player.timeControlStatus == .playing,
                          self.player.rate > 0 {
                    self.notify(.playing)
                }
            }
        )
        #if !os(visionOS)
        // AirPlay: did the SYSTEM actually engage external playback after the
        // user picked a receiver? If this never fires, the break is outside
        // the player (discovery/connection); if it fires but there is no
        // picture, the stream format is the suspect.
        playerObservations.append(
            player.observe(\.isExternalPlaybackActive, options: [.new]) { [weak self] player, _ in
                let active = player.isExternalPlaybackActive
                TJFLog("airplay: externalPlaybackActive=\(active) rate=\(player.rate)")
                self?.airplayApply { machine in
                    if active {
                        machine.externalPlaybackChanged(true)
                    } else {
                        // Active → false: receiver went away. While still
                        // connecting this is a no-op (keep waiting).
                        machine.noteRouteLost()
                    }
                }
            }
        )
        #endif
        #if os(iOS)
        // Route changes (audio side of AirPlay) as a second signal. A new
        // device appearing is the only public signal that a SELECTION happened
        // (the picker delegate never reports the chosen route) — it arms the
        // connection phase and its 10 s timeout.
        routeObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: nil,
            queue: nil
        ) { [weak self] note in
            let raw = (note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt).map(String.init) ?? "?"
            TJFLog("airplay: audio route change reason=\(raw)")
            guard let self else { return }
            // 4 = selection event (route picker choice). It ALSO fires when
            // the user switches back to a local output — entering a connect
            // window then left `connecting` stuck until the 10 s timeout.
            // Disambiguate by the CURRENT outputs: AirPlay present → connect;
            // absent while negotiating → the user backed out → idle.
            if raw == "4" {
                let outputs = AVAudioSession.sharedInstance().currentRoute.outputs
                let hasAirPlay = outputs.contains { $0.portType == AVAudioSession.Port.airPlay }
                if hasAirPlay {
                    let name = outputs.first?.portName ?? "AirPlay"
                    TJFLog("airplay: new device → connecting to \(name)")
                    self.noteRouteSelected(name: name)
                } else if self.routeState.isConnecting {
                    TJFLog("airplay: route back to local while connecting → idle (deselected)")
                    self.noteAirPlayRouteDeselected()
                }
            }
        }
        // Interruptions (Siri, calls) and media-services resets used to be
        // logged only: audio came back but the player stayed paused forever
        // (or resumed silently with a dead audio session). PLAY-03: honour
        // the interruption lifecycle instead.
        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: nil,
            queue: nil
        ) { [weak self] note in
            let rawType = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt).map(String.init) ?? "?"
            let rawReason = (note.userInfo?[AVAudioSessionInterruptionReasonKey] as? UInt).map(String.init) ?? "?"
            TJFLog("audio: interruption type=\(rawType) reason=\(rawReason)")
            guard let self,
                  let rawType = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: rawType)
            else { return }
            switch type {
            case .began:
                // Only remember an interruption that actually stopped playback.
                self.setResumeAfterInterruption(self.player.rate > 0)
                self.pause()
            case .ended:
                let rawOptions = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
                let options = AVAudioSession.InterruptionOptions(rawValue: rawOptions)
                guard options.contains(.shouldResume), self.shouldResumeAfterInterruption else {
                    self.setResumeAfterInterruption(false)
                    return
                }
                self.setResumeAfterInterruption(false)
                self.reactivateAudioSession()
                self.play()
            @unknown default:
                break
            }
        }
        mediaServicesObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.mediaServicesWereResetNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            TJFLog("audio: media services were RESET — reactivating session")
            self?.reactivateAudioSession()
            guard let self, self.player.currentItem != nil else { return }
            if self.shouldResumeAfterInterruption {
                self.setResumeAfterInterruption(false)
                self.play()
            }
        }
        #endif
    }

    private var shouldResumeAfterInterruption: Bool {
        withStateLock { resumeAfterInterruption }
    }

    private func setResumeAfterInterruption(_ value: Bool) {
        withStateLock { resumeAfterInterruption = value }
    }

    #if os(iOS)
    /// Re-activates the playback session after an interruption reset.
    private func reactivateAudioSession() {
        do { try AVAudioSession.sharedInstance().setActive(true) }
        catch { TJFLog("audio session: reactivate FAILED \(error)") }
    }
    #endif

    #if !os(visionOS)
    /// A receiver was picked → connection window opens (10 s deadline).
    /// Called from the iOS route-change observer; on macOS the public APIs do
    /// not expose "which route was chosen", so the machine only tracks
    /// active/idle transitions there (logged either way).
    public func noteRouteSelected(name: String) {
        // m2: a route-change can arrive while external playback is ALREADY
        // live (reason 4 re-fires on a second device). Entering the connect
        // window then would block transport for 10 s and fail a healthy
        // session — KVO will not re-fire to save us.
        if player.isExternalPlaybackActive {
            TJFLog("airplay: route change but external playback already active — no connect window")
            airplayApply { $0.externalPlaybackChanged(true) }
            return
        }
        airplayApply { $0.routeSelected(name: name) }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            // Cancelled work items never run, but a timeout armed against a
            // transition that settled in between must stay silent too.
            guard self.routeState.isConnecting else { return }
            TJFLog("airplay: connect TIMEOUT after 10 s (\(self.routeState.selectedRouteName ?? "?"))")
            self.airplayApply { $0.timedOut() }
        }
        // M1: every read/write of airplayTimeout happens under airplayLock —
        // noteRouteSelected (route-change thread), airplayApply (KVO thread)
        // and deinit used to touch it unsynchronized.
        airplayLock.lock()
        airplayTimeout?.cancel()
        airplayTimeout = work
        airplayLock.unlock()
        DispatchQueue.main.asyncAfter(deadline: .now() + 10, execute: work)
    }

    /// Dismiss a failure state back to square one (user acked the
    /// failure capsule). The sticky `failed` phase never cleared on its own —
    /// the red message survived until the next route event.
    public func resetAirPlayRoute() {
        airplayApply { $0.reset() }
    }

    /// Receiver deselected while negotiating → idle, not failed.
    public func noteAirPlayRouteDeselected() {
        airplayApply { $0.routeDeselected() }
    }

    /// Mutate the machine under lock, log the transition, notify on main.
    private func airplayApply(_ body: (inout AirPlayRouteState) -> Void) {        airplayLock.lock()
        let before = _routeState
        body(&_routeState)
        let after = _routeState
        // Settle timeout bookkeeping for terminal transitions — inside the
        // lock (cancel never executes the block, so no deadlock).
        if case .connecting = after.phase {} else { airplayTimeout?.cancel(); airplayTimeout = nil }
        airplayLock.unlock()
        guard before != after else { return }
        if case .connecting(let name) = after.phase {
            TJFLog("airplay: phase=connecting route=\(name)")
        } else if case .failed(let reason) = after.phase {
            TJFLog("airplay: phase=failed reason=\(reason)")
        } else {
            TJFLog("airplay: phase=\(String(describing: after.phase))")
        }
        if Thread.isMainThread {
            onRouteStateChanged?(after)
        } else {
            DispatchQueue.main.async { [weak self] in
                self?.onRouteStateChanged?(after)
            }
        }
    }
    #endif

    private func observe(item: AVPlayerItem, generation gen: Int, itemID: String) {
        itemObservations.append(
            item.observe(\.status, options: [.new]) { [weak self] observedItem, _ in
                guard let self else { return }
                // A previous item's callback must not speak for the new one.
                guard self.generation == gen, observedItem === self.player.currentItem else { return }
                switch observedItem.status {
                case .readyToPlay:
                    let d = observedItem.duration.seconds
                    if d.isFinite, d > 0 {
                        self.stateLock.lock()
                        self._duration = d
                        self.stateLock.unlock()
                    }
                    let size = observedItem.presentationSize
                    if size.width > 0, size.height > 0 {
                        self.stateLock.lock()
                        self._videoSize = size
                        self.stateLock.unlock()
                    }
                    // Re-assert the VM's legible choice AFTER the item's own
                    // default selection has landed (duplicated-subs guard).
                    self.applySubtitleSelectionNow()
                    self.notify(.ready)
                case .failed:
                    let message = observedItem.error?.localizedDescription
                        ?? "El formato no puede reproducirse en este dispositivo."
                    TJFLog("AVPlayer item failed: \(message ?? "?")")
                    self.stopWatchdog()
                    self.notify(.failed(message ?? "La reproducción ha fallado."))
                default:
                    break
                }
            }
        )

        // Natural end — real signal, replaces VLC's `duration - 1.5` guess.
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] _ in
            // A stale item's end (queued before an episode swap) must never
            // complete the new item.
            guard let self, self.generation == gen else { return }
            self.stopWatchdog()
            self.notify(.ended(itemID: itemID))
        }

        // Mid-playback failure (PLAY-01). `.status == .failed` only covers a
        // failure to LOAD; when an already-ready stream dies (server restart,
        // network drop) AVPlayer posts this instead and `.status` stays
        // `.readyToPlay`. Without this observer the screen froze silently.
        failureObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemFailedToPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] note in
            guard let self, self.generation == gen else { return }
            let error = note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
            let message = error?.localizedDescription
                ?? "Se ha perdido la conexión con el servidor."
            TJFLog("AVPlayer failedToPlayToEnd: \(message)")
            self.stopWatchdog()
            self.notify(.failed(message))
        }

        // presentationSize lands on the first decoded frame (KVO-able).
        itemObservations.append(
            item.observe(\.presentationSize, options: [.new]) { [weak self] observedItem, _ in
                guard let self, self.generation == gen else { return }
                let size = observedItem.presentationSize
                guard size.width > 0, size.height > 0 else { return }
                self.stateLock.lock()
                self._videoSize = size
                self.stateLock.unlock()
            }
        )
    }

    /// Load media selection groups (embedded audio/subtitle tracks) for the
    /// fresh item. Runs inside `prepare` — by the time the VM asks, the lists
    /// are there (no VLC-style 10-60s lazy track discovery).
    private func loadTracks(asset: AVAsset, generation gen: Int) async {
        do {
            let audible = try await asset.loadMediaSelectionGroup(for: .audible)
            let legible = try await asset.loadMediaSelectionGroup(for: .legible)
            guard generation == gen else {
                TJFLog("tracks: stale load dropped (gen \(gen) != \(generation))")
                return
            }
            let counts = withStateLock { () -> (Int, Int) in
                audioGroup = audible
                legibleGroup = legible
                _audioOptions = audible?.options ?? []
                _subtitleOptions = legible?.options ?? []
                return (_audioOptions.count, _subtitleOptions.count)
            }
            TJFLog("tracks loaded audio=\(counts.0) subs=\(counts.1)")
            // Groups just landed: apply (or force-clear) the legible choice
            // against THIS item, mirroring the re-assert done at .ready.
            // A pending PiP language that found no match at PiP-start time
            // (groups still loading) resolves here — the deferred retry.
            if let pipLanguage = withStateLock({ pipSubtitleLanguage }),
               !pipLanguage.isEmpty,
               let idx = nativeSubtitleIndex(matching: pipLanguage) {
                withStateLock { desiredSubtitleIndex = idx }
                TJFLog("subtitles: PiP deferred match native=\(idx) lang=\(pipLanguage)")
            }
            applySubtitleSelectionNow()
        } catch {
            TJFLog("tracks load failed: \(error)")
        }
    }

    /// Scoped locking helper — `NSLock.lock()` directly from an `async`
    /// context is rejected (Swift 6 error, warning today).
    private func withStateLock<T>(_ body: () -> T) -> T {
        stateLock.lock()
        defer { stateLock.unlock() }
        return body()
    }

    private func clearItemObservations() {
        itemObservations.forEach { $0.invalidate() }
        itemObservations.removeAll()
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
            self.endObserver = nil
        }
        if let failureObserver {
            NotificationCenter.default.removeObserver(failureObserver)
            self.failureObserver = nil
        }
    }

    // MARK: - Stall watchdog

    private func startWatchdog() {
        watchdogQueue.async { [weak self] in
            guard let self else { return }
            self.watchdog?.cancel()
            self.watchdogLastPosition = -1
            self.watchdogStalledTicks = 0
            self.watchdogBufferingNotified = false
            let timer = DispatchSource.makeTimerSource(queue: self.watchdogQueue)
            timer.schedule(deadline: .now() + self.watchdogTickInterval,
                           repeating: self.watchdogTickInterval)
            timer.setEventHandler { [weak self] in self?.watchdogTick() }
            self.watchdog = timer
            timer.resume()
        }
    }

    private func stopWatchdog() {
        watchdogQueue.async { [weak self] in
            guard let self else { return }
            self.watchdog?.cancel()
            self.watchdog = nil
            self.watchdogLastPosition = -1
            self.watchdogStalledTicks = 0
            self.watchdogBufferingNotified = false
        }
    }

    /// Runs on `watchdogQueue`. Turns "playhead not moving with rate > 0"
    /// into buffering (≈6 s) and then a real failure (≈30 s).
    private func watchdogTick() {
        guard player.currentItem != nil else { return }
        // Paused / rate 0 is a legitimate standstill.
        guard player.rate > 0 else {
            watchdogStalledTicks = 0
            watchdogLastPosition = -1
            return
        }
        let position = player.currentTime().seconds
        guard position.isFinite else { return }
        if watchdogLastPosition < 0 || position - watchdogLastPosition >= 0.25 {
            watchdogLastPosition = position
            watchdogStalledTicks = 0
            watchdogBufferingNotified = false
            return
        }
        watchdogStalledTicks += 1
        if watchdogStalledTicks >= watchdogBufferingTicks, !watchdogBufferingNotified {
            watchdogBufferingNotified = true
            TJFLog("watchdog: playhead frozen at \(String(format: "%.1f", position))s — buffering")
            notify(.buffering)
        }
        if watchdogStalledTicks >= watchdogFailureTicks {
            TJFLog("watchdog: no progress for \(Int(watchdogTickInterval) * watchdogFailureTicks)s — failing")
            stopWatchdog()
            notify(.failed("La reproducción se ha detenido. Comprueba la conexión e inténtalo de nuevo."))
        }
    }

    private func notify(_ state: PlaybackEngineState) {
        // KVO can fire on any thread; the VM is @MainActor.
        if Thread.isMainThread {
            onStateChanged?(state)
        } else {
            DispatchQueue.main.async { [weak self] in
                self?.onStateChanged?(state)
            }
        }
    }

    private static func languageCode(of option: AVMediaSelectionOption) -> String? {
        option.extendedLanguageTag ?? option.locale?.identifier
    }
}
