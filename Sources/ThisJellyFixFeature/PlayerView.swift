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
    @AppStorage(SubtitleSizeSettings.Key.relativeSize)
    private var subtitleSizeRaw: Double = SubtitleSizeSettings.defaultRelativeSize.rawValue
    /// Seek step preferences — persisted and live-reloaded while playing.
    @AppStorage(SeekSettings.Key.forward) private var seekForwardRaw = SeekSettings.defaultForwardSeconds
    @AppStorage(SeekSettings.Key.backward) private var seekBackwardRaw = SeekSettings.defaultBackwardSeconds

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
                        onPlayNow: { viewModel.playNextNow() }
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
