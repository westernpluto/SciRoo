import SwiftUI

/// What you've watched, most recent first, as posters with your progress on them. The grid
/// takes the width it's given and keeps clear of the hinge in book pose.
struct HistoryView: View {
    @Environment(HistoryStore.self) private var history
    @State private var confirmClear = false
    @State private var geometry = FoldGeometry()

    var body: some View {
        content
            .navigationTitle("History")
            .toolbar {
                ToolbarOverflowMenu {
                    Button("Clear History", systemImage: "trash", role: .destructive) {
                        confirmClear = true
                    }
                    .disabled(history.entries.isEmpty)
                }
            }
            .confirmationDialog("Clear all watch history?", isPresented: $confirmClear, titleVisibility: .visible) {
                Button("Clear History", role: .destructive) { history.clear() }
            } message: {
                Text("Resume positions are removed too.")
            }
    }

    @ViewBuilder
    private var content: some View {
        if history.entries.isEmpty {
            ContentUnavailableView("Nothing Yet", systemImage: "clock.arrow.circlepath",
                                   description: Text("Shows you watch appear here, ready to pick up where you left off."))
        } else {
            let layout = FoldGridLayout.make(for: geometry, minCellWidth: 112, spacing: 14, margin: 20, maxColumns: 8)
            ScrollView {
                LazyVGrid(columns: layout.columns, alignment: .leading, spacing: 20) {
                    ForEach(history.recent) { entry in
                        NavigationLink(value: BrowseRoute.anime(entry.anime)) {
                            ContinueCard(entry: entry,
                                         progress: history.progress(for: entry.anime,
                                                                    episode: Episode(id: "", number: entry.lastEpisode)))
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            OpenInNewWindowButton(anime: entry.anime)
                            Button("Remove", systemImage: "minus.circle", role: .destructive) {
                                history.remove(entry.anime)
                            }
                        }
                    }
                }
                .padding(.leading, layout.leadingInset)
                .padding(.trailing, layout.trailingInset)
                .padding(.vertical, 8)
            }
            .onGeometryChange(for: FoldGeometry.self) { FoldGeometry.read($0) } action: { geometry = $0 }
        }
    }
}
