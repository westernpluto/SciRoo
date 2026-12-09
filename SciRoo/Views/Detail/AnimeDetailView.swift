import SwiftUI

struct AnimeDetailView: View {
    /// The show as it was opened; `show` adds what's learned (links to other sources, history).
    let anime: Anime

    @Environment(HistoryStore.self) private var history
    @Environment(DownloadStore.self) private var downloads
    @AppStorage(Prefs.defaultMode) private var defaultMode: AudioMode = .sub
    @State private var modeOverride: AudioMode?
    @State private var episodes: [Episode] = []
    @State private var phase: LoadPhase = .idle
    @State private var newestFirst = false
    @State private var playerRequest: PlayerRequest?
    @State private var reloadToken = 0
    /// The reload the current episodes came from: appearing again doesn't refetch them.
    @State private var loadedToken: Int?
    @State private var learned: Anime?
    /// The source the episodes came from, and the one picked by hand (nil: preferred first).
    @State private var episodeSource: Source?
    @State private var chosenSource: Source?
    /// Synopsis, stats and seasons (AniList).
    @State private var info: ShowInfo?
    /// The episode whose sheet is open, and one to play once it has closed.
    @State private var selected: Episode?
    @State private var pendingPlay: Episode?
    @AppStorage(Prefs.preferredSource) private var preferredSource: Source = .hianime
    @Environment(\.isWideLayout) private var isWide
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// Links learned while loading, plus whatever history knows (artwork, MAL id, links).
    private var show: Anime {
        var show = learned ?? anime
        if let saved = entry?.anime { show.merge(saved) }
        return show
    }
    private var activeSource: Source { episodeSource ?? chosenSource ?? show.source }

    private var entry: HistoryEntry? { history.entry(for: anime) }
    private var mode: AudioMode { modeOverride ?? entry?.mode ?? defaultMode }
    private var modeBinding: Binding<AudioMode> {
        Binding(get: { mode }, set: { modeOverride = $0 })
    }
    private var orderedEpisodes: [Episode] { newestFirst ? episodes.reversed() : episodes }
    private var prefetchKey: String {
        "\(episodes.first?.source.rawValue ?? "")|\(episodes.count)|\(primaryIndex ?? -1)|\(mode.rawValue)"
    }

    /// Resume the last episode, move on if it was finished, or start at the beginning.
    private var primaryIndex: Int? {
        guard !episodes.isEmpty else { return nil }
        guard let entry, let index = episodes.firstIndex(where: { $0.number == entry.lastEpisode }) else { return 0 }
        if history.progress(for: anime, episode: episodes[index])?.isFinished == true, index + 1 < episodes.count {
            return index + 1
        }
        return index
    }

    private var primaryTitle: String {
        guard let index = primaryIndex else { return "Play" }
        let episode = episodes[index]
        if history.progress(for: anime, episode: episode)?.isResumable == true {
            return "Resume \(episode.number)"
        }
        return episodes.count == 1 ? "Play" : "Play \(episode.number)"
    }

    var body: some View {
        content
            .navigationTitle(anime.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbarContent }
            .task(id: reloadToken) {
                guard loadedToken != reloadToken || episodes.isEmpty else { return }
                await load()
            }
            // a source switched to in the player sticks: reload from it for the next Resume
            .onChange(of: entry?.chosenSource) { _, chosen in
                guard let chosen, chosen != chosenSource, chosen != episodeSource else { return }
                chosenSource = chosen
                episodes = []
                phase = .loading
                reloadToken += 1
            }
            .task(id: prefetchKey) {
                // fetch the Play/Resume episode's stream and its playlist now, so tapping it
                // starts at once
                guard let index = primaryIndex,
                      let info = try? await Catalog.stream(for: episodes[index], of: show, mode: mode)
                else { return }
                await PreparedAssets.prepare(info)
            }
            .task(id: anime.id) {
                if let malID = show.malID, let kept = ShowInfoProvider.cached(malID: malID) { info = kept }
                if let fetched = await Catalog.showInfo(for: show) { info = fetched }
            }
            .sheet(item: $selected, onDismiss: {
                if let episode = pendingPlay {
                    pendingPlay = nil
                    play(episode)
                }
            }) { episode in
                EpisodeSheet(episode: episode, show: show, fallbackArt: info?.banner, mode: mode,
                             progress: history.progress(for: anime, episode: episode),
                             download: downloads.item(show, episode, mode),
                             onPlay: {
                                 pendingPlay = episode
                                 selected = nil
                             },
                             onDownload: { downloads.download(episode, of: show, mode: mode) })
            }
            .fullScreenCover(item: $playerRequest) { request in
                PlayerScreen(request: request, history: history)
            }
    }

