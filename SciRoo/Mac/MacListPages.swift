#if os(macOS)
import SwiftUI

/// A list's posters, as many across as the window has room for.
struct MacPosterPage: View {
    let title: String
    var detail: String?
    let items: [BrowseItem]
    let isLoading: Bool
    let isLoadingMore: Bool
    /// The next page didn't come.
    let hasFailed: Bool
    let onLast: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                MacPageTitle(title: title, detail: detail)
                if items.isEmpty, isLoading {
                    MacPosterPlaceholders()
                } else {
                    LazyVGrid(columns: MacMetrics.posters, alignment: .leading, spacing: 26) {
                        ForEach(items) { item in
                            MacPoster(item).onAppear { if item.id == items.last?.id { onLast() } }
                        }
                    }
                }
                if hasFailed {
                    Button("Load More", systemImage: "arrow.clockwise", action: onLast).frame(maxWidth: .infinity)
                } else if isLoadingMore {
                    ProgressView().controlSize(.small).frame(maxWidth: .infinity)
                }
            }
            .padding(.horizontal, MacMetrics.margin)
            .padding(.top, 8)
            .padding(.bottom, 32)
        }
    }
}

// MARK: - Search

/// What the sources found, or while there's nothing to show yet, what's going on.
struct MacSearchResults: View {
    let query: String
    let hits: [SeriesHit]
    let pending: [Source]
    let failures: [SourceFailure]
    let caption: (SeriesHit) -> String
    let retry: (Source) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(spacing: 12) {
                    MacPageTitle(title: "“\(query)”", detail: hits.isEmpty ? nil : hits.count == 1 ? "1 result" : "\(hits.count) results")
                    if !pending.isEmpty {
                        ProgressView().controlSize(.small)
                        Text("Searching \(pending.map(\.name).formatted())…").font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                }
                ForEach(failures) { failure in Problem(failure: failure, opensCheck: hits.isEmpty && pending.isEmpty) { retry(failure.source) } }
                if hits.isEmpty, !pending.isEmpty {
                    MacPosterPlaceholders()
                } else {
                    LazyVGrid(columns: MacMetrics.posters, alignment: .leading, spacing: 26) {
                        ForEach(hits) { hit in MacPoster(anime: hit.face, title: hit.title, caption: caption(hit), route: .anime(hit.anime)) }
                    }
                }
            }
            .padding(.horizontal, MacMetrics.margin)
            .padding(.top, 8)
            .padding(.bottom, 32)
        }
    }

    /// One source that didn't answer: a line, over what the others found.
    private struct Problem: View {
        let failure: SourceFailure
        let opensCheck: Bool
        let retry: () -> Void
        @State private var showsCheck = false

        var body: some View {
            let wantsCheck = failure.error == .cloudflare
            HStack(spacing: 10) {
                Image(systemName: wantsCheck ? "checkmark.shield" : "exclamationmark.triangle").foregroundStyle(.secondary)
                Text(wantsCheck ? "\(failure.source.name) wants a quick check" : "\(failure.source.name) didn’t answer").fontWeight(.medium)
                Text(wantsCheck ? "" : failure.error.localizedDescription).foregroundStyle(.secondary).lineLimit(1)
                Spacer(minLength: 0)
                if wantsCheck { Button("Verify…") { showsCheck = true } }
                Button("Try Again", action: retry)
            }
            .font(.system(size: 12))
            .controlSize(.small)
            .padding(.horizontal, 14)
            .frame(height: 40)
            .background(.fill.quaternary, in: .rect(cornerRadius: 10, style: .continuous))
            .sheet(isPresented: $showsCheck) { CloudflareChallengeView(source: failure.source, onSolved: {}) }
            .task(id: failure.error) { if opensCheck, wantsCheck, ChallengeThrottle.claim(failure.source) { showsCheck = true } }
            .onChange(of: ChallengeCenter.shared.solved) { retry() }
        }
    }
}

// MARK: - Library

/// What you've watched, the last first: a click goes on with it.
struct MacHistoryPage: View {
    @Environment(HistoryStore.self) private var history
    @State private var asksToClear = false

