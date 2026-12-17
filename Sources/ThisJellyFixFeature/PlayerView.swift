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

/// Why the fullscreen player is being torn down.
///
/// Parents (DetailView, DirectPlayer) unmount `PlayerView` themselves when a
/// stream fails, and they cannot reach its view model. They set this flag
/// synchronously right before removing the player; `onDisappear` consumes it
/// at disappearance time. A plain `Bool` parameter would NOT work: SwiftUI
/// coalesces the error write and the unmount into a single render, so the view
/// would still carry the pre-error value and hand a broken episode off to PiP
/// (floating window over the error screen + ghost audio).
enum PlayerTeardown {
    nonisolated(unsafe) private static var errorFlag = false

    /// The parent is removing the player BECAUSE of a failure.
    static func noteError() { errorFlag = true }
    /// A new playback session starts — drop anything a previous one left.
    static func reset() { errorFlag = false }
    /// Returns the flag and clears it (every read consumes).
    static func consumeErrorFlag() -> Bool {
        defer { errorFlag = false }
        return errorFlag
    }
}

struct PlayerView: View {
    let streamURL: URL
    let title: String
    var allowStop: Bool = true
    var startPosition: Double? = nil
    var onDismiss: (() -> Void)?
    // Playback reporting (optional — if nil, reporting is skipped)
    var itemId: String? = nil
    var serverURL: URL? = nil
    var token: String? = nil
    var userId: String? = nil
    /// Jellyfin media type of the playing item ("Movie", "Episode", …) —
    /// carried into the Handoff payload so the receiver knows what it is.
    var mediaType: String = ""
    var playSessionId: String? = nil
    // Server media streams — needed to load external subtitle files
    var mediaStreams: [MediaStream] = []
    /// Audio SERVIDO (`MediaStream.index` pedido o default): el picker lo
    /// usa para mapear engine↔servidor. Llega en render separado de
    /// `mediaStreams`/`streamURL` (ver onChange): nunca adivinar por idioma.
    var audioServerIndex: Int? = nil
    // Next episode wiring — when provided, the credits overlay offers it
    var nextEpisode: JellyfinEpisode? = nil
    var onPlayNextEpisode: ((JellyfinEpisode) -> Void)? = nil
    // Playback completion (real end of media, not a user exit) — parents use
    // it to refresh server-owned episode/series state while the player is up.
    var onPlaybackCompleted: (() -> Void)? = nil
    // Previous episode wiring — when provided, transport ⏮ offers it
    var previousEpisode: JellyfinEpisode? = nil
    var onPlayPreviousEpisode: ((JellyfinEpisode) -> Void)? = nil
    /// Play any episode from the season list panel.
    var onPlayEpisode: ((JellyfinEpisode) -> Void)? = nil
    /// All episodes of the current season — used for the episode list panel.
    var seasonEpisodes: [JellyfinEpisode] = []
    /// Series name shown under the episode/movie title in the controls.
    var subtitle: String? = nil
    /// Opens a downloaded related title from the post-playback shelf.
    var onOpenRelated: ((JellyfinMediaItem) -> Void)? = nil
    /// true when this playback session started from a received handoff
    /// continuation: the receiver must never yield back to the sender's
    /// still-active session (both devices would stop otherwise).
    var receivedViaHandoff: Bool = false
    #if os(iOS)
    /// The floating PiP session's live view model: restore hands it back so
    /// playback continues uninterrupted (same AVPlayer — no re-prepare, no
    /// re-buffer). nil = fresh playback session.
    var restoredViewModel: PlayerViewModel? = nil
    #endif

    @Environment(\.dismiss) private var dismiss
    @State private var viewModel: PlayerViewModel
    @State private var seekIndicator: SeekIndicator?
    @State private var seekFeedbackTask: Task<Void, Never>?
    @State private var controlsTimer: Timer?
    @State private var wasPlaying = false
    /// The system route sheet is on screen: the host view must not unmount
    /// (dead picker) and control toggles must not race its presentation.
    @State private var isRouteSheetPresenting = false
    /// In-flight playback work. Untracked tasks kept running after the player
    /// was dismissed and called `engine.play()` on a stopped engine — audio with
    /// no UI. Cancelled in `onDisappear`.
    @State private var playbackTask: Task<Void, Never>?
    @State private var episodeSwapTask: Task<Void, Never>?
    /// Episode list panel: shows all episodes of the current season so the
    /// user can switch without leaving the player.
    @State private var showingEpisodeList = false
    /// A retry from the error overlay is in flight (the button shows a spinner
    /// and cannot be tapped twice).
    @State private var isRetrying = false

    /// Subtitle size preference (UserDefaults key from SubtitleSizeSettings).
    /// @AppStorage watches UserDefaults live — the overlay updates the moment
    /// the user changes it in Settings without restarting playback.
    @AppStorage(SubtitleSizeSettings.Key.relativeSize) private var subtitleSizeRaw: Double = 1.0
    /// Seek step preferences — persisted and live-reloaded while playing.
    @AppStorage(SeekSettings.Key.forward) private var seekForwardRaw: Int = 30
    @AppStorage(SeekSettings.Key.backward) private var seekBackwardRaw: Int = 15

    private var seekForwardSeconds: Int {
        SeekSettings(forwardSeconds: seekForwardRaw, backwardSeconds: seekBackwardRaw).forwardSeconds
    }
    private var seekBackwardSeconds: Int {
        SeekSettings(forwardSeconds: seekForwardRaw, backwardSeconds: seekBackwardRaw).backwardSeconds
    }

    @Environment(DiscoveryModel.self) private var discovery: DiscoveryModel?
    @State private var showingPlaybackSettings = false
    @State private var relatedItems: [JellyfinMediaItem] = []
    @State private var showingPostPlayback = false

    private var subtitleFontSize: CGFloat {
        let base: CGFloat = 17
        let multiplier = CGFloat(
            SubtitleSizeSettings.RelativeSize(rawValue: subtitleSizeRaw)?.rawValue ?? 1.0
        )
        return base * multiplier
    }

    // MARK: - Fit / fill pinch
    @State private var isPinching = false
    @State private var lastPinchEnd: Date = .distantPast
    #if os(iOS)
    /// Fullscreen players currently on screen. The root's restore handler
    /// consults it so a restore can never present a SECOND player over a
    /// cover that already owns the UI (presentation fails silently and the
    /// floating window dies with nothing playing).
    nonisolated(unsafe) static var presentedCount = 0
    #endif

    init(
        streamURL: URL,
        title: String,
        allowStop: Bool = true,
        startPosition: Double? = nil,
        onDismiss: (() -> Void)? = nil,
        itemId: String? = nil,
        serverURL: URL? = nil,
        token: String? = nil,
        userId: String? = nil,
        mediaType: String = "",
        playSessionId: String? = nil,
        mediaStreams: [MediaStream] = [],
        audioServerIndex: Int? = nil,
        nextEpisode: JellyfinEpisode? = nil,
        onPlayNextEpisode: ((JellyfinEpisode) -> Void)? = nil,
        onPlaybackCompleted: (() -> Void)? = nil,
        previousEpisode: JellyfinEpisode? = nil,
        onPlayPreviousEpisode: ((JellyfinEpisode) -> Void)? = nil,
        onPlayEpisode: ((JellyfinEpisode) -> Void)? = nil,
        seasonEpisodes: [JellyfinEpisode] = [],
        subtitle: String? = nil,
        onOpenRelated: ((JellyfinMediaItem) -> Void)? = nil,
        receivedViaHandoff: Bool = false,
        restoredViewModel: PlayerViewModel? = nil
    ) {
        self.streamURL = streamURL
        self.title = title
        self.allowStop = allowStop
        self.startPosition = startPosition
        self.onDismiss = onDismiss
        self.itemId = itemId
        self.serverURL = serverURL
        self.token = token
        self.userId = userId
        self.mediaType = mediaType
        self.playSessionId = playSessionId
        self.mediaStreams = mediaStreams
        self.audioServerIndex = audioServerIndex
        self.nextEpisode = nextEpisode
        self.onPlayNextEpisode = onPlayNextEpisode
        self.onPlaybackCompleted = onPlaybackCompleted
        self.previousEpisode = previousEpisode
        self.onPlayPreviousEpisode = onPlayPreviousEpisode
        self.onPlayEpisode = onPlayEpisode
        self.seasonEpisodes = seasonEpisodes
        self.subtitle = subtitle
        self.onOpenRelated = onOpenRelated
        self.receivedViaHandoff = receivedViaHandoff
        #if os(iOS)
        self.restoredViewModel = restoredViewModel
        _viewModel = State(initialValue: restoredViewModel ?? PlayerViewModel())
        #else
        _viewModel = State(initialValue: PlayerViewModel())
        #endif
    }

    /// Restore-from-PiP mount: the item is already playing in the adopted VM.
    private var isRestoring: Bool {
        #if os(iOS)
        restoredViewModel != nil
        #else
        false
        #endif
    }

    private func dismissPlayer() {
        onDismiss?() ?? dismiss()
    }

