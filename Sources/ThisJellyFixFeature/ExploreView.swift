import SwiftUI
import ThisJellyFixCore

/// Explorar: the library's own areas (movies, series, …) in one browsable
/// grid, plus the download queue when a *Arr service is configured.
///
/// It is a content destination, never a Settings one. Works on every target:
/// the chip filters the grid instead of pushing an iOS-only page.
struct ExploreView: View {
    let libraryModel: LibraryModel
    let serverURL: URL
    let token: String
    let userId: String

    @Environment(DiscoveryModel.self) private var discovery: DiscoveryModel?
    @State private var selectedChipId: String?
    @State private var showingDownloads = false

    private var chips: [CategoryChip] { libraryModel.categoryChips }

    private var gridColumns: [GridItem] {
        #if os(macOS)
        [GridItem(.adaptive(minimum: 180, maximum: 240), spacing: 20, alignment: .top)]
        #else
        [GridItem(.adaptive(minimum: 120, maximum: 180), spacing: 14, alignment: .top)]
        #endif
    }

    /// Unique, card-worthy items (movies/series) matching the selected chip.
    private var items: [JellyfinMediaItem] {
        let all = libraryModel.allItems.filter { $0.type == "Movie" || $0.type == "Series" }
        guard let chip = chips.first(where: { $0.id == selectedChipId }),
              let includeTypes = chip.includeTypes
        else { return all }
        let allowed = Set(includeTypes.split(separator: ",").map(String.init))
        return all.filter { allowed.contains($0.type) }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if !chips.isEmpty {
                        chipBar
                    }

                    if items.isEmpty {
                        emptyState
                    } else {
                        grid
                    }

                    #if os(iOS) || os(macOS)
                    if discovery?.hasDownloadService == true {
                        requestsRow
                    }
                    #endif
                }
                .padding(.vertical, 16)
            }
            .background(MareaTheme.Colors.background)
            .navigationTitle("Explorar")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .navigationDestination(for: JellyfinMediaItem.self) { item in
                DetailView(
                    item: item,
                    serverURL: serverURL,
                    token: token,
                    userId: userId
                )
            }
            .sheet(isPresented: $showingDownloads) {
                #if os(iOS) || os(macOS)
                DownloadsView()
                #endif
            }
        }
    }

    private var chipBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: MareaTheme.Spacing.sm) {
                Button {
                    selectedChipId = nil
                } label: {
                    ChipView(title: "Todo", isSelected: selectedChipId == nil)
                }
                .buttonStyle(.plain)

                ForEach(chips) { chip in
                    Button {
                        selectedChipId = selectedChipId == chip.id ? nil : chip.id
                    } label: {
                        ChipView(title: chip.title, isSelected: selectedChipId == chip.id)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, MareaTheme.Spacing.xl)
        }
    }

    private var grid: some View {
        LazyVGrid(
            columns: gridColumns,
            spacing: 20
        ) {
            ForEach(items) { item in
                NavigationLink(value: item) {
                    MediaCardView(
                        item: item,
                        imageURL: libraryModel.imageURL(for: item),
                        flexibleWidth: true,
                        revealWithRow: false
                    )
                }
                .buttonStyle(PressableCardStyle())
            }
        }
        .padding(.horizontal, MareaTheme.Spacing.xl)
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "square.grid.2x2")
                .font(.system(size: 46))
                .foregroundStyle(MareaTheme.Colors.accent.opacity(0.6))
            Text("Nada en esta categoría")
                .font(.headline)
            Text("Prueba otra biblioteca o vuelve a Inicio.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 60)
    }

    private var requestsRow: some View {
        Button {
            showingDownloads = true
        } label: {
            HStack(spacing: 14) {
                Image(systemName: "arrow.down.circle")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(MareaTheme.Colors.accentText)
                    .frame(width: 36, height: 36)
                    .background(
                        MareaTheme.Colors.accent.opacity(0.12),
                        in: RoundedRectangle(cornerRadius: 10)
                    )
                VStack(alignment: .leading, spacing: 2) {
                    Text("Solicitudes y descargas")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text("Cola de Radarr/Sonarr")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.caption.bold())
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .background(MareaTheme.Colors.overlayFill, in: RoundedRectangle(cornerRadius: 16))
            .overlay(
                RoundedRectangle(cornerRadius: 16)
                    .strokeBorder(MareaTheme.Colors.borderGlow, lineWidth: 0.5)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, MareaTheme.Spacing.xl)
    }
}