    var body: some View {
        Group {
            if history.entries.isEmpty {
                ContentUnavailableView("Nothing Watched Yet", systemImage: "clock",
                                       description: Text("Shows you watch are kept here, ready to go on with."))
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        MacPageTitle(title: "History", detail: history.entries.count == 1 ? "1 show" : "\(history.entries.count) shows")
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 230, maximum: 330), spacing: MacMetrics.gap, alignment: .top)], alignment: .leading, spacing: 26) {
                            ForEach(history.recent) { MacResumeCard(entry: $0) }
                        }
                    }
                    .padding(.horizontal, MacMetrics.margin)
                    .padding(.top, 8)
                    .padding(.bottom, 32)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .navigationTitle("History")
        .toolbar(removing: .title)
        .macBar {
            ToolbarItem(placement: .primaryAction) {
                Button("Clear History…", systemImage: "trash") { asksToClear = true }
                    .help("Clear History")
                    .disabled(history.entries.isEmpty)
            }
        }
        .confirmationDialog("Clear all watch history?", isPresented: $asksToClear) {
            Button("Clear History", role: .destructive) { history.clear() }
        } message: {
            Text("Where you were in each episode goes too. This can’t be undone.")
        }
    }
}

/// Downloads as a table: each show's episodes under its name, and how each is going.
struct MacDownloadsPage: View {
    @Environment(DownloadStore.self) private var downloads
    @Environment(PlayerPresenter.self) private var presenter
    @State private var selection = Set<DownloadItem.ID>()
    @State private var asksToRemove = false

    var body: some View {
        Group {
            if downloads.items.isEmpty {
                ContentUnavailableView("No Downloads", systemImage: "arrow.down.circle",
                                       description: Text("Right-click an episode, or use a show’s download button, to keep it for watching offline."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(alignment: .leading, spacing: 14) {
                    MacPageTitle(title: "Downloads", detail: summary)
                        .padding(.horizontal, MacMetrics.margin)
                        .padding(.top, 8)
                    table
                }
            }
        }
        .navigationTitle("Downloads")
        .toolbar(removing: .title)
        .macBar {
            ToolbarItem(placement: .primaryAction) {
                Button("Remove…", systemImage: "trash") { asksToRemove = true }
                    .help(selection.isEmpty ? "Remove All Downloads" : "Remove the Selected Downloads")
                    .disabled(downloads.items.isEmpty)
            }
        }
        .confirmationDialog(selection.isEmpty ? "Remove all downloads?" : selection.count == 1 ? "Remove this download?" : "Remove \(selection.count) downloads?",
                            isPresented: $asksToRemove) {
            Button("Remove", role: .destructive) {
                if selection.isEmpty { downloads.removeAll() } else { remove(selection) }
            }
        }
    }

    private var summary: String {
        let count = downloads.items.count
        return (count == 1 ? "1 episode" : "\(count) episodes") + "  ·  " + ByteCountFormatter.string(fromByteCount: downloads.totalBytes, countStyle: .file)
    }

    private var table: some View {
        Table(of: DownloadItem.self, selection: $selection) {
            TableColumn("Episode") { item in
                HStack(spacing: 10) {
                    EpisodeStill(episode: item.episode, fallback: item.anime.poster)
                        .frame(width: 64, height: 36)
                        .clipShape(.rect(cornerRadius: 5, style: .continuous))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.episode.title ?? "Episode \(item.episode.number)").lineLimit(1)
                        if item.episode.title != nil { Text("Episode \(item.episode.number)").font(.system(size: 11)).foregroundStyle(.secondary) }
                    }
                }
                .padding(.vertical, 3)
            }
            .width(min: 200, ideal: 340)
            TableColumn("Audio") { Text($0.mode.label).foregroundStyle(.secondary) }.width(56)
            TableColumn("Source") { Text($0.source.name).foregroundStyle(.secondary) }.width(min: 70, ideal: 90, max: 120)
            TableColumn("Size") { item in
                Text(item.bytes > 0 ? ByteCountFormatter.string(fromByteCount: item.bytes, countStyle: .file) : "—").monospacedDigit().foregroundStyle(.secondary)
            }
            .width(min: 64, ideal: 76, max: 100)
            TableColumn("Status") { MacDownloadStatus(item: $0) }.width(min: 190, ideal: 260)
        } rows: {
            ForEach(downloads.shows) { show in
                Section(show.anime.title) { ForEach(show.items) { TableRow($0) } }
            }
        }
        .alternatingRowBackgrounds(.disabled)
        .contextMenu(forSelectionType: DownloadItem.ID.self) { ids in
            let items = ids.compactMap { downloads.items[$0] }
            if items.count == 1, let item = items.first, item.state == .finished { Button("Play", systemImage: "play") { play(item) } }
            if items.contains(where: { $0.state == .queued || $0.state == .downloading }) {
                Button("Pause", systemImage: "pause") { for item in items where item.state == .queued || item.state == .downloading { downloads.pause(item.id) } }
            }
            if items.contains(where: { $0.state == .paused }) {
                Button("Resume", systemImage: "arrow.down.circle") { for item in items where item.state == .paused { downloads.resume(item.id) } }
            }
            if !items.isEmpty { Button("Remove", systemImage: "trash", role: .destructive) { remove(ids) } }
        } primaryAction: { ids in
            if let item = ids.first.flatMap({ downloads.items[$0] }) { play(item) }
        }
        .onDeleteCommand { if !selection.isEmpty { asksToRemove = true } }
    }