    /// Wire the CURRENT item into the view model: reporting, server streams and
    /// PiP prefetch. Called once, when the player mounts.
    private func configureEpisode() {
        // A restored (floating) VM keeps its own flag — only a fresh mount
        // adopts the view's handoff provenance.
        if !isRestoring {
            viewModel.receivedViaHandoff = receivedViaHandoff
        }
        if let itemId, let serverURL, let token, let userId {
            viewModel.configureReporting(userId: userId, serverURL: serverURL, token: token, itemId: itemId, playSessionId: playSessionId)
        } else {
            TJFLog("onAppear: reporting NOT configured itemId=\(itemId != nil) serverURL=\(serverURL != nil) token=\(token != nil) userId=\(userId != nil)")
        }
        viewModel.configureMediaStreams(mediaStreams)
        viewModel.noteServedAudioServerIndex(audioServerIndex)
        viewModel.configureNowPlaying(title: title)
        // Real end of media: wait for the completion POST to settle, then let
        // the parent re-read the server-owned watched state.
        let completion = onPlaybackCompleted
        viewModel.onPlaybackCompleted = { [weak viewModel] in
            guard let viewModel else { return }
            Task { @MainActor in
                await viewModel.flushReports()
                completion?()
            }
        }
        // Carried into the PiP context so a restore rebuilds the same player.
        viewModel.playerSubtitle = subtitle
        viewModel.playerMediaType = mediaType
        // Fallback for the subtitle search: the series name for an episode,
        // the item's own title otherwise.
        viewModel.subtitleSearchTitle = subtitle ?? title
        // A restored (floating) VM already carries its episode navigation
        // (`hasNextEpisode`/`hasPreviousEpisode` + the closures). Wiring nil
        // here would erase it and the restored player could not jump to the
        // previous/next episode (the "second, broken player" symptom).
        if !isRestoring {
            wireNextEpisode()
        }
        // Server favorite flag for the heart button (fills in when it lands).
        Task { await viewModel.loadFavoriteState() }
    }

    /// Credits overlay action for the CURRENT next episode (re-run whenever
    /// `nextEpisode` changes, including after a swap). Wires ⏮ the same way.
    private func wireNextEpisode() {
        if let nextEpisode, let onPlayNextEpisode {
            viewModel.hasNextEpisode = true
            viewModel.onPlayNextEpisode = { onPlayNextEpisode(nextEpisode) }
        } else {
            viewModel.hasNextEpisode = false
            viewModel.onPlayNextEpisode = nil
        }
        if let previousEpisode, let onPlayPreviousEpisode {
            viewModel.hasPreviousEpisode = true
            viewModel.onPlayPreviousEpisode = { onPlayPreviousEpisode(previousEpisode) }
        } else {
            viewModel.hasPreviousEpisode = false
            viewModel.onPlayPreviousEpisode = nil
        }
    }

    /// Fills the Handoff activity for an active playback session. Kept out of
    /// `body`'s closure: the whole expression made the type-checker blow its
    /// per-expression budget once the controls overlay grew.
    private func configurePlayingActivity(_ activity: NSUserActivity) {
        guard let itemId, let serverURL, let userId else { return }
        let handoffItem = HandoffMediaItem(id: itemId, name: title, type: mediaType)
        let built: NSUserActivity = HandoffActivity.playingActivity(
            item: handoffItem,
            serverURL: serverURL,
            userId: userId,
            position: viewModel.currentTime
        )
        activity.title              = built.title
        activity.isEligibleForHandoff = true
        activity.isEligibleForSearch  = false
        activity.userInfo           = built.userInfo
        // M3: the closure configures a DIFFERENT activity instance than
        // `built` — these two must be copied too, or the continuation
        // never routes to the right scene / gets its userInfo stripped.
        activity.requiredUserInfoKeys  = built.requiredUserInfoKeys
        activity.targetContentIdentifier = built.targetContentIdentifier
    }

    /// Open the media and start playback for the first mount.
    private func startPlayback() {
        playbackTask = Task {
            await viewModel.prepareStream(url: streamURL, startPosition: startPosition)
            // AVPlayer presents the layer itself — no drawable to attach, no
            // warm/resolve chain (native PiP uses the same AVPlayerLayer).
            guard !Task.isCancelled else { return }
            await viewModel.togglePlayPause()
            // Resume from saved position — the media opens at 0, so seek
            // explicitly after play() (AVPlayer cannot seek on a nil item).
            if let start = startPosition, start > 0 {
                await viewModel.seek(to: start)
            }
            guard !Task.isCancelled else { return }
        }
    }

