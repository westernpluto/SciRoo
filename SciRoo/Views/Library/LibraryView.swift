import SwiftUI

/// What you've watched and what you've downloaded, and the settings (a gear, not a tab of their
/// own: they're seldom opened).
struct LibraryView: View {
    nonisolated enum Pane: String, CaseIterable, Identifiable, Sendable {
        case history = "History", downloads = "Downloads"
        var id: String { rawValue }
    }

    @SceneStorage("librarySection") private var section: Pane = .history
    @State private var showsSettings = false

    var body: some View {
        Group {
            switch section {
            case .history: HistoryView()
            case .downloads: DownloadsView()
            }
        }
        .navigationTitle("Library")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Settings", systemImage: "gearshape") { showsSettings = true }
                    .accessibilityIdentifier("library.settings")
            }
        }
        .sheet(isPresented: $showsSettings) { SettingsView() }
        .safeAreaInset(edge: .top, spacing: 0) {
            Picker("Library", selection: $section) {
                ForEach(Pane.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 360)
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
        }
    }
}

/// Downloaded episodes, grouped by show. Tap one to play it offline; swipe to remove.
struct DownloadsView: View {
    @Environment(DownloadStore.self) private var downloads
    @Environment(HistoryStore.self) private var history
    @State private var playerRequest: PlayerRequest?

    var body: some View {
        Group {
            if downloads.items.isEmpty {
                ContentUnavailableView("No Downloads", systemImage: "arrow.down.circle",
                                       description: Text("Long-press an episode, or use ⋯ on a show, to keep it for watching offline."))
            } else {
                List {
                    ForEach(downloads.shows) { show in
                        Section {
                            ForEach(show.items) { item in
                                DownloadRow(item: item) { play(item, in: show.items) }
                                    .swipeActions {
                                        Button("Remove", systemImage: "trash", role: .destructive) {
                                            downloads.remove(item.id)
                                        }
                                    }
                            }
                        } header: {
                            NavigationLink(value: BrowseRoute.anime(show.anime)) {
                                HStack(spacing: 10) {
                                    PosterImage(anime: show.anime, cornerRadius: 6)
                                        .frame(width: 30, height: 45)
                                    Text(show.anime.title)
                                        .font(.headline)
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                    Spacer(minLength: 0)
                                }
                            }
                            .buttonStyle(.plain)
                            .textCase(nil)
                        }
                    }
                }
                .listStyle(.insetGrouped)
            }
        }
        .fullScreenCover(item: $playerRequest) { request in
            PlayerScreen(request: request, history: history)
        }
    }

    /// Plays from the downloads of that show in the same audio, so next/previous stay offline.
    private func play(_ item: DownloadItem, in items: [DownloadItem]) {
        guard item.state == .finished else { return }
        let playable = items.filter { $0.state == .finished && $0.mode == item.mode }
        guard let index = playable.firstIndex(of: item) else { return }
        playerRequest = PlayerRequest(anime: item.anime, episodes: playable.map(\.episode), startIndex: index, mode: item.mode)
    }
}

private struct DownloadRow: View {
    let item: DownloadItem
    let play: () -> Void
    @Environment(DownloadStore.self) private var downloads

    var body: some View {
        Button(action: play) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Episode \(item.episode.number)")
                        .font(.body.weight(.medium))
                    detail
                }
                Spacer(minLength: 0)
                trailing
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(item.state != .finished && item.state != .failed)
    }

    @ViewBuilder
    private var detail: some View {
        switch item.state {
        case .finished:
            Text([item.mode.label, ByteCountFormatter.string(fromByteCount: item.bytes, countStyle: .file), item.source.name]
                .joined(separator: " · "))
                .font(.caption)
                .foregroundStyle(.secondary)
        case .queued, .downloading:
            ProgressView(value: DownloadStore.shared.progress(of: item))
                .progressViewStyle(.linear)
                .frame(maxWidth: 220)
        case .failed:
            Text(item.message ?? "Download failed.")
                .font(.caption)
                .foregroundStyle(.orange)
                .lineLimit(2)
        }
    }

    @ViewBuilder
    private var trailing: some View {
        switch item.state {
        case .finished:
            Image(systemName: "play.circle.fill")
                .font(.title2)
                .foregroundStyle(.tint)
        case .queued, .downloading:
            Text("\(Int(DownloadStore.shared.progress(of: item) * 100))%")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
        case .failed:
            Button("Retry", systemImage: "arrow.clockwise") {
                downloads.download(item.episode, of: item.anime, mode: item.mode)
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
        }
    }
}
