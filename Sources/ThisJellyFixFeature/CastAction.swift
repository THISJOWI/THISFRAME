#if os(iOS)
import SwiftUI
import ThisJellyFixCore
import ThisJellyFixCast

/// Casting entry points shared by the detail screens.
///
/// `CastMenuItem` is the full flow: with a receiver already connected the
/// item is emitted immediately; otherwise the device picker opens and the
/// item is sent as soon as the session connects. Casting always resolves the
/// stream through the Jellyfin server, so it behaves the same for content
/// already in the library and for downloads that were imported into it.
struct CastMenuItem: View {
    let itemId: String
    var mediaSourceId: String? = nil
    let title: String
    var subtitle: String? = nil
    var artworkURL: URL? = nil
    var startTime: Double? = nil
    let userId: String
    let serverURL: URL
    let token: String
    /// Toolbar presentation: just the Cast glyph, no title.
    var compact: Bool = false

    @ObservedObject private var cast = CastController.shared
    @State private var showPicker = false
    @State private var errorMessage: String?

    var body: some View {
        Button {
            if cast.isConnected {
                Task { await emit() }
            } else {
                showPicker = true
            }
        } label: {
            if compact {
                CastIcon()
                    .foregroundStyle(MareaTheme.Colors.crimsonFrame)
                    .frame(width: 24, height: 18)
                    .frame(width: 34, height: 34)
            } else {
                Label {
                    Text("Transmitir")
                } icon: {
                    CastIcon().frame(width: 18, height: 14)
                }
            }
        }
        .sheet(isPresented: $showPicker) {
            CastDevicePickerSheet()
                .onChange(of: cast.isConnected) { _, connected in
                    guard connected else { return }
                    showPicker = false
                    Task { await emit() }
                }
        }
        .alert("No se pudo transmitir", isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private func emit() async {
        do {
            try await cast.cast(
                itemId: itemId,
                mediaSourceId: mediaSourceId,
                userId: userId,
                serverURL: serverURL,
                token: token,
                title: title,
                subtitle: subtitle,
                artworkURL: artworkURL,
                startTime: startTime
            )
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

/// Device switcher only (connect/disconnect) for screens with nothing
/// playable yet, e.g. a catalogue item that is not in Jellyfin.
struct CastDeviceMenuButton: View {
    @ObservedObject private var cast = CastController.shared
    @State private var showPicker = false

    var body: some View {
        Button {
            showPicker = true
        } label: {
            Label {
                Text(cast.isConnected ? "Transmitir: conectado" : "Transmitir")
            } icon: {
                CastIcon().frame(width: 18, height: 14)
            }
        }
        .sheet(isPresented: $showPicker) {
            CastDevicePickerSheet()
        }
    }
}
#endif