    /// In-player cover for the black loading gap while an episode swap runs.
    @ViewBuilder
    private var episodeSwapCover: some View {
        if viewModel.isSwitchingEpisode {
            ZStack {
                Color.black.ignoresSafeArea()
                VStack(spacing: 10) {
                    ProgressView()
                        .tint(.white)
                    Text(title.isEmpty ? "Cargando…" : title)
                        .font(.headline)
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text(viewModel.swapLabel ?? "Siguiente episodio")
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.7))
                }
            }
            .allowsHitTesting(false)
            .transition(.opacity)
        }
    }

    /// Options that used to occupy circles in the control bars. Reachable by
    /// long-pressing the video, so the bars stay clean without losing any
    /// playback feature.
    @ViewBuilder
    private var playbackOptionsMenu: some View {
        Button {
            showingPlaybackSettings = true
        } label: {
            Label("Ajustes de reproducción", systemImage: "slider.horizontal.3")
        }
        Divider()

        Button {
            viewModel.showQualityPicker = true
        } label: {
            Label("Calidad · \(viewModel.selectedQuality.label)", systemImage: "4k.tv")
        }

        Button {
            viewModel.showSpeedPicker = true
        } label: {
            Label("Velocidad · \(playbackSpeedLabel)", systemImage: "gauge")
        }

        Divider()

        Button {
            viewModel.showAudioPicker = true
        } label: {
            Label("Audio", systemImage: "speaker.wave.2")
        }
        .disabled(viewModel.availableAudioTracks.isEmpty)

        Button {
            viewModel.showSubtitlePicker = true
        } label: {
            Label("Subtítulos", systemImage: "text.bubble")
        }

        if viewModel.hasPreviousEpisode || viewModel.hasNextEpisode {
            Divider()
        }

        if viewModel.hasPreviousEpisode {
            Button {
                viewModel.playPreviousEpisode()
            } label: {
                Label("Episodio anterior", systemImage: "backward.end.alt.fill")
            }
        }

        if viewModel.hasNextEpisode {
            Button {
                viewModel.playNextNow()
            } label: {
                Label("Siguiente episodio", systemImage: "forward.end.alt.fill")
            }
        }

        // Episode list panel: all episodes of the current season.
        if !seasonEpisodes.isEmpty {
            Divider()
            Button {
                showingEpisodeList = true
            } label: {
                Label("Todos los episodios", systemImage: "list.bullet")
            }
        }
    }

    private var playbackSpeedLabel: String {
        let rate = viewModel.playbackRate
        return rate == 1 ? "1×" : String(format: "%.2g×", rate)
    }

    /// Episode list panel: all episodes of the current season, with the
    /// playing one highlighted. Tapping an episode swaps playback in place.
    @ViewBuilder
    private var episodeListView: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: 16) {
                ForEach(Array(seasonEpisodes.enumerated()), id: \.element.id) { _, episode in
                    Button {
                        showingEpisodeList = false
                        onPlayEpisode?(episode)
                    } label: {
                        VStack(alignment: .leading, spacing: 8) {
                            if let serverURL, let url = JellyfinArtwork.url(for: episode, serverURL: serverURL, shape: .landscape, targetWidth: 320) {
                                MareaImageView(
                                    url: url,
                                    placeholder: String(episode.name.prefix(1)),
                                    width: 0,
                                    height: 0
                                )
                                .frame(width: 220, height: 124)
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                            } else {
                                RoundedRectangle(cornerRadius: 10)
                                    .fill(MareaTheme.Colors.overlayFill.opacity(0.3))
                                    .frame(width: 220, height: 124)
                            }

                            VStack(alignment: .leading, spacing: 2) {
                                Text(episode.name)
                                    .font(.subheadline.weight(.semibold))
                                    .lineLimit(2)
                                    .frame(width: 220, alignment: .leading)
                                Text(episode.episodeLabel)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .navigationTitle("Episodios")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cerrar") { showingEpisodeList = false }
            }
        }
    }

    /// Full controls overlay, mounted only while shown.
    @ViewBuilder
    /// Controls are ALWAYS mounted and hidden with opacity instead of being
    /// torn out of the tree. Two reasons: the AirPlay route picker must never
    /// unmount (remounting it leaves the system sheet dead — later taps do
    /// nothing and the receiver list re-prompts), and the fade in/out stays a
    /// pure opacity animation. Hidden = no hit testing, so taps fall through
    /// to the video's tap catcher below.
    private var controlsOverlay: some View {
        ControlsOverlay(
            title: title,
            subtitle: subtitle,
            viewModel: viewModel,
            onDismiss: { dismissPlayer() },
            onToggleFullscreen: {
                #if os(macOS)
                if let nsWindow = NSApp.keyWindow ?? NSApp.windows.first(where: { $0.isKeyWindow }) {
                    nsWindow.toggleFullScreen(nil)
                }
                #endif
            },
            onAirPlayPresenting: onAirPlayPresenting,
            hasPreviousEpisode: previousEpisode != nil,
            hasNextEpisode: nextEpisode != nil,
            hasEpisodeList: !seasonEpisodes.isEmpty,
            onPlayPrevious: { viewModel.playPreviousEpisode() },
            onPlayNext: { viewModel.playNextNow() },
            onShowEpisodeList: { showingEpisodeList = true },
            onSeekFeedback: { showSeekFeedback($0) },
            backwardStep: seekBackwardSeconds,
            forwardStep: seekForwardSeconds,
            onShowSettings: {
                viewModel.showControls = true
                showingPlaybackSettings = true
            }
        )
        .opacity(viewModel.showControls ? 1 : 0)
        .allowsHitTesting(viewModel.showControls)
        .animation(.easeInOut(duration: 0.2), value: viewModel.showControls)
    }

    var body: some View {
        // Use .overlay() instead of ZStack so ControlsOverlay is always the
        // topmost AppKit hosting view — critical after toggleFullScreen restructures
        // the window hierarchy and can reorder ZStack children.
        // Fit/fill is applied on the layer (videoGravity): no SwiftUI
        // scaleEffect, so native embedded subtitles are never cropped.
        PlayerLayerBridge(viewModel: viewModel)
            .ignoresSafeArea()
            .background(Color.black.ignoresSafeArea())

            // Episode swap — the player stays mounted, so cover the black
            // loading gap with an in-player indicator instead of dropping back
            // out to the episode list.
            // NOTE: an active PiP session's AVPlayerLayer is hosted by
            // ThisFrameRootView (always alive) — hosting it here would rip
            // the layer out of the hierarchy the moment this cover closes.
            .overlay { episodeSwapCover }

            // Tap catcher — below controls, above video
            .overlay { playerTapCatcher }

            // External sidecar subtitles use the SRT fallback renderer.
            // Embedded tracks are drawn by AVPlayer and never enter this overlay.
            .overlay(alignment: .bottom) {
                if let text = viewModel.subtitleText {
                    Text(text)
                        // The user's size preference (Ajustes → Subtítulos)
                        // scales this overlay live via @AppStorage.
                        .font(.system(size: subtitleFontSize, weight: .semibold))
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 24)
                        .padding(.vertical, 6)
                        .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 6))
                        .padding(.bottom, viewModel.showControls ? 150 : 40)
                        .allowsHitTesting(false)
                        .transition(.opacity)
                }
            }
            // The subtitle fades in and out instead of blinking on and off.
            .mareaAnimation(MareaMotion.fade, value: viewModel.subtitleText)

            // Controls overlay — always the topmost hosting view. AirPlay's
            // route picker lives INSIDE it (top-right cluster slot), mounted
            // for the cluster's lifetime; while the system sheet is up,
            // `onAirPlayPresenting` keeps the controls from hiding.
            .overlay { controlsOverlay }

            // Seek HUD — anchored to the side the jump came from (the
            // backward / forward transport icon) and springs out from it.
            .overlay {
                if let seek = seekIndicator {
                    SeekHUD(seconds: seek.seconds, isForward: seek.isForward)
                        .frame(
                            maxWidth: .infinity,
                            maxHeight: .infinity,
                            alignment: seek.isForward ? .trailing : .leading
                        )
                        .padding(.horizontal, 64)
                }
            }

            // AirPlay status: active (green transmitting), connecting
            // (transport blocked) or last failure (tappable to dismiss).
            .overlay(alignment: .top) {
                #if !os(visionOS)
                if viewModel.isAirPlayActive {
                    Label("Transmitiendo por AirPlay", systemImage: "airplayvideo")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(.green.opacity(0.7), in: Capsule())
                        .padding(.top, 56)
                        .transition(.opacity)
                } else if viewModel.isAirPlayConnecting {                    Label("Conectando AirPlay…", systemImage: "airplayvideo")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(.black.opacity(0.6), in: Capsule())
                        .padding(.top, 56)
                        .transition(.opacity)
                } else if let message = viewModel.airplayMessage {
                    Button {
                        viewModel.dismissAirPlayMessage()
                    } label: {
                        Label("\(message) — tocar para cerrar", systemImage: "airplay.exclamationmark")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(.red.opacity(0.75), in: Capsule())
                            .padding(.top, 56)
                    }
                    .buttonStyle(.plain)
                    .transition(.opacity)
                }
                if let favError = viewModel.favoriteError {
                    Button {
                        viewModel.dismissFavoriteError()
                    } label: {
                        Label("\(favError) — tocar para cerrar", systemImage: "heart.slash")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(.red.opacity(0.75), in: Capsule())
                            .padding(.top, viewModel.airplayMessage != nil ? 100 : 56)
                    }
                    .buttonStyle(.plain)
                    .transition(.opacity)
                }
                #endif
            }

            // Skip segment overlay (intro / recap / credits) — visible even
            // when the controls are hidden, like Netflix's skip button.
            .overlay(alignment: .bottomTrailing) {
                if let segment = viewModel.activeSegment {
                    SkipSegmentOverlay(
                        segment: segment,
                        countdown: viewModel.segmentCountdown,
                        hasNextEpisode: viewModel.hasNextEpisode,
                        onSkip: {
                            let target = segment.end ?? max(0, viewModel.duration - 0.5)
                            let delta = target - viewModel.currentTime
                            viewModel.skipActiveSegment()
                            if delta > 0.5 { showSeekFeedback(delta) }
                        },
                        onPlayNext: { viewModel.playNextEpisode() }
                    )
                    .transition(.opacity)
                    .padding(.trailing, 24)
                    .padding(.bottom, viewModel.showControls ? 140 : 32)
                }
            }

            // Auto-advance countdown — Netflix-style cancelable card shown
            // after the real end. Lifted above the skip overlay when both
            // happen to be visible; any screen tap or seek also cancels it.
            .overlay(alignment: .bottomTrailing) {
                if let countdown = viewModel.autoAdvanceCountdown, viewModel.hasNextEpisode {
                    AutoAdvanceCard(
                        countdown: countdown,
                        onPlayNow: { viewModel.playNextNow() },
                        onCancel: { viewModel.cancelAutoAdvance() }
                    )
                    .transition(.opacity)
                    .padding(.trailing, 24)
                    .padding(
                        .bottom,
                        (viewModel.showControls ? 140 : 32)
                            + (viewModel.activeSegment != nil ? 74 : 0)
                    )
                }
            }

            // Error message
            .overlay {
                if let error = viewModel.errorMessage {
                    VStack(spacing: 16) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.largeTitle)
                            .foregroundStyle(.orange)
                        Text(error)
                            .multilineTextAlignment(.center)
                        HStack(spacing: 12) {
                            Button {
                                Task {
                                    isRetrying = true
                                    await viewModel.retryPlayback()
                                    isRetrying = false
                                }
                            } label: {
                                if isRetrying {
                                    ProgressView()
                                } else {
                                    Text("Reintentar")
                                }
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(MareaTheme.Colors.accent)
                            .disabled(isRetrying)

                            Button("Cerrar") { dismissPlayer() }
                                .buttonStyle(.bordered)
                        }
                    }
                    .padding(24)
                }
            }

            // Handoff takeover: another device took the item — the engine is
            // already stopped, this screen goes dark and says who took over.
            .overlay {
                if let taker = viewModel.handoffTakeoverDeviceName {
                    ZStack {
                        Color.black.ignoresSafeArea()
                        VStack(spacing: 14) {
                            Image(systemName: "rectangle.on.rectangle.slash")
                                .font(.system(size: 44))
                                .foregroundStyle(.white.opacity(0.7))
                            Text("La reproducción continuó en \(taker)")
                                .font(.title3.weight(.semibold))
                                .foregroundStyle(.white)
                                .multilineTextAlignment(.center)
                            Text("Este dispositivo se ha detenido.")
                                .font(.subheadline)
                                .foregroundStyle(.white.opacity(0.6))
                            Button("Cerrar") { dismissPlayer() }
                                .buttonStyle(.borderedProminent)
                                .tint(MareaTheme.Colors.accent)
                        }
                        .padding(32)
                    }
                    .transition(.opacity)
                }
            }

            // macOS: separate floating window for close button.
            // toggleFullScreen restructures the view hierarchy and SwiftUI overlay
            // buttons lose hit testing. A separate NSWindow bypasses this entirely.
            #if os(macOS)
            .overlay {
                CloseButtonWindowRepresentable(
                    isVisible: viewModel.showControls,
                    onClose: { dismissPlayer() }
                )
                .allowsHitTesting(false)
            }
            #endif

            #if !os(tvOS)
            .onKeyPress(.escape) {
                dismissPlayer()
                return .handled
            }
            #endif
            #if os(macOS)
            // PX-05: desktop playback shortcuts. Space toggles, arrows scrub.
            .onKeyPress(.space) {
                Task { await viewModel.togglePlayPause() }
                return .handled
            }
            .onKeyPress(.leftArrow) {
                let delta = -Double(seekBackwardSeconds)
                Task { await viewModel.seekRelative(delta) }
                showSeekFeedback(delta)
                return .handled
            }
            .onKeyPress(.rightArrow) {
                let delta = Double(seekForwardSeconds)
                Task { await viewModel.seekRelative(delta) }
                showSeekFeedback(delta)
                return .handled
            }
            #endif
            #if os(tvOS)
            // E8: tvOS has no close control — the Menu button was a dead end.
            .onExitCommand { dismissPlayer() }
            #endif
            #if !os(tvOS)
            .simultaneousGesture(
                MagnifyGesture()
                    .onChanged { value in handleMagnifyChanged(value) }
                    .onEnded { value in handleMagnifyEnded(value) }
            )
            #endif
        .onAppear(perform: handlePlayerAppear)
        .onChange(of: streamURL) { _, newURL in
            // Episode swap: stay mounted and hand the engine the new stream — the
            // player never drops back out to the episode list.
            wireNextEpisode()
            // A fast double-swap must not stack concurrent prepares: the
            // older task is cancelled and its async subtitle loads are
            // generation-guarded inside the view model.
            episodeSwapTask?.cancel()
            episodeSwapTask = Task {
                await viewModel.switchToEpisode(
                    url: newURL,
                    startPosition: startPosition,
                    itemId: itemId,
                    serverURL: serverURL,
                    token: token,
                    userId: userId,
                    playSessionId: playSessionId,
                    mediaStreams: mediaStreams,
                    audioServerIndex: audioServerIndex
                )
            }
        }
        .onChange(of: audioServerIndex) { _, _ in
            // Índice servido tardío (mismo caso que `mediaStreams`): solo
            // registra, sin tocar playback (el stream ya es ese).
            viewModel.noteServedAudioServerIndex(audioServerIndex)
        }
        .onChange(of: itemId) { _, _ in
            // `streamURL` and `mediaStreams`/`itemId` update in separate
            // render passes (DetailView/DirectPlayer set them sequentially):
            // the streamURL swap above may have run with the PREVIOUS
            // episode's streams. Re-sync late-arriving props without
            // touching playback.
            viewModel.refreshMediaStreams(mediaStreams)
        }
        .onChange(of: mediaStreams) { _, _ in
            viewModel.refreshMediaStreams(mediaStreams)
        }
        .onChange(of: nextEpisode) { _, _ in
            // The credits list can resolve AFTER mount — keep the overlay wired.
            wireNextEpisode()
        }
        .onDisappear(perform: handlePlayerDisappear)
        .onChange(of: viewModel.playbackCompleted) { _, completed in
            guard completed else { return }
            Task { await loadRelatedAfterCompletion() }
        }
        .onChange(of: viewModel.isPlaying) { _, playing in
            // Show controls when playback pauses/stops unexpectedly (buffering, error)
            if wasPlaying && !playing {
                withAnimation(.easeInOut(duration: 0.2)) {
                    viewModel.showControls = true
                }
                resetControlsTimer()
            }
            wasPlaying = playing
        }
        // Handoff: publish the current playback state so the user can resume on
        // another Apple device. Only published when we have a full session
        // (itemId + serverURL + userId present); the token is deliberately
        // omitted — the receiving device reads its own from the shared Keychain.
        .userActivity(
            HandoffActivity.playing,
            isActive: itemId != nil && serverURL != nil && userId != nil
                // F3: never advertise `playing` while the center says another
                // owner holds the slot — a desync would otherwise publish
                // detail/browsing AND playing simultaneously.
                && HandoffCenter.shared.isPlaybackActive
        ) { activity in
            configurePlayingActivity(activity)
        }
        // m5: while this view is gone (PiP float window) NO player advertises
        // `playing` — with the center still holding Handoff, zero activities
        // were announced. Hand it back to browsing; the restored player
        // re-claims it in configureNowPlaying.
        .onDisappear {
            HandoffCenter.shared.setPlaybackActive(false)
        }
        .overlay {
            if showingPostPlayback, !relatedItems.isEmpty {
                PostPlaybackOverlay(
                    items: relatedItems,
                    serverURL: serverURL,
                    onPlay: { item in
                        withAnimation(MareaMotion.standard) {
                            showingPostPlayback = false
                        }
                        if let onOpenRelated {
                            onOpenRelated(item)
                        } else {
                            dismissPlayer()
                        }
                    },
                    onDismiss: {
                        withAnimation(MareaMotion.standard) {
                            showingPostPlayback = false
                        }
                    }
                )
                .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .sheet(isPresented: $showingPlaybackSettings) {
            PlaybackSettingsSheet(viewModel: viewModel)
        }
        .sheet(isPresented: $viewModel.showAudioPicker) {
            AudioPickerSheet(
                tracks: viewModel.availableAudioTracks,
                selected: viewModel.selectedAudioTrackIndex
            ) { track in
                Task { await viewModel.selectAudioTrack(track) }
            }
        }
        .sheet(isPresented: $viewModel.showSubtitlePicker) {
            SubtitlePickerSheet(viewModel: viewModel) { track in
                Task { await viewModel.selectSubtitleTrack(track) }
            }
        }
        .sheet(isPresented: $viewModel.showSpeedPicker) {
            SpeedPickerSheet(
                currentRate: viewModel.playbackRate
            ) { rate in
                Task { await viewModel.setPlaybackRate(rate) }
            }
        }
        .sheet(isPresented: $viewModel.showQualityPicker) {
            QualityPickerSheet(
                current: viewModel.selectedQuality
            ) { quality in
                Task { await viewModel.switchQuality(quality) }
            }
        }
        .sheet(isPresented: $showingEpisodeList) {
            NavigationStack {
                episodeListView
            }
        }
    }

    // MARK: - Fit / fill gestures

    private func handlePlayerDisappear() {
        #if os(iOS)
        restoreOrientation()
        viewModel.detachPipHandlers()
        Self.presentedCount = max(0, Self.presentedCount - 1)
        #endif
        playbackTask?.cancel()
        playbackTask = nil
        episodeSwapTask?.cancel()
        episodeSwapTask = nil
        controlsTimer?.invalidate()
        viewModel.stopUpdating()
        if allowStop {
            viewModel.handleViewExit(handoffAllowed: !PlayerTeardown.consumeErrorFlag())
        }
    }

    private func handlePlayerAppear() {
        #if os(iOS)
        forceLandscape()
        viewModel.onPiPClosed = { dismissPlayer() }
        viewModel.playbackTitle = title
        viewModel.attachPipHandlers()
        Self.presentedCount += 1
        if isRestoring {
            PipCoordinator.shared.releaseFloating()
        }
        #endif
        PlayerTeardown.reset()
        configureEpisode()
        viewModel.startUpdating()
        if !isRestoring { startPlayback() }
        resetControlsTimer()
    }

    @ViewBuilder
    private var playerTapCatcher: some View {
        #if os(tvOS)
        Color.clear
            .contentShape(Rectangle())
            .onTapGesture {
                // Screen tap while the countdown runs → stay on this episode.
                viewModel.cancelAutoAdvance()
                togglePlayerControls()
            }
            .contextMenu { playbackOptionsMenu }
        #else
        GeometryReader { geometry in
            Color.clear
                .contentShape(Rectangle())
                .gesture(playerTapGesture(width: geometry.size.width))
                .contextMenu { playbackOptionsMenu }
        }
        #endif
    }

    #if !os(tvOS)
    private func playerTapGesture(width: CGFloat) -> some Gesture {
        SpatialTapGesture(count: 2)
            .exclusively(before: SpatialTapGesture(count: 1))
            .onEnded { result in
                switch result {
                case .first(let value):
                    let delta = value.location.x < width / 2
                        ? -Double(seekBackwardSeconds)
                        : Double(seekForwardSeconds)
                    Task { await viewModel.seekRelative(delta) }
                    showSeekFeedback(delta)
                case .second:
                    // Screen tap while the countdown runs → stay on this
                    // episode (the seek above cancels too, via `seek`).
                    viewModel.cancelAutoAdvance()
                    togglePlayerControls()
                }
            }
    }
    #endif

    private func togglePlayerControls() {
        withAnimation(.easeInOut(duration: 0.2)) {
            viewModel.showControls.toggle()
        }
        if viewModel.showControls { resetControlsTimer() }
        else { controlsTimer?.invalidate() }
    }

    #if !os(tvOS)
    /// Pinch out → fill the whole screen (crop overflow).
    /// Pinch in → fit the whole video (letterbox, no crop).
    private func handleMagnifyChanged(_ value: MagnifyGesture.Value) {
        isPinching = true
        let fill = value.magnification >= 1
        if viewModel.isFill != fill {
            viewModel.setFill(fill)
        }
    }

    private func handleMagnifyEnded(_ value: MagnifyGesture.Value) {
        isPinching = false
        lastPinchEnd = Date()
        viewModel.setFill(value.magnification >= 1)
    }
    #endif

    /// Brief, animated confirmation of a seek: springs in from the seek
    /// direction and fades out on its own.
    private func showSeekFeedback(_ delta: Double) {
        seekFeedbackTask?.cancel()
        withAnimation(.spring(response: 0.3, dampingFraction: 0.75)) {
            seekIndicator = SeekIndicator(seconds: abs(delta), isForward: delta > 0)
        }
        seekFeedbackTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(0.85))
            guard !Task.isCancelled else { return }
            withAnimation(MareaMotion.fade) { seekIndicator = nil }
        }
    }

    /// Natural end: look for downloaded library titles related to the item
    /// that just finished and offer them before the user leaves the player.
    private func loadRelatedAfterCompletion() async {
        guard let discovery else { return }
        let items = await discovery.relatedDownloaded(
            itemId: itemId,
            title: title,
            seriesName: subtitle
        )
        guard !items.isEmpty else { return }
        withAnimation(MareaMotion.standard) {
            relatedItems = items
            showingPostPlayback = true
        }
    }

    private func resetControlsTimer() {
        controlsTimer?.invalidate()
        controlsTimer = Timer.scheduledTimer(withTimeInterval: 5.0, repeats: false) { _ in
            Task { @MainActor in
                withAnimation(.easeInOut(duration: 0.3)) {
                    viewModel.showControls = false
                }
            }
        }
    }

    /// AirPlay route sheet presentation state — the picker is mounted for
    /// the player's whole lifetime now, so this no longer guards against
    /// unmounting; it still freezes the controls auto-hide while the
    /// system sheet is up and re-arms it when the sheet closes.
    private func onAirPlayPresenting(_ presenting: Bool) {
        isRouteSheetPresenting = presenting
        if presenting {
            controlsTimer?.invalidate()
            viewModel.showControls = true
        } else if viewModel.showControls {
            resetControlsTimer()
        }
    }

    #if os(iOS)
    private func forceLandscape() {
        // Lock to landscape FIRST — supportedInterfaceOrientationsFor returns this,
        // forcing iOS to rotate away from portrait.
        UIApplication.shared.tjf_orientationLock = [.landscapeLeft, .landscapeRight]

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            let windowScene = UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }
            .first

            // Supported API only: the old UIDevice.setValue(_, forKey:
            // "orientation") KVC hack is rejected (E17) — geometry update +
            // rotation re-evaluation is the sanctioned path.
            if let windowScene {
                windowScene.requestGeometryUpdate(.iOS(interfaceOrientations: .landscapeRight))
            }
            UINavigationController.attemptRotationToDeviceOrientation()
        }
    }

    private func restoreOrientation() {
        // Back to portrait: the rest of the app never rotates.
        UIApplication.shared.tjf_orientationLock = .portrait

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            let windowScene = UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }
                .first
            windowScene?.requestGeometryUpdate(.iOS(interfaceOrientations: .portrait))
            UINavigationController.attemptRotationToDeviceOrientation()
        }

        // Safety: ensure the portrait lock after transition
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            UIApplication.shared.tjf_orientationLock = .portrait
        }
    }
    #endif
}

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
private struct PlayerLayerBridge: NSViewRepresentable {
    let viewModel: PlayerViewModel

