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

/// Full-screen controls, laid out like the reference player:
/// top-left close + title/subtitle, top-right icon cluster (including the
/// persistent AirPlay picker), centered transport with previous/next
/// episode, and a full-width scrubber with segment ticks plus a
/// "Termina a las HH:mm" estimate.
// MARK: - Subtitle menu

/// Contents of the subtitle menu, shared by the quick controls and the
/// playback settings panel so subtitles behave exactly like audio: a list of
/// tracks with a checkmark, plus the full manager only when needed.
struct SubtitleTrackMenuContent: View {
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

struct ControlsOverlay: View {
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

                Menu {
                    // Single settings surface: the standalone slider button
                    // duplicated what this menu already offered.
                    Button {
                        onShowSettings()
                    } label: {
                        Label("Ajustes de reproducción", systemImage: "slider.horizontal.3")
                    }
                    Divider()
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

struct SeekHUD: View {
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

struct SeekIndicator: Equatable {
    let seconds: Double
    let isForward: Bool
}
