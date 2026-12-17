import SwiftUI
import ThisJellyFixCore

/// Home header profile button: the avatar alone, no capsule chrome.
///
/// Downloads live in Explorar, so the hero only carries the account entry.
/// The avatar is deliberately a little larger than the old pill icon so it
/// stays an easy target on top of the artwork.
struct HomeActionPill: View {
    var userName: String = ""
    var serverURL: URL? = nil
    var token: String? = nil
    var userId: String? = nil
    var onLogout: () -> Void = {}

    @State private var showProfile = false

    private var avatarURL: URL? {
        guard let serverURL, let userId, let token, !token.isEmpty else { return nil }
        return serverURL
            .appendingPathComponent("Users/\(userId)/Images/Primary")
            .appending(queryItems: [URLQueryItem(name: "api_key", value: token)])
    }

    var body: some View {
        Button {
            showProfile = true
        } label: {
            ZStack {
                Circle()
                    .fill(MareaTheme.Colors.accent.opacity(0.2))
                    .frame(width: 38, height: 38)
                AsyncImage(url: avatarURL) { phase in
                    switch phase {
                    case .success(let image):
                        image
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                    default:
                        if !userName.isEmpty {
                            Text(String(userName.prefix(1)).uppercased())
                                .font(.subheadline.bold())
                                .foregroundStyle(MareaTheme.Colors.accentText)
                        } else {
                            Image(systemName: "person.fill")
                                .font(.system(size: 17))
                                .foregroundStyle(MareaTheme.Colors.accent)
                        }
                    }
                }
                .frame(width: 38, height: 38)
                .clipShape(Circle())
            }
            .frame(width: 44, height: 44)
            .overlay(Circle().strokeBorder(.white.opacity(0.35), lineWidth: 1))
            .shadow(color: .black.opacity(0.35), radius: 6, y: 2)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Perfil de \(userName)")
        .sheet(isPresented: $showProfile) {
            ProfileSettingsView(
                userName: userName,
                onLogout: onLogout,
                serverURL: serverURL,
                token: token,
                userId: userId
            )
            // macOS sheets open at their content size: give the account
            // settings a full-window canvas instead of a cramped panel.
            #if os(macOS)
            .frame(minWidth: 780, idealWidth: 900, minHeight: 620, idealHeight: 760)
            #endif
        }
    }
}