    func makeNSView(context: Context) -> PlayerLayerContainer {
        PlayerLayerContainer()
    }

    func updateNSView(_ nsView: PlayerLayerContainer, context: Context) {
        nsView.host(viewModel.engine.renderingLayer)
    }
}

private class PlayerLayerContainer: NSView {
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
private struct PlayerLayerBridge: UIViewRepresentable {
    let viewModel: PlayerViewModel

    func makeUIView(context: Context) -> PlayerLayerContainerView {
        PlayerLayerContainerView()
    }

    func updateUIView(_ uiView: PlayerLayerContainerView, context: Context) {
        uiView.host(viewModel.engine.renderingLayer)
    }
}

private class PlayerLayerContainerView: UIView {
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
private struct AirPlayRoutePicker: UIViewRepresentable {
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
private struct AirPlayRoutePicker: NSViewRepresentable {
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

/// Full-screen controls, laid out like the reference player:
/// top-left close + title/subtitle, top-right icon cluster (including the
/// persistent AirPlay picker), centered transport with previous/next
/// episode, and a full-width scrubber with segment ticks plus a
/// "Termina a las HH:mm" estimate.
// MARK: - Subtitle menu

/// Contents of the subtitle menu, shared by the quick controls and the
/// playback settings panel so subtitles behave exactly like audio: a list of
/// tracks with a checkmark, plus the full manager only when needed.
private struct SubtitleTrackMenuContent: View {
    @Bindable var viewModel: PlayerViewModel
    var onManage: () -> Void

