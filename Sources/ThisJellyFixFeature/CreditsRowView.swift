import SwiftUI
import ThisJellyFixCore

/// Horizontal cast strip shared by the library and catalogue detail screens.
///
/// The same row renders Jellyfin people (actors, seiyus, producers…) and TMDB
/// credits, so a title shows its cast whether it is in the library or only in
/// the catalogue.
struct CreditsRowView: View {
    let title: String
    let people: [CreditPerson]

    var body: some View {
        if !people.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text(title)
                    .font(.title3.bold())

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 14) {
                        ForEach(people) { person in
                            card(person)
                        }
                    }
                }
            }
        }
    }

    private func card(_ person: CreditPerson) -> some View {
        VStack(spacing: 6) {
            MareaImageView(
                url: person.imageURL,
                placeholder: String(person.name.prefix(1)).uppercased(),
                width: 64,
                height: 64
            )
            .clipShape(Circle())
            .overlay(
                Circle().strokeBorder(MareaTheme.Colors.borderGlow, lineWidth: 0.5)
            )

            Text(person.name)
                .font(.caption.weight(.semibold))
                .lineLimit(2)
                .multilineTextAlignment(.center)

            if let role = person.role, !role.isEmpty {
                Text(role)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .frame(width: 82)
    }
}
