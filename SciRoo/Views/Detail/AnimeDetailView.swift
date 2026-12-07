import SwiftUI

struct AnimeDetailView: View {
    /// The show as it was opened; `show` adds what's learned (links to other sources, history).
    let anime: Anime

    @Environment(HistoryStore.self) private var history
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
    @AppStorage(Prefs.preferredSource) private var preferredSource: Source = .hianime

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
            return "Resume Episode \(episode.number)"
        }
        return "Play Episode \(episode.number)"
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
            }
        } else {
            FoldAwareEpisodeGrid(anime: anime, episodes: orderedEpisodes, lastWatched: entry?.lastEpisode,
                                 onSelect: play) {
                header
            }
            .refreshable { await load() }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 14) {
                PosterImage(anime: show, cornerRadius: 12)
                    .frame(width: 76, height: 108)
                VStack(alignment: .leading, spacing: 4) {
                    Text(anime.title)
                        .font(.title2.bold())
                        .lineLimit(3)
                    Text(episodes.count == 1 ? "1 episode" : "\(episodes.count) episodes")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    sourceMenu
                }
            }

            Picker("Audio", selection: modeBinding) {
                ForEach(AudioMode.allCases) { mode in
                    Text(mode.label).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 260)

            Button(action: playPrimary) {
                Label(primaryTitle, systemImage: "play.fill")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.glassProminent)
            .controlSize(.large)
            .frame(maxWidth: 380)
            .disabled(primaryIndex == nil)
        }
    }

    /// Where the episodes come from, and a way to switch. Other sources take over by themselves
    /// when the preferred one doesn't answer.
    private var sourceMenu: some View {
        Menu {
            Picker("Source", selection: Binding(get: { activeSource }, set: { pick($0) })) {
                ForEach(Source.allCases) { source in
                    Label(source.name, systemImage: show.sources.contains(source) ? "checkmark.circle" : "magnifyingglass")
                        .tag(source)
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text("From \(activeSource.name)")
                if episodeSource != nil, episodeSource != (chosenSource ?? preferredSource) {
                    Text("(\((chosenSource ?? preferredSource).name) unavailable)")
                        .foregroundStyle(.secondary)
                }
                Image(systemName: "chevron.up.chevron.down").imageScale(.small)
            }
            .font(.footnote)
        }
        .accessibilityLabel("Source: \(activeSource.name)")
    }

    private func pick(_ source: Source) {
        guard source != activeSource else { return }
        chosenSource = source
        episodes = []
        phase = .loading
        reloadToken += 1
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        // Back first, then the prominent action: pinned so it never overflows,
        // and labelled with an icon so it can sit in the vertical bar of iPhone Duo.
        ToolbarItem(placement: .topBarPinnedTrailing) {
            Button(action: playPrimary) {
                Label(primaryTitle, systemImage: "play.fill")
            }
            .disabled(primaryIndex == nil)
        }
        .visibilityPriority(.high)

        ToolbarItem(placement: .primaryAction) {
            Menu {
                Picker("Audio", selection: modeBinding) {
                    ForEach(AudioMode.allCases) { mode in
                        Label(mode.label, systemImage: mode == .sub ? "captions.bubble" : "person.wave.2")
                            .tag(mode)
                    }
                }
            } label: {
                Label("Audio: \(mode.label)", systemImage: mode == .sub ? "captions.bubble" : "person.wave.2")
            }
        }
        .axisBehavior(.verticalPreferred)

        ToolbarOverflowMenu {
            Button(newestFirst ? "Oldest First" : "Newest First", systemImage: "arrow.up.arrow.down") {
                newestFirst.toggle()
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

    private func load() async {
        if episodes.isEmpty { phase = .loading }
        do {
            let result = try await Catalog.episodes(for: show, preferring: chosenSource)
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