    var body: some View {
        Button {
            Task { await viewModel.selectSubtitleTrack(nil) }
        } label: {
            if viewModel.selectedSubtitleTrackIndex == nil,
               viewModel.burnedInSubtitleServerIndex == nil {
                Label("Desactivados", systemImage: "checkmark")
            } else {
                Text("Desactivados")
            }
        }

        ForEach(viewModel.availableSubtitleTracks) { track in
            Button {
                Task { await viewModel.selectSubtitleTrack(track) }
            } label: {
                if track.id == viewModel.selectedSubtitleTrackIndex {
                    Label(track.name, systemImage: "checkmark")
                } else {
                    Text(track.name)
                }
            }
        }

        Divider()

        Button(action: onManage) {
            Label("Gestionar subtítulos…", systemImage: "ellipsis.circle")
        }
    }
}

private struct ControlsOverlay: View {
    let title: String
    var subtitle: String? = nil
    let viewModel: PlayerViewModel
    let onDismiss: () -> Void
    let onToggleFullscreen: () -> Void
    /// System route-sheet presentation state, bubbled up so the host can
    /// freeze the controls auto-hide while the sheet is on screen.
    var onAirPlayPresenting: (Bool) -> Void = { _ in }

    // MARK: Episode navigation (bottom bar)
    var hasPreviousEpisode: Bool = false
    var hasNextEpisode: Bool = false
    var hasEpisodeList: Bool = false
    var onPlayPrevious: (() -> Void)? = nil
    var onPlayNext: (() -> Void)? = nil
    var onShowEpisodeList: (() -> Void)? = nil
    /// Reports the seek delta so the host can animate its HUD.
    var onSeekFeedback: (Double) -> Void = { _ in }
    var backwardStep: Int = 15
    var forwardStep: Int = 30
    var onShowSettings: () -> Void = {}

    var body: some View {
        VStack(spacing: 0) {
            topBar

            Spacer()

            transportRow

            Spacer()

            bottomBar
        }
    }

    // MARK: Top bar

    private var topBar: some View {
        HStack(alignment: .center, spacing: 12) {
            #if !os(macOS)
            Button(action: onDismiss) {
                Image(systemName: "chevron.down")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .background(.black.opacity(0.4), in: Circle())
            }
            #endif

            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.headline)
                    .foregroundStyle(.white)
                    .lineLimit(1)
                if let subtitle {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.65))
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 8)

            // Top-right cluster, deliberately reduced to the three essentials:
            // PiP, favorite and the real AirPlay route picker. Everything else
            // (quality, speed, audio, subtitles) lives in the player's context
            // menu, so the functionality stays reachable without adding
            // visible chrome.
            HStack(spacing: 6) {
                #if os(macOS)
                // macOS equivalent of the PiP slot: the window control.
                clusterButton("arrow.up.left.and.arrow.down.right", action: onToggleFullscreen)
                #endif
                #if os(iOS)
                if viewModel.isPipWindowActive {
                    // Floating already — pull playback back into fullscreen.
                    clusterButton("pip.exit") {
                        Task { await viewModel.resumeFromPictureInPicture() }
                    }
                } else {
                    // Native PiP: no playlist resolve — startPictureInPicture is
                    // a thin call over the shared AVPlayerLayer, so the control
                    // never needs a warm-up state.
                    clusterButton("pip") {
                        Task { await viewModel.startPictureInPicture() }
                    }
                    .disabled(!viewModel.isPlaying && viewModel.currentTime <= 0)
                }
                #endif

                clusterButton(
                    viewModel.isFavorite ? "heart.fill" : "heart",
                    disabled: viewModel.isTogglingFavorite
                ) {
                    Task { await viewModel.toggleFavorite() }
                }
                .accessibilityLabel(viewModel.isFavorite ? "Quitar de favoritos" : "Añadir a favoritos")

                #if os(iOS) || os(macOS)
                // AVRoutePickerView draws Apple's own AirPlay glyph
                // (airplayvideo) and opens the system route sheet.
                AirPlayRoutePicker(onPresentingChanged: onAirPlayPresenting)
                    .frame(width: 40, height: 40)
                    .background(.black.opacity(0.4), in: Circle())
                    .accessibilityLabel("AirPlay")
                #endif

                clusterButton("slider.horizontal.3", action: onShowSettings)
                    .accessibilityLabel("Ajustes de reproducción")

                Menu {
                    Menu {
                        ForEach(StreamQuality.allCases) { quality in
                            Button {
                                Task { await viewModel.switchQuality(quality) }
                            } label: {
                                if quality == viewModel.selectedQuality {
                                    Label(quality.label, systemImage: "checkmark")
                                } else { Text(quality.label) }
                            }
                        }
                    } label: {
                        Label("Calidad · \(viewModel.selectedQuality.label)", systemImage: "4k.tv")
                    }
                    Menu {
                        ForEach([Float(0.5), 0.75, 1, 1.25, 1.5, 2], id: \.self) { rate in
                            Button {
                                Task { await viewModel.setPlaybackRate(rate) }
                            } label: {
                                let label = rate == 1 ? "Normal" : "\(rate.formatted(.number.precision(.fractionLength(0...2))))×"
                                if rate == viewModel.playbackRate { Label(label, systemImage: "checkmark") }
                                else { Text(label) }
                            }
                        }
                    } label: {
                        Label("Velocidad · \(viewModel.playbackRate.formatted(.number.precision(.fractionLength(0...2))))×", systemImage: "gauge")
                    }
                    Menu {
                        ForEach(viewModel.availableAudioTracks) { track in
                            Button {
                                Task { await viewModel.selectAudioTrack(track) }
                            } label: {
                                if track.id == viewModel.selectedAudioTrackIndex { Label(track.name, systemImage: "checkmark") }
                                else { Text(track.name) }
                            }
                        }
                    } label: {
                        Label("Audio", systemImage: "speaker.wave.2")
                    }
                    .disabled(viewModel.availableAudioTracks.isEmpty)
                    Menu {
                        SubtitleTrackMenuContent(viewModel: viewModel) {
                            viewModel.showSubtitlePicker = true
                        }
                    } label: {
                        Label("Subtítulos", systemImage: "captions.bubble")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.title3)
                        .foregroundStyle(.white)
                        .frame(width: 40, height: 40)
                        .background(.black.opacity(0.4), in: Circle())
                }
                .accessibilityLabel("Opciones de reproducción")
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }

