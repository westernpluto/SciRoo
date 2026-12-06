import SwiftUI

struct HistoryView: View {
    @Environment(HistoryStore.self) private var history
    @State private var selection: Anime?
    @State private var confirmClear = false

    var body: some View {
        NavigationSplitView {
            Group {
                if history.entries.isEmpty {
                    ContentUnavailableView("No History Yet", systemImage: "clock.arrow.circlepath",
                                           description: Text("Shows you watch appear here so you can pick up where you left off."))
                } else {
                    List(selection: $selection) {
                        ForEach(history.recent) { entry in
                            NavigationLink(value: entry.anime) {
                                HistoryRow(entry: entry,
                                           progress: history.progress(for: entry.anime,
                                                                      episode: Episode(id: "", number: entry.lastEpisode)))
                            }
                            .swipeActions {
                                Button("Remove", systemImage: "trash", role: .destructive) {
                                    remove(entry.anime)
                                }
                            }
                            .contextMenu {
                                OpenInNewWindowButton(anime: entry.anime)
                                Button("Remove from History", systemImage: "trash", role: .destructive) {
                                    remove(entry.anime)
                                }
                            }
                        }
                    }
                }
            }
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
                Button("Clear History", role: .destructive) {
                    selection = nil
                    history.clear()
                }
            } message: {
                Text("Resume positions are removed too.")
            }
        } detail: {
            if let selection {
                AnimeDetailView(anime: selection)
                    .id(selection.id)
            } else {
                ContentUnavailableView("Continue Watching", systemImage: "play.square.stack",
                                       description: Text("Choose a show to see its episodes."))
            }
        }
    }

    private func remove(_ anime: Anime) {
        if selection?.id == anime.id { selection = nil }
        history.remove(anime)
    }
}

private struct HistoryRow: View {
    let entry: HistoryEntry
    let progress: EpisodeProgress?

    var body: some View {
        HStack(spacing: 12) {
            PosterImage(anime: entry.anime, cornerRadius: 8)
                .frame(width: 44, height: 62)
            VStack(alignment: .leading, spacing: 4) {
                Text(entry.anime.title)
                    .font(.body.weight(.medium))
                    .lineLimit(2)
                HStack(spacing: 6) {
                    Text("Episode \(entry.lastEpisode) · \(entry.mode.label) · \(entry.anime.sources.map(\.name).joined(separator: " + "))")
                    Text("·")
                    Text(entry.updated, format: .relative(presentation: .named))
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                if let progress, progress.fraction > 0.02, !progress.isFinished {
                    ProgressView(value: progress.fraction)
                        .progressViewStyle(.linear)
                        .frame(maxWidth: 180)
                        .accessibilityLabel("\(Int(progress.fraction * 100)) percent watched")
                }
            }
        }
        .padding(.vertical, 2)
    }
}
