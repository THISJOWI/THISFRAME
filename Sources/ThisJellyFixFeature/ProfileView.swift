import SwiftUI
import ThisJellyFixCore

/// Cuenta — the single account and preferences destination.
///
/// This is a thin adapter: the tab/sidebar entry and the avatar sheet both
/// render the SAME `ProfileSettingsView`, so "Perfil", "Configuración del
/// perfil" and "Ajustes" can never diverge again. `showsDoneButton` is false
/// here because a tab destination has nothing to dismiss.
struct ProfileView: View {
    let userName: String
    let onLogout: () -> Void
    var serverURL: URL? = nil
    var token: String? = nil
    var userId: String? = nil

    var body: some View {
        ProfileSettingsView(
            userName: userName,
            onLogout: onLogout,
            serverURL: serverURL,
            token: token,
            userId: userId,
            showsDoneButton: false
        )
    }
}