    private func clusterButton(
        _ icon: String,
        disabled: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(.white)
                .frame(width: 40, height: 40)
                .background(.black.opacity(0.4), in: Circle())
                .opacity(disabled ? 0.35 : 1)
        }
        .disabled(disabled)
    }

    // MARK: Transport

    private var transportRow: some View {
        Group {
        // Never cover visible playback with the spinner: a stale buffering
        // flag while the playhead is actually running is ignored. While a
        // hot swap runs, the swap cover already owns the only spinner.
        if !viewModel.isSwitchingEpisode,
           viewModel.isSeeking || (viewModel.isBuffering && !viewModel.isPlaying) {
            ProgressView()
                .controlSize(.large)
                .tint(.white)
                .frame(width: 84, height: 84)
                .accessibilityLabel(viewModel.isSeeking ? "Buscando" : "Cargando")
        } else {
        HStack(spacing: 40) {
            transportButton(
                icon: SeekSettings.symbolName(seconds: backwardStep, forward: false),
                size: 34,
                disabled: false
            ) {
                let target = max(0, viewModel.currentTime - Double(backwardStep))
                Task { await viewModel.seek(to: target) }
                onSeekFeedback(-Double(backwardStep))
            }
            .accessibilityLabel("Retroceder \(backwardStep) segundos")

            Button(action: { Task { await viewModel.togglePlayPause() } }) {
                Image(systemName: viewModel.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 54, weight: .medium))
                    .foregroundStyle(.white)
                    .frame(width: 84, height: 84)
                    .shadow(radius: 4)
            }
            .accessibilityLabel(viewModel.isPlaying ? "Pausar" : "Reproducir")

            transportButton(
                icon: SeekSettings.symbolName(seconds: forwardStep, forward: true),
                size: 34,
                disabled: false
            ) {
                let target = min(viewModel.duration, viewModel.currentTime + Double(forwardStep))
                Task { await viewModel.seek(to: target) }
                onSeekFeedback(Double(forwardStep))
            }
            .accessibilityLabel("Avanzar \(forwardStep) segundos")
        }
        }
        }
    }

    private func transportButton(
        icon: String,
        size: CGFloat,
        disabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: size))
                .foregroundStyle(.white)
                // No dark circle behind transport controls: the shadow already
                // separates them from bright video, and the empty disc read as
                // a bulky chrome the reference player doesn't have. Padding
                // keeps the tap target at 56×56.
                .padding(14)
                .contentShape(Circle())
                .shadow(radius: 2)
                .opacity(disabled ? 0.3 : 1)
        }
        .disabled(disabled)
    }

    // MARK: Bottom bar

    private var bottomActionsRow: some View {
        HStack(spacing: 8) {
            if hasPreviousEpisode {
                Button(action: { onPlayPrevious?() }) {
                    Label("Anterior", systemImage: "backward.end.alt.fill")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.white.opacity(0.85))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(.white.opacity(0.12), in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Episodio anterior")
            }

            if hasEpisodeList {
                Button(action: { onShowEpisodeList?() }) {
                    Label("Episodios", systemImage: "list.bullet")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.white.opacity(0.85))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(.white.opacity(0.12), in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Lista de episodios")
            }

            if hasNextEpisode {
                Button(action: { onPlayNext?() }) {
                    Label("Siguiente", systemImage: "forward.end.alt.fill")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.white.opacity(0.85))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(.white.opacity(0.12), in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Siguiente episodio")
            }

            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 4)
    }

    private var bottomBar: some View {
        VStack(spacing: 8) {
            if hasPreviousEpisode || hasNextEpisode || hasEpisodeList {
                bottomActionsRow
            }

            SeekBar(
                currentTime: viewModel.currentTime,
                duration: viewModel.duration,
                ticks: viewModel.segmentTicks
            ) { newTime in
                Task { await viewModel.seek(to: newTime) }
            }

            HStack {
                Text(formatTime(viewModel.currentTime))
                Spacer()
                Text("-" + formatTime(remaining))
            }
            .font(.caption)
            .foregroundStyle(.white)

            if let endsAt {
                Text("Termina a las \(endsAt)")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.6))
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 12)
        .background(
            LinearGradient(
                colors: [.clear, .black.opacity(0.7)],
                startPoint: .top,
                endPoint: .bottom
            )
        )
    }

    private var remaining: Double {
        max(0, viewModel.duration - viewModel.currentTime)
    }

    /// Clock time when playback ends — derived from the live remaining
    /// time so it stays accurate while the player runs.
    private var endsAt: String? {
        guard viewModel.duration > 0, remaining > 0 else { return nil }
        let endsAtDate = Date().addingTimeInterval(remaining)
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: endsAtDate)
    }

    private func formatTime(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let total = Int(seconds)
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%d:%02d", m, s)
    }
}

// MARK: - Seek Bar

private struct SeekBar: View {
    let currentTime: Double
    let duration: Double
    /// 0...1 positions of segment markers drawn as ticks on the bar.
    var ticks: [Double] = []
    let onSeek: (Double) -> Void

    @State private var scrubTime: Double?

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 3)
                    .fill(.white.opacity(0.3))
                    .frame(height: 6)

                RoundedRectangle(cornerRadius: 3)
                    .fill(.white)
                    .frame(width: progressWidth(total: geo.size.width), height: 6)

                // Segment/chapter ticks (intro, recap, credits) drawn as
                // notches over the played track, like the reference bar.
                ForEach(Array(ticks.enumerated()), id: \.offset) { _, fraction in
                    RoundedRectangle(cornerRadius: 1)
                        .fill(.black.opacity(0.55))
                        .frame(width: 2, height: 10)
                        .offset(x: geo.size.width * CGFloat(fraction) - 1)
                }

                Circle()
                    .fill(.white)
                    .frame(width: 14, height: 14)
                    .offset(x: progressWidth(total: geo.size.width) - 7)
            }
            .frame(height: 20)
            .contentShape(Rectangle())
            #if !os(tvOS)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let fraction = max(0, min(1, value.location.x / geo.size.width))
                        scrubTime = fraction * duration
                    }
                    .onEnded { _ in
                        if let scrubTime {
                            onSeek(scrubTime)
                        }
                        scrubTime = nil
                    }
            )
            #endif
        }
        .frame(height: 20)
    }

    private func progressWidth(total: CGFloat) -> CGFloat {
        let time = scrubTime ?? currentTime
        guard duration > 0 else { return 0 }
        return total * CGFloat(time / duration)
    }
}

// MARK: - HUD Indicators

private struct SeekHUD: View {
    let seconds: Double
    let isForward: Bool

    var body: some View {
        VStack(spacing: 4) {
            Image(systemName: isForward ? "goforward" : "gobackward")
                .font(.system(size: 26, weight: .bold))
                .symbolEffect(.bounce, value: seconds)
            Text("\(Int(seconds)) s")
                .font(.caption.weight(.bold))
                .contentTransition(.numericText())
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .background(.black.opacity(0.62), in: RoundedRectangle(cornerRadius: 14))
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(.white.opacity(0.15), lineWidth: 0.5)
        )
        .transition(
            .asymmetric(
                insertion: .scale(scale: 0.7, anchor: isForward ? .trailing : .leading)
                    .combined(with: .opacity)
                    .combined(with: .offset(x: isForward ? 38 : -38)),
                removal: .scale(scale: 0.9, anchor: isForward ? .trailing : .leading)
                    .combined(with: .opacity)
                    .combined(with: .offset(x: isForward ? 18 : -18))
            )
        )
    }
}

private struct SeekIndicator: Equatable {
    let seconds: Double
    let isForward: Bool
}

// MARK: - Auto-advance Countdown Card