    private func remove(_ ids: Set<DownloadItem.ID>) {
        for id in ids { downloads.remove(id) }
        selection.subtract(ids)
    }

    /// From the downloads of that show in the same audio, so next and previous stay offline.
    private func play(_ item: DownloadItem) {
        guard item.state == .finished, let show = downloads.shows.first(where: { $0.anime.id == item.anime.id }) else { return }
        let playable = show.items.filter { $0.state == .finished && $0.mode == item.mode }
        guard let index = playable.firstIndex(of: item) else { return }
        presenter.request = PlayerRequest(anime: item.anime, episodes: playable.map(\.episode), startIndex: index, mode: item.mode)
    }
}

/// How a download's going, and what can be done about it.
private struct MacDownloadStatus: View {
    let item: DownloadItem
    @Environment(DownloadStore.self) private var downloads

    var body: some View {
        HStack(spacing: 8) {
            switch item.state {
            case .finished:
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                Text("Ready to watch").foregroundStyle(.secondary)
            case .queued:
                Image(systemName: "clock").foregroundStyle(.secondary)
                Text(downloads.place(of: item).map { $0 == 1 ? "Up next" : "Waiting, \($0) in line" } ?? "Waiting").foregroundStyle(.secondary)
                Spacer(minLength: 0)
                button("Pause", "pause.fill") { downloads.pause(item.id) }
            case .downloading:
                VStack(alignment: .leading, spacing: 3) {
                    ProgressView(value: downloads.progress(of: item)).controlSize(.small)
                    Text(detail).font(.system(size: 10.5).monospacedDigit()).foregroundStyle(.secondary).lineLimit(1)
                }
                button("Pause", "pause.fill") { downloads.pause(item.id) }
            case .paused:
                Image(systemName: "pause.circle").foregroundStyle(.secondary)
                Text("Paused at \(Int(downloads.progress(of: item) * 100))%").foregroundStyle(.secondary)
                Spacer(minLength: 0)
                button("Resume", "arrow.down") { downloads.resume(item.id) }
            case .failed:
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                Text(item.message ?? "It didn’t download.").foregroundStyle(.secondary).lineLimit(1).help(item.message ?? "")
                Spacer(minLength: 0)
                button("Try Again", "arrow.clockwise") { downloads.download(item.episode, of: item.anime, mode: item.mode) }
            }
        }
    }

    private func button(_ name: String, _ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button(name, systemImage: symbol, action: action)
            .font(.system(size: 11, weight: .bold))
            .buttonStyle(IconButtonStyle(size: 24))
            .help(name)
    }

    private var detail: String {
        let percent = "\(Int(downloads.progress(of: item) * 100))%"
        guard let live = downloads.liveDetail[item.id] else { return percent }
        if let status = live.status { return "\(percent) · \(status)" }
        var parts = [percent]
        if let rate = live.rate, rate > 0 {
            parts.append(ByteCountFormatter.string(fromByteCount: Int64(rate), countStyle: .file) + "/s")
            if let total = live.total, total > live.bytes { parts.append(DownloadTime.left(Double(total - live.bytes) / rate)) }
        }
        return parts.joined(separator: " · ")
    }
}
#endif
