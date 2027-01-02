#if os(iOS)
import SwiftUI

/// What you've watched and what you've downloaded: one or the other, or unfolded, once there's
/// something in each, a page of both.
struct LibraryView: View {
    nonisolated enum Pane: String, CaseIterable, Identifiable, Sendable {
        case history = "History", downloads = "Downloads"
        var id: String { rawValue }
    }

    @SceneStorage("librarySection") private var section: Pane = .history
    @Environment(\.screenShape) private var shape
    @Environment(HistoryStore.self) private var history
    @Environment(DownloadStore.self) private var downloads

    var body: some View {
        Group {
            if shape.isSpread, !history.entries.isEmpty, !downloads.items.isEmpty {
                Spread {
                    HistoryView(isHalf: true)
                } trailing: {
                    VStack(spacing: 0) {
                        HStack(alignment: .firstTextBaseline) {
                            PageHeading(title: "Downloads")
                            Spacer()
                            Text(ByteCountFormatter.string(fromByteCount: downloads.totalBytes, countStyle: .file))
                                .font(.subheadline.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        .padding(.trailing, RowFit.margin)
                        .padding(.vertical, 4)
                        DownloadsView(isHalf: true)
                    }
                }
            } else {
                Group {
                    switch section {
                    case .history: HistoryView()
                    case .downloads: DownloadsView()
                    }
                }
                .safeAreaBar(edge: .top, spacing: 0) { // (what goes by under it fades)
                    if shape.hasSideBar {
                        picker
                            .frame(maxWidth: shape.isSpread ? 415 : .infinity)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, RowFit.margin)
                            .padding(.top, 6)
                            .padding(.bottom, 8)
                    }
                }
            }
        }
        .pageTitle("Library")
        .toolbar {
            // (the bar along the top, where there is one, has room for it)
            if !shape.hasSideBar { ToolbarItem(placement: .principal) { picker.frame(width: 260) } }
        }
    }

    private var picker: some View {
        Picker("Library", selection: $section) {
            ForEach(Pane.allCases) { Text($0.rawValue).tag($0) }
        }
        .pickerStyle(.segmented)
    }
}

/// Downloaded episodes, grouped by show. Tap one to play it offline; swipe to remove.
struct DownloadsView: View {
    /// On one of two pages: the hinge is margin enough.
    var isHalf = false
    @Environment(DownloadStore.self) private var downloads
    @Environment(HistoryStore.self) private var history
    /// The window's player (see `hostsPlayer`); without one, this view presents its own.
    @Environment(PlayerPresenter.self) private var presenter: PlayerPresenter?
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
                                    .listRowInsets(insets)
                                    .listRowSeparator(item.id == show.items.last?.id ? .hidden : .automatic, edges: .bottom)
                                    .listRowSeparator(.hidden, edges: .top)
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
                                        .foregroundStyle(Color.primary) // (`.primary` is a header's own grey here)
                                        .lineLimit(1)
                                    Spacer(minLength: 0)
                                }
                            }
                            .buttonStyle(PressedStyle())
                            .textCase(nil)
                            .listRowInsets(insets)
                        }
                    }
                }
                .listStyle(.plain)
            }
        }
        .fullScreenCover(item: $playerRequest) { request in
            PlayerScreen(request: request, history: history)
        }
    }

    private var insets: EdgeInsets { EdgeInsets(top: 8, leading: isHalf ? 0 : RowFit.margin, bottom: 8, trailing: RowFit.margin) }

    /// Plays from the downloads of that show in the same audio, so next/previous stay offline.
    private func play(_ item: DownloadItem, in items: [DownloadItem]) {
        guard item.state == .finished else { return }
        let playable = items.filter { $0.state == .finished && $0.mode == item.mode }
        guard let index = playable.firstIndex(of: item) else { return }
        let request = PlayerRequest(anime: item.anime, episodes: playable.map(\.episode), startIndex: index, mode: item.mode)
        if let presenter { presenter.request = request } else { playerRequest = request }
    }
}

private struct DownloadRow: View {
    let item: DownloadItem
    let play: () -> Void
    @Environment(DownloadStore.self) private var downloads

    var body: some View {
        HStack(spacing: 12) {
            Button(action: play) {
                HStack(spacing: 12) {
                    EpisodeStill(episode: item.episode, fallback: item.anime.poster)
                        .frame(width: 88, height: 49.5)
                        .clipShape(.rect(cornerRadius: 8, style: .continuous))
                        .modifier(ArtEdge(cornerRadius: 8))
                        .opacity(item.state == .finished ? 1 : 0.6)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.episode.title.map { "\(item.episode.number). \($0)" } ?? "Episode \(item.episode.number)")
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                        detail
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(.rect)
            }
            .buttonStyle(PressedStyle())
            .disabled(item.state != .finished)
            trailing
        }
    }

    @ViewBuilder
    private var detail: some View {
        switch item.state {
        case .finished:
            caption([item.mode.label, ByteCountFormatter.string(fromByteCount: item.bytes, countStyle: .file), item.source.name]
                .joined(separator: " · "))
        case .downloading:
            ProgressView(value: downloads.progress(of: item))
                .progressViewStyle(.linear)
                .frame(maxWidth: 260)
            caption(downloadingLine)
        case .queued:
            caption(downloads.place(of: item).map { $0 == 1 ? "Up next" : "Waiting: \($0) in line" } ?? "Waiting")
        case .paused:
            ProgressView(value: downloads.progress(of: item))
                .progressViewStyle(.linear)
                .frame(maxWidth: 260)
                .tint(.secondary)
            caption("Paused at \(Int(downloads.progress(of: item) * 100))%")
        case .failed:
            Text(item.message ?? "Download failed.")
                .font(.caption)
                .foregroundStyle(.orange)
                .lineLimit(2)
        }
    }

    private func caption(_ text: String) -> some View {
        Text(text)
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
            .lineLimit(2)
    }

    /// "34% · 120 MB of about 350 MB · 2.4 MB/s · 3 min left", or what it's waiting for.
    private var downloadingLine: String {
        let percent = "\(Int(downloads.progress(of: item) * 100))%"
        guard let live = downloads.liveDetail[item.id] else { return percent }
        if let status = live.status { return live.bytes > 0 ? "\(percent) · \(status)" : status }
        var parts = [percent]
        let size = { (bytes: Int64) in ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }
        if live.bytes > 0 {
            parts.append(live.total.map { "\(size(live.bytes)) of about \(size($0))" } ?? size(live.bytes))
        }
        if let rate = live.rate, rate > 0 {
            parts.append("\(size(Int64(rate)))/s")
            if let total = live.total, total > live.bytes {
                parts.append(DownloadTime.left(Double(total - live.bytes) / rate))
            }
        }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder
    private var trailing: some View {
        switch item.state {
        case .finished:
            Image(systemName: "play.circle.fill")
                .font(.title2)
                .foregroundStyle(.tint)
                .onTapGesture(perform: play)
        case .queued, .downloading:
            Button("Pause", systemImage: "pause.circle") {
                downloads.pause(item.id)
            }
            .labelStyle(.iconOnly)
            .font(.title3)
            .buttonStyle(.borderless)
        case .paused:
            Button("Resume", systemImage: "arrow.down.circle") {
                downloads.resume(item.id)
            }
            .labelStyle(.iconOnly)
            .font(.title3)
            .buttonStyle(.borderless)
        case .failed:
            // carries on from what it had
            Button("Retry", systemImage: "arrow.clockwise") {
                downloads.download(item.episode, of: item.anime, mode: item.mode)
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
        }
    }
}
#endif