    @ViewBuilder
    private var content: some View {
        if episodes.isEmpty {
            switch phase {
            case .failed(let error):
                ErrorStateView(error: error, source: chosenSource ?? preferredSource) { reloadToken += 1 }
            case .loaded:
                ContentUnavailableView("No Episodes", systemImage: "film.stack",
                                       description: Text("No source lists any episodes for this title yet."))
            case .idle, .loading:
                ProgressView("Loading episodes…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityIdentifier("detail.loading")
            }
        } else {
            FoldAwareEpisodeGrid(anime: show, episodes: orderedEpisodes, lastWatched: entry?.lastEpisode,
                                 mode: mode, backdrop: info?.banner ?? show.poster,
                                 onSelect: { selected = $0 }, onPlay: play) {
                header
            }
            .refreshable { await load(fresh: true) }
        }
    }

    /// Poster, title, stats and the source, then Play and the audio choice; then the genres,
    /// the synopsis and the franchise's seasons, movies and specials. Unfolded, a larger poster
    /// with everything beside it; folded, the same stacked for a narrow screen.
    private var header: some View {
        let posterWidth: CGFloat = isWide ? 150 : 108
        return VStack(alignment: .leading, spacing: 20) {
            HStack(alignment: isWide ? .center : .bottom, spacing: isWide ? 24 : 16) {
                PosterImage(anime: show, url: show.poster ?? info?.cover, cornerRadius: 14)
                    .frame(width: posterWidth, height: posterWidth * 1.5)
                    .shadow(color: .black.opacity(0.3), radius: 14, y: 8)
                VStack(alignment: .leading, spacing: 8) {
                    Text(anime.title)
                        .font(isWide ? Font.title.bold() : Font.title2.bold())
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 6 : 3)
                    if let info { ShowStatsLine(info: info) }
                    details
                    if let upcoming = Catalog.upcomingEpisode(for: show) { upcomingLine(upcoming) }
                    if isWide { actions.padding(.top, 8) }
                }
            }
            if !isWide { actions }
            if let info {
                VStack(alignment: .leading, spacing: 14) {
                    if !info.genres.isEmpty { GenreTags(genres: info.genres) }
                    if let synopsis = info.synopsis { SynopsisText(text: synopsis) }
                }
                .frame(maxWidth: 720, alignment: .leading)
                if info.seasons.count > 1 {
                    FranchiseRow(title: "Seasons", entries: info.seasons, currentMALID: info.malID, numbered: true)
                }
                if !info.related.isEmpty {
                    FranchiseRow(title: "Movies & Specials", entries: info.related, currentMALID: info.malID)
                }
            }
            Text("Episodes")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
        }
        .animation(.smooth, value: info?.anilistID)
    }