/// Netflix-style "next episode" card shown after the real end of an episode
/// with a successor. Two ways out: play now, or cancel (also reachable by
/// tapping the screen anywhere).
private struct AutoAdvanceCard: View {
    let countdown: Double
    let onPlayNow: () -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(alignment: .trailing, spacing: 10) {
            Text("Siguiente episodio en \(Int(countdown.rounded(.up)))s")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(.black.opacity(0.6), in: Capsule())

            HStack(spacing: 10) {
                Button(action: onPlayNow) {
                    HStack(spacing: 8) {
                        Image(systemName: "forward.end.fill")
                            .font(.subheadline)
                        Text("Reproducir ahora")
                            .font(.subheadline.weight(.semibold))
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)
                    .background(.gray.opacity(0.55), in: Capsule())
                    .foregroundStyle(.white)
                }
                .buttonStyle(.plain)

                Button(action: onCancel) {
                    Text("Cancelar")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 18)
                        .padding(.vertical, 12)
                        .background(.black.opacity(0.5), in: Capsule())
                        .foregroundStyle(.white.opacity(0.85))
                }
                .buttonStyle(.plain)
            }
        }
    }
}

// MARK: - Skip Segment Overlay

/// Netflix-style skip button(s) shown when the playhead is inside an
/// intro / recap / credits segment.
private struct SkipSegmentOverlay: View {
    let segment: SegmentMarker
    let countdown: Double?
    let hasNextEpisode: Bool
    let onSkip: () -> Void
    let onPlayNext: () -> Void

    var body: some View {
        VStack(alignment: .trailing, spacing: 10) {
            if segment.type == .credits {
                // Ending: only "next episode" remains, no skip-to-end.
                if hasNextEpisode {
                    skipButton(label: "Siguiente episodio", icon: "forward.end.fill", action: onPlayNext)
                }
            } else {
                skipButton(label: label, icon: "fastforward", action: onSkip)
            }

            if let countdown {
                Text("Auto en \(Int(countdown.rounded(.up)))s")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.7))
            }
        }
    }

    private var label: String {
        switch segment.type {
        case .intro: "Saltar intro"
        case .recap: "Saltar resumen"
        case .credits: "Saltar créditos"
        }
    }

    /// Capsule pill matching the reference's bottom-right skip control:
    /// translucent gray fill, no hard border, white label.
    private func skipButton(label: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.subheadline)
                Text(label)
                    .font(.subheadline.weight(.semibold))
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .background(.gray.opacity(0.55), in: Capsule())
            .foregroundStyle(.white)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Post-playback related shelf

/// Netflix-style "what's next" shelf shown when a title reaches its natural
/// end: downloaded library titles related to what just finished.
private struct PostPlaybackOverlay: View {
    let items: [JellyfinMediaItem]
    let serverURL: URL?
    let onPlay: (JellyfinMediaItem) -> Void
    let onDismiss: () -> Void

    var body: some View {
        ZStack(alignment: .bottom) {
            LinearGradient(
                colors: [.black.opacity(0.35), .black.opacity(0.94)],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()
            .contentShape(Rectangle())
            .onTapGesture(perform: onDismiss)

            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("A continuación")
                            .font(.title3.bold())
                            .foregroundStyle(.white)
                        Text("Descargados y relacionados con lo que acabas de ver")
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.7))
                    }
                    Spacer()
                    Button(action: onDismiss) {
                        Image(systemName: "xmark")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.white)
                            .frame(width: 34, height: 34)
                            .background(.white.opacity(0.16), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Cerrar recomendaciones")
                }
                .padding(.horizontal, 20)

                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 10) {
                        ForEach(items) { item in
                            Button {
                                onPlay(item)
                            } label: {
                                MediaCardView(
                                    item: item,
                                    imageURL: imageURL(for: item),
                                    revealWithRow: false
                                )
                            }
                            .mareaCardButtonStyle()
                        }
                    }
                    .padding(.horizontal, 20)
                    .scrollTargetLayout()
                }
                .scrollTargetBehavior(.viewAligned)
            }
            .padding(.top, 22)
            .padding(.bottom, 22)
            .background(
                MareaTheme.Colors.background.opacity(0.96),
                in: UnevenRoundedRectangle(
                    topLeadingRadius: 22,
                    bottomLeadingRadius: 0,
                    bottomTrailingRadius: 0,
                    topTrailingRadius: 22
                )
            )
        }
    }

    private func imageURL(for item: JellyfinMediaItem) -> URL? {
        guard let serverURL else { return nil }
        return item.artworkURL(serverURL: serverURL)
    }
}

// MARK: - Playback Settings Sheet

private struct PlaybackSettingsSheet: View {
    @Bindable var viewModel: PlayerViewModel
    @Environment(\.dismiss) private var dismiss
    @AppStorage(SeekSettings.Key.forward) private var forwardSeconds: Int = 30
    @AppStorage(SeekSettings.Key.backward) private var backwardSeconds: Int = 15

    var body: some View {
        NavigationStack {
            List {
                Section("Reproducción") {
                    Menu {
                        ForEach(StreamQuality.allCases) { quality in
                            Button {
                                Task { await viewModel.switchQuality(quality) }
                            } label: {
                                if quality == viewModel.selectedQuality {
                                    Label(quality.label, systemImage: "checkmark")
                                } else {
                                    Text(quality.label)
                                }
                            }
                        }
                    } label: {
                        panelRow("Calidad", icon: "4k.tv", value: viewModel.selectedQuality.label)
                    }

                    Menu {
                        ForEach(speeds, id: \.rate) { speed in
                            Button {
                                Task { await viewModel.setPlaybackRate(speed.rate) }
                            } label: {
                                if speed.rate == viewModel.playbackRate {
                                    Label(speed.label, systemImage: "checkmark")
                                } else {
                                    Text(speed.label)
                                }
                            }
                        }
                    } label: {
                        panelRow("Velocidad", icon: "gauge", value: speedLabel)
                    }
                }

                Section("Audio y Subtítulos") {
                    Menu {
                        ForEach(viewModel.availableAudioTracks) { track in
                            Button {
                                Task { await viewModel.selectAudioTrack(track) }
                            } label: {
                                if track.id == viewModel.selectedAudioTrackIndex {
                                    Label(track.name, systemImage: "checkmark")
                                } else {
                                    Text(track.name)
                                }
                            }
                        }
                    } label: {
                        panelRow("Audio", icon: "speaker.wave.2", value: currentAudioLabel)
                    }
                    .disabled(viewModel.availableAudioTracks.isEmpty)

                    Menu {
                        SubtitleTrackMenuContent(viewModel: viewModel) {
                            viewModel.showSubtitlePicker = true
                        }
                    } label: {
                        panelRow(
                            "Subtítulos",
                            icon: "captions.bubble",
                            value: currentSubtitleLabel,
                            chevron: true
                        )
                    }
                }

                Section("Saltos") {
                    Menu {
                        ForEach(SeekSettings.options, id: \.self) { seconds in
                            Button {
                                backwardSeconds = seconds
                            } label: {
                                if seconds == backwardSeconds {
                                    Label("\(seconds) s", systemImage: "checkmark")
                                } else {
                                    Text("\(seconds) s")
                                }
                            }
                        }
                    } label: {
                        panelRow("Retroceder", icon: "gobackward", value: "\(backwardSeconds) s")
                    }

                    Menu {
                        ForEach(SeekSettings.options, id: \.self) { seconds in
                            Button {
                                forwardSeconds = seconds
                            } label: {
                                if seconds == forwardSeconds {
                                    Label("\(seconds) s", systemImage: "checkmark")
                                } else {
                                    Text("\(seconds) s")
                                }
                            }
                        }
                    } label: {
                        panelRow("Avanzar", icon: "goforward", value: "\(forwardSeconds) s")
                    }
                }
            }
            .navigationTitle("Reproducción")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Listo") { dismiss() }
                }
            }
        }
        // Contextual playback panel, not a full app-settings page.
        #if os(iOS)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        #endif
        #if os(macOS)
        .frame(minWidth: 380, idealHeight: 460)
        #endif
    }

    private let speeds: [(label: String, rate: Float)] = [
        ("0.5x", 0.5),
        ("0.75x", 0.75),
        ("Normal", 1.0),
        ("1.25x", 1.25),
        ("1.5x", 1.5),
        ("2x", 2.0),
    ]

    /// Row used by the native menus above: title, current value, optional
    /// disclosure. No custom chrome beyond the system List styling.
    private func panelRow(
        _ title: String,
        icon: String,
        value: String,
        chevron: Bool = false
    ) -> some View {
        HStack {
            Label(title, systemImage: icon)
            Spacer()
            Text(value)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            if chevron {
                Image(systemName: "chevron.right")
                    .font(.caption.bold())
                    .foregroundStyle(.tertiary)
            }
        }
    }

    private var speedLabel: String {
        let rate = viewModel.playbackRate
        return rate == 1 ? "1×" : String(format: "%.2g×", rate)
    }

    private var currentAudioLabel: String {
        guard let selected = viewModel.selectedAudioTrackIndex,
              let track = viewModel.availableAudioTracks.first(where: { $0.id == selected })
        else {
            return viewModel.availableAudioTracks.first?.name ?? "Predeterminado"
        }
        return track.name
    }

    private var currentSubtitleLabel: String {
        if let idx = viewModel.selectedSubtitleTrackIndex,
           let track = viewModel.availableSubtitleTracks.first(where: { $0.id == idx }) {
            return track.name
        }
        return "Desactivados"
    }
}

