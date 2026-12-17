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

// MARK: - Playback Settings Sheet

struct PlaybackSettingsSheet: View {
    @Bindable var viewModel: PlayerViewModel
    @Environment(\.dismiss) private var dismiss
    @AppStorage(SeekSettings.Key.forward) private var forwardSeconds = SeekSettings.defaultForwardSeconds
    @AppStorage(SeekSettings.Key.backward) private var backwardSeconds = SeekSettings.defaultBackwardSeconds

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

struct AudioPickerSheet: View {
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

struct SubtitlePickerSheet: View {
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

struct SpeedPickerSheet: View {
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

struct QualityPickerSheet: View {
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