    /// "28 episodes · HiAnime", where the source opens a menu to switch.
    /// At the largest text sizes the two parts go on their own lines rather than wrapping
    /// a word at a time.
    private var details: some View {
        let stacked = dynamicTypeSize.isAccessibilitySize
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 6))
        return layout {
            Text(episodes.count == 1 ? "1 episode" : "\(episodes.count) episodes")
                .lineLimit(1)
            if !stacked { Text("·") }
            Menu {
                Picker("Source", selection: Binding(get: { activeSource }, set: { pick($0) })) {
                    ForEach(Source.allCases) { source in
                        Text(source.name).tag(source)
                    }
                }
            } label: {
                HStack(spacing: 3) {
                    Text(activeSource.name)
                        .lineLimit(1)
                    Image(systemName: "chevron.up.chevron.down").imageScale(.small)
                }
            }
            .fixedSize()
            .accessibilityLabel("Source: \(activeSource.name)")
            // episodes the source is missing came from another one
            if !fillSources.isEmpty {
                Text("+ " + fillSources.map(\.name).joined(separator: ", "))
                    .lineLimit(1)
                    .accessibilityLabel("Some episodes from \(fillSources.map(\.name).formatted())")
            }
        }
        .font(.subheadline)
        .foregroundStyle(.secondary)
    }

    /// "Episode 1185 airs Sun, Dec 14", from the episode guide.
    private func upcomingLine(_ entry: EpisodeGuide.Entry) -> some View {
        let date = entry.airDate.flatMap { try? Date($0, strategy: .iso8601.year().month().day()) }
        let when = date.map { " airs " + $0.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()) } ?? " is coming"
        return Label("Episode \(entry.number)\(when)", systemImage: "calendar")
            .font(.footnote)
            .foregroundStyle(.secondary)
            .lineLimit(1)
    }

    /// Sources other than the main one that episodes came from (filling its gaps).
    private var fillSources: [Source] {
        let used = Set(episodes.map(\.source))
        return Source.allCases.filter { used.contains($0) && $0 != activeSource }
    }

    private var actions: some View {
        HStack(spacing: 12) {
            Button(action: playPrimary) {
                Label(primaryTitle, systemImage: "play.fill")
                    .font(.headline)
                    .frame(maxWidth: isWide ? nil : .infinity)
                    .padding(.horizontal, isWide ? 12 : 0)
            }
            .buttonStyle(.glassProminent)
            .controlSize(.large)
            .disabled(primaryIndex == nil)
            .accessibilityIdentifier("detail.play")

            Picker("Audio", selection: modeBinding) {
                ForEach(AudioMode.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)
            .frame(width: 120)
        }
    }

    private func pick(_ source: Source) {
        guard source != activeSource else { return }
        chosenSource = source
        history.setChosenSource(source, for: anime)
        episodes = []
        phase = .loading
        reloadToken += 1
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        // Play is pinned so it never overflows, with an icon so it can sit in iPhone Duo's
        // vertical bar on the outer display; everything else is in the overflow menu.
        ToolbarItem(placement: .topBarPinnedTrailing) {
            Button(action: playPrimary) {
                Label(primaryTitle, systemImage: "play.fill")
            }
            .disabled(primaryIndex == nil)
        }
        .visibilityPriority(.high)

        ToolbarOverflowMenu {
            Button(newestFirst ? "Oldest First" : "Newest First", systemImage: "arrow.up.arrow.down") {
                newestFirst.toggle()
            }
            if let index = primaryIndex {
                Button("Download Next 5", systemImage: "arrow.down.circle") {
                    for episode in episodes[index...].prefix(5) {
                        downloads.download(episode, of: show, mode: mode)
                    }
                }
            }
            if !downloads.items(for: anime).isEmpty {
                Button("Remove Downloads", systemImage: "trash", role: .destructive) {
                    for item in downloads.items(for: anime) { downloads.remove(item.id) }
                }
            }
            OpenInNewWindowButton(anime: show)
            Button("Copy Title", systemImage: "doc.on.doc") {
                UIPasteboard.general.string = anime.title
            }
            Button("Remove from History", systemImage: "trash", role: .destructive) {
                history.remove(anime)
            }
            .disabled(entry == nil)
        }
    }

    private func load(fresh: Bool = false) async {
        if episodes.isEmpty { phase = .loading }
        do {
            // the source you picked (here, or earlier in the player) first; kept five minutes,
            // pull to refresh to look again
            let result = try await Catalog.episodes(for: show, preferring: chosenSource ?? entry?.chosenSource,
                                                    fresh: fresh)
            loadedToken = reloadToken
            learned = result.anime
            episodeSource = result.episodes.first?.source
            let list = result.episodes
            episodes = list
            phase = .loaded
        } catch is CancellationError {
            // view went away
        } catch {
            phase = .failed(ProviderError(error))
        }
    }

    private func playPrimary() {
        guard let index = primaryIndex else { return }
        play(episodes[index])
    }

    private func play(_ episode: Episode) {
        guard let index = episodes.firstIndex(of: episode) else { return }
        playerRequest = PlayerRequest(anime: show, episodes: episodes, startIndex: index, mode: mode)
    }
}