// MARK: - Sheets

private struct AudioPickerSheet: View {
    let tracks: [AudioTrack]
    let selected: Int?
    let onSelect: (AudioTrack?) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List(tracks) { track in
                Button {
                    onSelect(track)
                    dismiss()
                } label: {
                    HStack {
                        VStack(alignment: .leading) {
                            Text(track.name)
                            if let lang = track.languageName ?? track.language {
                                Text(lang).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        if track.id == selected {
                            Image(systemName: "checkmark").foregroundStyle(MareaTheme.Colors.accent)
                        }
                    }
                }
            }
            .navigationTitle("Pista de audio")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancelar") { dismiss() }
                }
            }
        }
    }
}

private struct SubtitlePickerSheet: View {
    @Bindable var viewModel: PlayerViewModel
    let onSelect: (SubtitleTrack?) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var showSearch = false

    var body: some View {
        NavigationStack {
            List {
                Button {
                    onSelect(nil)
                    dismiss()
                } label: {
                    HStack {
                        Text("Desactivados")
                        Spacer()
                        if viewModel.selectedSubtitleTrackIndex == nil
                            && viewModel.burnedInSubtitleServerIndex == nil {
                            Image(systemName: "checkmark").foregroundStyle(MareaTheme.Colors.accent)
                        }
                    }
                }

                if viewModel.availableSubtitleTracks.isEmpty
                    && viewModel.unavailableSubtitleTracks.isEmpty {
                    ContentUnavailableView(
                        "No hay subtítulos disponibles",
                        systemImage: "captions.bubble",
                        description: Text("Este vídeo no incluye pistas de subtítulos.")
                    )
                    .listRowBackground(Color.clear)
                }

                ForEach(viewModel.availableSubtitleTracks) { track in
                    Button {
                        onSelect(track)
                        dismiss()
                    } label: {
                        HStack {
                            VStack(alignment: .leading) {
                                Text(track.name)
                                Text(subtitleDetail(track))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if track.id == viewModel.selectedSubtitleTrackIndex {
                                Image(systemName: "checkmark").foregroundStyle(MareaTheme.Colors.accent)
                            }
                        }
                    }
                }

                if !viewModel.unavailableSubtitleTracks.isEmpty {
                    Section {
                        Text("Estas pistas no están en el stream servido. Toca para cargarlas.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } header: {
                        Text("Más subtítulos")
                    }
                    ForEach(viewModel.unavailableSubtitleTracks) { track in
                        Button {
                            Task {
                                switch track.reason {
                                case .downloadFailed:
                                    await viewModel.retrySubtitleDownload(serverIndex: track.id)
                                case .bitmapRequiresTranscode:
                                    await viewModel.switchSubtitleBurnIn(serverIndex: track.id)
                                }
                            }
                        } label: {
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(track.name)
                                    if let lang = track.languageName {
                                        Text(lang).font(.caption).foregroundStyle(.secondary)
                                    }
                                    Text(track.reason == .bitmapRequiresTranscode
                                        ? "\((track.codec ?? "IMG")) · requiere transcodificar"
                                        : "Descarga fallida · toca para reintentar")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                if track.id == viewModel.burnedInSubtitleServerIndex {
                                    Image(systemName: "checkmark").foregroundStyle(MareaTheme.Colors.accent)
                                } else {
                                    Image(systemName: track.reason == .bitmapRequiresTranscode
                                        ? "film.stack"
                                        : "arrow.clockwise")
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }

                Button {
                    showSearch = true
                } label: {
                    Label("Buscar subtítulos…", systemImage: "magnifyingglass")
                }
            }
            .navigationTitle("Subtítulos")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancelar") { dismiss() }
                }
            }
        }
        .sheet(isPresented: $showSearch) {
            RemoteSubtitleSearchSheet(viewModel: viewModel)
        }
    }

    private func subtitleDetail(_ track: SubtitleTrack) -> String {
        var details: [String] = []
        if let language = track.languageName ?? track.language, !language.isEmpty {
            details.append(language)
        }
        details.append(track.isExternal ? "Externo" : "Integrado")
        if track.isForced { details.append("Forzados") }
        if track.isHearingImpaired { details.append("SDH") }
        return details.joined(separator: " · ")
    }
}

private struct RemoteSubtitleSearchSheet: View {
    @Bindable var viewModel: PlayerViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        TextField("Idioma (es, en…)", text: $viewModel.remoteSubtitleLanguage)
                            .noAutoCaps()
                            .disableAutocorrection(true)
                            .submitLabel(.search)
                            .onSubmit { Task { await viewModel.searchRemoteSubtitles() } }
                        if viewModel.isSearchingRemoteSubs {
                            ProgressView()
                        } else {
                            Button("Buscar") {
                                Task { await viewModel.searchRemoteSubtitles() }
                            }
                            .disabled(viewModel.remoteSubtitleLanguage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                    }
                    Text("Busca en los proveedores del servidor y en los que has añadido en Ajustes → Proveedores de subtítulos.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if let error = viewModel.remoteSubtitleError {
                    Section {
                        Label(error, systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    }
                }

                Section {
                    if viewModel.remoteSubtitleResults.isEmpty {
                        if viewModel.remoteSubsSearched && viewModel.remoteSubtitleError == nil {
                            Text("Sin resultados para ese idioma.")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        } else if !viewModel.remoteSubsSearched {
                            Text("Busca por idioma y toca un resultado para descargarlo sin detener la reproducción.")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        ForEach(viewModel.remoteSubtitleResults) { result in
                            Button {
                                Task {
                                    await viewModel.downloadAndSelectRemoteSubtitle(result)
                                    if viewModel.remoteSubtitleError == nil {
                                        // Track auto-selected: close search + picker.
                                        viewModel.showSubtitlePicker = false
                                        dismiss()
                                    }
                                }
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(result.displayName)
                                        if let count = result.downloadCount {
                                            Text("\(count) descargas")
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                    Spacer()
                                    if viewModel.downloadingRemoteSubtitleId == result.id {
                                        ProgressView()
                                    } else if result.isHashMatch == true {
                                        Image(systemName: "checkmark.seal.fill")
                                            .foregroundStyle(MareaTheme.Colors.accent)
                                    }
                                }
                            }
                            .disabled(viewModel.downloadingRemoteSubtitleId != nil)
                        }
                    }
                }
            }
            .navigationTitle("Buscar subtítulos")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cerrar") { dismiss() }
                }
            }
        }
        .onAppear {
            if viewModel.remoteSubtitleLanguage.isEmpty {
                viewModel.remoteSubtitleLanguage = viewModel.defaultRemoteSubtitleLanguage()
            }
        }
    }
}

private struct SpeedPickerSheet: View {
    let currentRate: Float
    let onSelect: (Float) -> Void
    @Environment(\.dismiss) private var dismiss

    private let speeds: [(label: String, rate: Float)] = [
        ("0.5x", 0.5),
        ("0.75x", 0.75),
        ("Normal", 1.0),
        ("1.25x", 1.25),
        ("1.5x", 1.5),
        ("2x", 2.0),
    ]

    var body: some View {
        NavigationStack {
            List(speeds, id: \.rate) { speed in
                Button {
                    onSelect(speed.rate)
                    dismiss()
                } label: {
                    HStack {
                        Text(speed.label)
                        Spacer()
                        if speed.rate == currentRate {
                            Image(systemName: "checkmark").foregroundStyle(MareaTheme.Colors.accent)
                        }
                    }
                }
            }
            .navigationTitle("Velocidad")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancelar") { dismiss() }
                }
            }
        }
    }
}

private struct QualityPickerSheet: View {
    let current: StreamQuality
    let onSelect: (StreamQuality) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List(StreamQuality.allCases) { quality in
                Button {
                    onSelect(quality)
                    dismiss()
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(quality.label)
                            Text(quality.detail)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if quality == current {
                            Image(systemName: "checkmark").foregroundStyle(MareaTheme.Colors.accent)
                        }
                    }
                }
            }
            .navigationTitle("Calidad")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancelar") { dismiss() }
                }
            }
        }
    }
}

/// Disable autocapitalization where the API exists (iOS/tvOS only —
/// macOS TextField has no such modifier and the shared player code builds
/// for all platforms).
private extension View {
    @ViewBuilder
    func noAutoCaps() -> some View {
        #if os(iOS) || os(tvOS) || os(visionOS)
        self.textInputAutocapitalization(.never)
        #else
        self
        #endif
    }
}

// MARK: - macOS Floating Close Button Window
#if os(macOS)
/// A SwiftUI-friendly wrapper that manages a floating NSPanel for the close button.
/// After toggleFullScreen, SwiftUI overlay buttons lose hit testing. This bypasses
/// the issue by placing the close button in its own window above the player.
private struct CloseButtonWindowRepresentable: NSViewRepresentable {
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
