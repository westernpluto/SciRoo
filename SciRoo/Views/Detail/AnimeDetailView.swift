import SwiftUI

/// A show's page. Another season (or movie) picked from its seasons row takes its place in the
/// same page: the series' art and rows and the scroll position stay, the season's title, poster,
/// stats and episodes change. Back always leads to where the show was opened from.
struct AnimeDetailView: View {
    let anime: Anime
    @State private var current: Anime?
    /// The franchise, shown while the next season's own info loads.
    @State private var carried: ShowInfo?

    var body: some View {
        ShowPage(anime: current ?? anime, carried: carried) { next, franchise in
            carried = franchise
            current = next
        }
    }
}

struct ShowPage: View {
    /// The show as it was opened; `show` adds what's learned (links to other sources, history).
    let anime: Anime
    /// The previous season's info: its seasons rows stand in until this one's info is in.
    var carried: ShowInfo?
    /// Opens another season of the franchise in this page's place.
    let onSwitch: (Anime, ShowInfo?) -> Void

    @Environment(HistoryStore.self) private var history
    @Environment(DownloadStore.self) private var downloads
    @AppStorage(Prefs.defaultMode) private var defaultMode: AudioMode = .sub
    @State private var modeOverride: AudioMode?
    /// The episodes as the sources list them; `episodes` is what the page offers.
    @State private var loaded: [Episode] = []
    @State private var phase: LoadPhase = .idle
    @State private var newestFirst = false
    @State private var playerRequest: PlayerRequest?
    /// The window's player (see `hostsPlayer`); without one, this page presents its own.
    @Environment(PlayerPresenter.self) private var presenter: PlayerPresenter?
    @State private var reloadToken = 0
    /// The reload the current episodes came from: appearing again doesn't refetch them.
    @State private var loadedToken: Int?
    @State private var learned: Anime?
    /// The source the episodes came from, and the one picked by hand (nil: preferred first).
    @State private var episodeSource: Source?
    @State private var chosenSource: Source?
    /// Synopsis, stats and seasons (AniList).
    @State private var info: ShowInfo?
    /// The show's TVDB art (its wide background), from the episode guide.
    @State private var art: EpisodeGuide.Art?
    /// The show `info` is for (another season's, for a moment, after switching).
    @State private var infoFor: String?
    /// The show the page's season state (episodes, source, mode) belongs to.
    @State private var pageFor: String?
    /// Switching seasons: the last season's episodes stay, dimmed, until the new ones are in.
    @State private var switching = false
    /// Waited long enough for the season's AniList cover: show what there is.
    @State private var coverWaited = false
    /// Waited long enough for its stats and synopsis to keep their places.
    @State private var infoWaited = false
    /// What's under the top of the page.
    enum Pane: String, CaseIterable, Identifiable { case episodes = "Episodes", related = "Seasons & Movies"; var id: String { rawValue } }
    @State private var pane: Pane = .episodes
    /// The page's own title has scrolled away: the navigation bar takes it up.
    @State private var titlePassed = false
    /// The season being looked up on the sources, and one none of them has.
    @State private var opening: Int?
    @State private var missing: ShowInfo.Entry?
    @AppStorage(Prefs.preferredSource) private var preferredSource: Source = .hianime
    @Environment(\.screenShape) private var shape
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// One page with room for words beside pictures (two pages are each as wide as a phone).
    private var isWide: Bool { shape.isWide && !shape.isSpread }

    /// Links learned while loading, plus whatever history knows (artwork, MAL id, links).
    private var show: Anime {
        var show = (learned?.id == anime.id ? learned : nil) ?? anime
        if let saved = entry?.anime { show.merge(saved) }
        return show
    }
    private var activeSource: Source { episodeSource ?? chosenSource ?? show.source }

    private var entry: HistoryEntry? { history.entry(for: anime) }
    private var mode: AudioMode { modeOverride ?? entry?.mode ?? defaultMode }
    private var modeBinding: Binding<AudioMode> {
        Binding(get: { mode }, set: { modeOverride = $0 })
    }
    /// This show's own info (not, for a moment after switching, the last season's).
    private var seasonInfo: ShowInfo? { infoFor == anime.id ? info : nil }
    /// The season's (or movie's) own poster, database art (it's there whether or not a site is):
    /// AniList's cover. Until its info is in, the one it was listed with, which you've just tapped
    /// (the season's takes its place, fading in over it).
    private var seasonCover: URL? {
        if let cover = seasonInfo?.cover { return cover }
        if let poster = show.poster, Self.isDatabaseArt(poster) { return poster } // a season opened from the row
        return SeriesPosterStore.shared.poster(for: anime) ?? show.poster ?? art?.poster
    }
    private var coverPending: Bool { seasonCover == nil && !coverWaited }

    static func isDatabaseArt(_ url: URL) -> Bool {
        let host = url.host() ?? ""
        return host.hasSuffix("anilist.co") || host.hasSuffix("anili.st") || host.hasSuffix("thetvdb.com")
    }
    /// Wide art for an episode without a still: the series' background, else AniList's banner.
    /// Never a poster (it would be cropped to a strip).
    private var wideArt: URL? { art?.fanart ?? info?.banner }
    /// Nothing for a show that isn't out yet: a source may list a placeholder episode for it.
    private var episodes: [Episode] { unreleased ? [] : ShowInfo.withoutStrays(loaded, format: seasonInfo?.format ?? listed?.format, count: seasonInfo?.episodes ?? listed?.episodes) }
    private var unreleased: Bool {
        if let seasonInfo { return seasonInfo.isUnreleased(today: EpisodeGuide.today) }
        return listed?.status == "NOT_YET_RELEASED"
    }
    /// This one as its franchise lists it: what's known of it until its own info is in (just opened
    /// from the row, `info` is still the last one's).
    private var listed: ShowInfo.Entry? {
        guard let franchise = info ?? carried, let malID = show.malID else { return nil }
        return (franchise.seasons + franchise.related).first { $0.malID == malID }
    }
    /// A movie (or a one-off special): Play, without an episode list.
    private var isFeature: Bool {
        guard episodes.count == 1 else { return false }
        // without its info (AniList slow or limiting): a one-episode listing is a movie or special
        guard let known = seasonInfo.map({ ($0.format, $0.episodes) }) ?? listed.map({ ($0.format, $0.episodes) }) else { return true }
        return known.0 == "MOVIE" || (known.1 == 1 && !["TV", "TV_SHORT"].contains(known.0 ?? ""))
    }
    /// Still waiting on the sources (and nothing to show instead).
    private var loadingEpisodes: Bool { episodes.isEmpty && !unreleased }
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

    /// "Resume Episode 5", or "Resume 5" where there's no room for that.
    private func primaryTitle(short: Bool) -> String {
        guard let index = primaryIndex else { return "Play" }
        let episode = episodes[index]
        if history.progress(for: anime, episode: episode)?.isResumable == true {
            return isFeature ? "Resume" : short ? "Resume \(episode.number)" : "Resume Episode \(episode.number)"
        }
        return episodes.count == 1 ? "Play" : short ? "Play \(episode.number)" : "Play Episode \(episode.number)"
    }

    var body: some View {
        content
            .pageTitle(anime.title)
            .toolbar { toolbarContent }
            .task(id: "\(anime.id)#\(reloadToken)") {
                if pageFor != anime.id {
                    if pageFor != nil {
                        // another season in this page's place: the last one's state goes; its
                        // episodes stay, dimmed, until the new ones are in
                        learned = nil
                        episodeSource = nil
                        chosenSource = nil
                        modeOverride = nil
                        loadedToken = nil
                        newestFirst = false
                        switching = !loaded.isEmpty
                    }
                    pageFor = anime.id
                }
                guard loadedToken != reloadToken || loaded.isEmpty || switching else { return }
                await load()
            }
            // a source switched to in the player sticks: reload from it for the next Resume
            .onChange(of: entry?.chosenSource) { _, chosen in
                guard let chosen, chosen != chosenSource, chosen != episodeSource else { return }
                chosenSource = chosen
                loaded = []
                phase = .loading
                reloadToken += 1
            }
            .task(id: prefetchKey) {
                // fetch the Play/Resume episode's stream and its playlist now, so tapping it
                // starts at once
                guard !switching, let index = primaryIndex,
                      let info = try? await Catalog.stream(for: episodes[index], of: show, mode: mode)
                else { return }
                await PreparedAssets.prepare(info)
            }
            .task(id: anime.id) {
                // an AniList cover an earlier build saved over the site's poster: the site's again
                if let saved = entry?.anime.poster, saved.host()?.contains("anilist") == true,
                   let own = anime.poster, own.host()?.contains("anilist") == false {
                    history.setPoster(own, for: anime)
                }
                let shown = anime.id
                if let malID = show.malID ?? MALIDMemo.shared.malID(for: anime.id) {
                    if let kept = ShowInfoProvider.cached(malID: malID) {
                        info = kept
                        infoFor = shown
                    }
                    // the series' art stays across its seasons (no new hero sliding in)
                    if art == nil, let kept = EpisodeGuide.cached(malID: malID)?.art { art = kept }
                }
                if let fetched = await Catalog.showInfo(for: show), shown == anime.id {
                    info = fetched
                    infoFor = shown
                }
                // AniList was holding requests back (none, or its seasons and movies cut short):
                // the whole answer once it lets them through, while the page is open
                for _ in 0..<2 {
                    guard let whole = await Catalog.showInfoOnceAniListAllows(for: show), shown == anime.id else { break }
                    info = whole
                    infoFor = shown
                }
                if art == nil, let malID = info?.malID { art = await EpisodeGuide.guide(malID: malID)?.art }
            }
            // alongside the info: the art doesn't wait for it
            .task(id: anime.id) { await loadArt() }
            // the seasons around this one, ready before they're tapped
            .task(id: "\(anime.id)|\(info?.anilistID ?? 0)") { await prefetchNeighbours() }
            .task(id: anime.id) {
                coverWaited = false
                infoWaited = false
                try? await Task.sleep(for: .seconds(2.5))
                coverWaited = true
                try? await Task.sleep(for: .seconds(2.5))
                infoWaited = true
            }
            // the series' poster, for listing it (Continue Watching, the Library) without a lookup
            .onChange(of: art) { _, art in
                SeriesPosterStore.shared.remember(poster: art?.poster, series: nil, for: anime)
            }
            #if os(iOS)
            .fullScreenCover(item: $playerRequest) { request in
                PlayerScreen(request: request, history: history)
            }
            #endif
            .alert("Not Found", isPresented: Binding(get: { missing != nil }, set: { if !$0 { missing = nil } }),
                   presenting: missing) { _ in
                Button("OK", role: .cancel) {}
            } message: { entry in
                Text("No source lists \(entry.title) yet.")
            }
    }

    /// The bar's title: once the page's own is out of sight, or when there's no page (an error).
    private var showsBarTitle: Bool {
        if titlePassed { return true }
        switch (loadingEpisodes, phase) {
        case (true, .failed), (true, .loaded): return true
        default: return false
        }
    }

    /// The page, its header there at once (what's known of the show) and the episodes below
    /// as they come; a source error or an empty list in its place when there's nothing else.
    @ViewBuilder
    private var content: some View {
        switch (loadingEpisodes, phase) {
        case (true, .failed(let error)):
            ErrorStateView(error: error, source: chosenSource ?? preferredSource) { reloadToken += 1 }
        case (true, .loaded):
            ContentUnavailableView("No Episodes", systemImage: "film.stack",
                                   description: Text("No source lists any episodes for this title yet."))
        default:
            #if os(macOS)
            MacShowPage(show: show, title: anime.title, info: info ?? nil, awaitsInfo: info == nil && !infoWaited, art: art, cover: seasonCover,
                        banner: info?.banner ?? carried?.banner, episodes: isEpisodic || isFeature ? episodes : [], isLoading: loadingEpisodes,
                        isSwitching: switching, isFeature: isFeature, isUnreleased: unreleased, lastWatched: entry?.lastEpisode,
                        primaryTitle: primaryTitle(short: false), primaryIndex: primaryIndex, source: activeSource, mode: modeBinding,
                        newestFirst: $newestFirst, franchise: franchise, seasons: seasons, currentMALID: currentMALID, opening: opening,
                        play: play, playPrimary: playPrimary, pick: pick, openSeason: openSeason, prefetch: prefetchAttached)
                .reloads { await load(fresh: true) }
            #else
            if shape.isSpread {
                ShowSpread(art: art?.fanart, backdrop: info?.banner ?? seasonCover ?? carried?.banner) { pageLeading } beside: { pageTrailing }
            } else {
                FoldAwareEpisodeGrid(anime: show, episodes: showsEpisodes ? orderedEpisodes : [], placeholders: showsEpisodes && loadingEpisodes ? 6 : 0,
                                     lastWatched: entry?.lastEpisode, mode: mode, backdrop: info?.banner ?? seasonCover ?? carried?.banner,
                                     hero: art?.fanart, wideArt: wideArt, dimmed: switching, onTitlePassed: { titlePassed = $0 }, onPlay: play) {
                    header
                }
                .reloads { await load(fresh: true) }
            }
            #endif
        }
    }

    // MARK: The top of the page

    /// This one's own series, movies and specials (the last page's, if this one's info has none).
    private var franchise: ShowInfo? { info ?? carried }
    private var currentMALID: Int? { show.malID ?? seasonInfo?.malID }
    private var seasons: [ShowInfo.Entry] {
        guard let franchise else { return [] }
        return franchise.seasons.isEmpty ? (carried?.seasons ?? []) : franchise.seasons
    }
    /// Its seasons when there's more than one; and on a movie's or special's page always its series
    /// (One Piece's one season), so the way back to the show is a tap away.
    private var listsSeasons: Bool {
        seasons.count > 1 || (!seasons.isEmpty && !seasons.contains { $0.malID != nil && $0.malID == currentMALID })
    }
    private func others(_ entries: [ShowInfo.Entry]?) -> Bool { entries?.contains { $0.malID != currentMALID } ?? false }
    private var hasRelated: Bool { listsSeasons || others(franchise?.movies) || others(franchise?.specials) }
    /// A movie, or a show that isn't out: nothing to list but what it belongs with.
    private var isEpisodic: Bool { !isFeature && !unreleased }
    private var showsEpisodes: Bool { isEpisodic && (pane == .episodes || !hasRelated) }

    /// Poster, title, stats and the source, then Play and the audio choice; then the genres and
    /// the synopsis; then its episodes, or its seasons, movies and specials. Unfolded, a larger
    /// poster with everything beside it; folded, the same stacked for a narrow screen. What isn't
    /// in yet keeps its place in grey, so nothing moves as it comes.
    private var header: some View {
        VStack(alignment: .leading, spacing: isWide ? 20 : 16) {
            identity(posterWidth: isWide ? 150 : 104) { if isWide { actions.padding(.top, 8) } }
            if !isWide { actions }
            summary(lines: isWide ? 2 : 3, showsGenres: isWide)
            if isEpisodic {
                sectionBar
                if hasRelated, pane == .related { related }
            } else {
                related
            }
        }
    }

    /// The poster, and beside it on its baseline (clear of the art) the title, stats and source.
    private func identity<Under: View>(posterWidth: CGFloat, @ViewBuilder under: () -> Under) -> some View {
        HStack(alignment: .bottom, spacing: isWide ? 24 : 16) {
            Group {
                if coverPending {
                    RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.fill.tertiary)
                } else {
                    PosterImage(anime: show, url: seasonCover, cornerRadius: 14)
                }
            }
            .frame(width: posterWidth, height: posterWidth * 1.5)
            .background { RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.background).shadow(color: .black.opacity(0.3), radius: 14, y: 8) }
            VStack(alignment: .leading, spacing: 6) {
                Text(anime.title)
                    .font(isWide ? Font.title.bold() : Font.title2.bold())
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? 6 : 3)
                if let info {
                    ShowStatsLine(info: info).modifier(ComesIn())
                } else if !infoWaited {
                    ShowStatsLine(info: .placeholder).modifier(Unknown())
                }
                details
                if !unreleased, let upcoming = Catalog.upcomingEpisode(for: show) { upcomingLine(upcoming) }
                under()
            }
        }
    }

    /// What it's about. (On a small screen the genres come with the rest of the words.)
    @ViewBuilder
    private func summary(lines: Int, showsGenres: Bool) -> some View {
        if let shown = info ?? (infoWaited ? nil : ShowInfo.placeholder) {
            VStack(alignment: .leading, spacing: 12) {
                if showsGenres, !shown.genres.isEmpty { GenreTags(genres: shown.genres) }
                if let synopsis = shown.synopsis {
                    SynopsisText(text: synopsis, lines: lines, genres: showsGenres ? [] : shown.genres)
                } else if !showsGenres, !shown.genres.isEmpty {
                    GenreTags(genres: shown.genres)
                }
            }
            .frame(maxWidth: 720, alignment: .leading)
            .modifier(Known(isIn: info != nil))
        }
    }

    #if os(iOS)
    // MARK: Two pages

    /// A movie, or a show that isn't out, with nothing it belongs with: its story has the other page.
    private var storyIsBeside: Bool { !isEpisodic && !hasRelated }

    private var pageLeading: some View {
        VStack(alignment: .leading, spacing: 18) {
            identity(posterWidth: 112) {}
            actions
            if storyIsBeside {
                if let genres = info?.genres, !genres.isEmpty { GenreTags(genres: genres) }
            } else {
                summary(lines: isEpisodic && hasRelated ? 4 : 9, showsGenres: true)
            }
            if isEpisodic, hasRelated { related }
        }
    }

    @ViewBuilder
    private var pageTrailing: some View {
        if isEpisodic {
            EpisodeRows(anime: show, episodes: orderedEpisodes, placeholders: loadingEpisodes ? 7 : 0, lastWatched: entry?.lastEpisode, mode: mode,
                        wideArt: wideArt, dimmed: switching, onPlay: play) { go in episodesBar(go) }
                .reloads { await load(fresh: true) }
        } else {
            ScrollView {
                Group {
                    if storyIsBeside {
                        VStack(alignment: .leading, spacing: 12) {
                            if let shown = info ?? (infoWaited ? nil : ShowInfo.placeholder), let synopsis = shown.synopsis {
                                PageHeading(title: "Story")
                                Text(synopsis).font(.body).lineSpacing(3).foregroundStyle(.secondary).modifier(Known(isIn: info != nil))
                            }
                        }
                    } else {
                        related
                    }
                }
                .padding(.trailing, RowFit.margin)
                .padding(.vertical, 4)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    /// Over the episodes: which season's they are, a way to go far down a long list, their order,
    /// and downloading them.
    private func episodesBar(_ go: @escaping (Int) -> Void) -> some View {
        let stops = EpisodeJump.stops(orderedEpisodes)
        return HStack(spacing: 8) {
            if seasons.count > 1, seasons.contains(where: { $0.malID == currentMALID }) {
                seasonMenu
            } else {
                Text("Episodes").font(.title2.bold()).lineLimit(1).accessibilityAddTraits(.isHeader)
            }
            Spacer(minLength: 0)
            if !stops.isEmpty {
                Menu {
                    ForEach(stops) { stop in Button(stop.title) { go(stop.id) } }
                } label: {
                    Text("Go to").modifier(BarButton())
                }
                .menuOrder(.fixed)
                .accessibilityLabel("Go to Episode")
            }
            if episodes.count > 1 {
                Button { newestFirst.toggle() } label: { Image(systemName: "arrow.up.arrow.down").modifier(BarButton()) }
                    .accessibilityLabel(newestFirst ? "Newest First" : "Oldest First")
                    .accessibilityHint("Changes the order")
            }
            downloadMenu
        }
        .frame(minHeight: 38)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge) // (half the screen's width for all of it)
        .buttonStyle(PressedStyle())
        .foregroundStyle(.primary)
    }
    #endif

    /// Episodes, or the rest of the franchise; and by the episodes, which season's they are, their
    /// order, and downloading them.
    private var sectionBar: some View {
        HStack(spacing: 10) {
            if hasRelated {
                Picker("Show", selection: $pane) {
                    ForEach(Pane.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden()
                .frame(maxWidth: 300, alignment: .leading)
                .accessibilityIdentifier("detail.pane")
            } else {
                Text("Episodes").font(.title3.bold()).accessibilityAddTraits(.isHeader)
            }
            Spacer(minLength: 0)
            // (folded there's only room for the names of the two: the other one lists them)
            if isWide, seasons.count > 1, seasons.contains(where: { $0.malID == currentMALID }) { seasonMenu }
            if showsEpisodes, isWide, episodes.count > 1 {
                Button { newestFirst.toggle() } label: {
                    Label(newestFirst ? "Newest First" : "Oldest First", systemImage: "arrow.up.arrow.down").modifier(BarButton())
                }
            }
            if showsEpisodes { downloadMenu }
        }
        .buttonStyle(PressedStyle())
        .foregroundStyle(.primary)
    }

    /// "Season 2 ⌄": the others, a tap away.
    @ViewBuilder
    private var seasonMenu: some View {
        if let here = seasons.firstIndex(where: { $0.malID == currentMALID }) {
            Menu {
                ForEach(Array(seasons.enumerated()), id: \.element.id) { index, season in
                    Button { openSeason(season) } label: {
                        if index == here { Label("Season \(index + 1)", systemImage: "checkmark") } else { Text("Season \(index + 1)") }
                        if let year = season.year { Text(String(year)) }
                    }
                    .disabled(index == here)
                }
            } label: {
                HStack(spacing: 5) {
                    if opening != nil { ProgressView().controlSize(.small) }
                    Text("Season \(here + 1)")
                    Image(systemName: "chevron.down").font(.caption2.weight(.bold)).foregroundStyle(.secondary)
                }
                .modifier(BarButton(isHeading: shape.isSpread))
            }
            .accessibilityLabel("Season \(here + 1)")
            .accessibilityIdentifier("detail.seasons")
        }
    }

    @ViewBuilder
    private var downloadMenu: some View {
        if let index = primaryIndex {
            Menu {
                Button("Download Episode \(episodes[index].number)") { download(episodes[index...].prefix(1)) }
                if episodes.count - index > 1 { Button("Download Next \(min(episodes.count - index, 5))") { download(episodes[index...].prefix(5)) } }
                if episodes.count > 5, episodes.count <= 60 { Button("Download All \(episodes.count)") { download(episodes[...]) } }
            } label: {
                Image(systemName: "arrow.down.to.line").modifier(BarButton())
            }
            .accessibilityLabel("Download")
            .accessibilityIdentifier("detail.download")
        }
    }

    private func download(_ picked: ArraySlice<Episode>) {
        for episode in picked { downloads.download(episode, of: show, mode: mode) }
    }

    @ViewBuilder
    private var related: some View {
        if let franchise {
            VStack(alignment: .leading, spacing: 24) {
                if listsSeasons {
                    FranchiseRow(title: seasons.count == 1 ? "Series" : "Seasons", entries: seasons, currentMALID: currentMALID,
                                 numbered: seasons.count > 1, opening: opening, onSelect: openSeason,
                                 onPrefetch: prefetchAttached)
                }
                // a row only when it holds something besides this show
                if others(franchise.movies) {
                    FranchiseRow(title: "Movies", entries: franchise.movies, currentMALID: currentMALID,
                                 opening: opening, onSelect: openSeason, onPrefetch: prefetchAttached)
                }
                if others(franchise.specials) {
                    FranchiseRow(title: "Specials", entries: franchise.specials, currentMALID: currentMALID,
                                 opening: opening, onSelect: openSeason, onPrefetch: prefetchAttached)
                }
            }
            .modifier(ComesIn())
        }
    }

    /// "28 episodes · HiAnime", where the source opens a menu to switch.
    /// At the largest text sizes the two parts go on their own lines rather than wrapping
    /// a word at a time.
    private var details: some View {
        let stacked = dynamicTypeSize.isAccessibilitySize
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 6))
        return layout {
            if let count = countLabel ?? (loadingEpisodes ? "00 episodes" : nil) {
                Text(count)
                    .modifier(Known(isIn: countLabel != nil))
                    .lineLimit(1)
                if !stacked, !unreleased { Text("·") }
            }
            if !unreleased { sourceMenu }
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

    /// "28 episodes"; a movie's running time; nothing until the episodes are in.
    private var countLabel: String? {
        if isFeature || (unreleased && info?.format == "MOVIE") { return info?.runtimeLabel }
        if unreleased { return info?.episodes.map { $0 == 1 ? "1 episode" : "\($0) episodes" } }
        guard !episodes.isEmpty else { return nil }
        return episodes.count == 1 ? "1 episode" : "\(episodes.count) episodes"
    }

    /// The source the episodes come from, as a menu to switch.
    private var sourceMenu: some View {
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

    /// Play (or Resume) and the audio choice, with Download and how far you've got for a
    /// movie; for a show that isn't out yet, when it premieres.
    @ViewBuilder
    private var actions: some View {
        if unreleased, let info {
            Label(info.premiereLabel, systemImage: "calendar")
                .font(.headline)
                .padding(.horizontal, 18)
                .frame(minHeight: 50)
                .glassEffect(.regular, in: .capsule)
                .accessibilityIdentifier("detail.premiere")
        } else {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    Button(action: playPrimary) {
                        ViewThatFits(in: .horizontal) {
                            Label(primaryTitle(short: false), systemImage: "play.fill").fixedSize()
                            Label(primaryTitle(short: true), systemImage: "play.fill").fixedSize() // (the audio choice gives way first)
                        }
                            .font(.headline)
                            .lineLimit(1)
                            .frame(minWidth: isWide ? 170 : 0, maxWidth: isWide ? nil : .infinity) // (the same before it knows which)
                            .padding(.horizontal, isWide ? 12 : 0)
                    }
                    .buttonStyle(.glassProminent)
                    .controlSize(.large)
                    .disabled(primaryIndex == nil)
                    .accessibilityIdentifier("detail.play")

                    Picker("Audio", selection: modeBinding) {
                        ForEach(AudioMode.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented).labelsHidden()
                    .frame(minWidth: 88, maxWidth: 120, alignment: .leading)

                    if isFeature, let movie = episodes.first { downloadButton(movie) }
                }
                if isFeature, let movie = episodes.first,
                   let progress = history.progress(for: anime, episode: movie), progress.isResumable {
                    HStack(spacing: 10) {
                        ProgressView(value: progress.fraction)
                            .frame(maxWidth: 200)
                        Text("\(max(Int((progress.duration - progress.position) / 60), 1)) min left")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    /// A movie's Download, showing how it's going.
    private func downloadButton(_ episode: Episode) -> some View {
        let item = downloads.item(show, episode, mode)
        return Button {
            downloads.download(episode, of: show, mode: mode)
        } label: {
            switch item?.state {
            case .finished?:
                Label("Downloaded", systemImage: "checkmark.circle.fill")
            case .downloading?, .queued?:
                // no live percentage in a menu: its ticks would redraw the menu while it's open
                Label("Downloading…", systemImage: "arrow.down.circle.dotted")
            case .paused?:
                // tapping carries on
                Label("Download Paused", systemImage: "pause.circle")
            default:
                Label("Download", systemImage: "arrow.down.circle")
            }
        }
        .labelStyle(.iconOnly)
        .font(.headline)
        .buttonStyle(.glass)
        .controlSize(.large)
        .disabled(item != nil && item?.state != .failed && item?.state != .paused)
    }

    /// The show's TVDB art, as soon as its MAL id is known (the episode guide, often fetched
    /// already for the episode list).
    private func loadArt() async {
        guard art == nil else { return }
        var malID = show.malID ?? MALIDMemo.shared.malID(for: anime.id)
        if malID == nil { malID = await MALLookup.malID(for: show) }
        guard let malID, let found = await EpisodeGuide.guide(malID: malID)?.art else { return }
        art = found
    }

    /// Looks the season up on the sources and opens it in this page's place.
    private func openSeason(_ entry: ShowInfo.Entry) {
        guard opening == nil else { return }
        opening = entry.anilistID
        let franchise = info ?? carried
        Task {
            // usually made ready already (see SeasonPrefetch): found, its info and art in, and
            // for a season its episodes; else that happens now, its card showing it's opening
            var found = await SeasonPrefetch.shared.prepare(entry, franchise: franchise, history: history, episodes: true).value
            if found == nil {
                SeasonPrefetch.shared.forget(entry) // missed before: ask once more
                found = await SeasonPrefetch.shared.prepare(entry, franchise: franchise, history: history, episodes: true).value
            }
            guard let found else {
                SeasonPrefetch.shared.forget(entry)
                opening = nil
                missing = entry
                return
            }
            // its episodes, briefly (usually in): the page changes in one step, or loads them in place
            _ = await Catalog.within(.milliseconds(1500)) { (try? await Catalog.episodes(for: found)) != nil }
            opening = nil
            pane = .episodes
            onSwitch(found, franchise)
        }
    }

    /// A movie's or special's card in view a moment: found and its info in (its episodes wait
    /// for a tap).
    private func prefetchAttached(_ entry: ShowInfo.Entry) {
        SeasonPrefetch.shared.prepare(entry, franchise: info ?? carried, history: history, episodes: false)
    }

    /// Readies the seasons around this one (the likeliest taps) a moment after the page has
    /// what it needs, a few at once.
    private func prefetchNeighbours() async {
        guard let franchise = info ?? carried, franchise.seasons.count > 1 else { return }
        try? await Task.sleep(for: .seconds(1))
        guard !Task.isCancelled else { return }
        let current = show.malID ?? seasonInfo?.malID
        let here = franchise.seasons.firstIndex { $0.malID == current } ?? 0
        let near = franchise.seasons.enumerated()
            .filter { $0.element.malID != current }
            .sorted { abs($0.offset - here) < abs($1.offset - here) }
            .prefix(4)
        for (_, entry) in near {
            SeasonPrefetch.shared.prepare(entry, franchise: franchise, history: history, episodes: true)
        }
    }

    private func pick(_ source: Source) {
        guard source != activeSource else { return }
        chosenSource = source
        history.setChosenSource(source, for: anime)
        loaded = []
        phase = .loading
        reloadToken += 1
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        // the title once the page's own has scrolled away: not twice, nor over the art, where it
        // can't be read
        #if os(iOS) // (a Mac's bar has it already, and with the buttons down the side there's none)
        if !shape.hasSideBar {
            ToolbarItem(placement: .principal) {
                Text(anime.title)
                    .font(.headline)
                    .lineLimit(1)
                    .opacity(showsBarTitle ? 1 : 0)
                    .animation(.easeInOut(duration: 0.2), value: showsBarTitle)
                    .accessibilityHidden(!showsBarTitle)
            }
        }
        #endif

        #if os(iOS) // (on a Mac it's on the page, and what follows with it)
        // Play is pinned so it never overflows, with an icon so it can sit in iPhone Duo's
        // vertical bar on the outer display; everything else is in the overflow menu.
        ToolbarItem(placement: .topBarPinnedTrailing) {
            Button(action: playPrimary) {
                Label(primaryTitle(short: true), systemImage: "play.fill")
            }
            .disabled(primaryIndex == nil)
        }
        .visibilityPriority(.high)
        #else
        ToolbarSpacer(.flexible, placement: .primaryAction)
        #endif

        MoreMenu {
            #if os(iOS)
            if !isFeature, episodes.count > 1 {
                Button(newestFirst ? "Oldest First" : "Newest First", systemImage: "arrow.up.arrow.down") {
                    newestFirst.toggle()
                }
            }
            if !isFeature, let index = primaryIndex {
                Button("Download Next 5", systemImage: "arrow.down.circle") {
                    for episode in episodes[index...].prefix(5) {
                        downloads.download(episode, of: show, mode: mode)
                    }
                }
            }
            #endif
            if !downloads.items(for: anime).isEmpty {
                Button("Remove Downloads", systemImage: "trash", role: .destructive) {
                    for item in downloads.items(for: anime) { downloads.remove(item.id) }
                }
            }
            OpenInNewWindowButton(anime: show)
            Button("Copy Title", systemImage: "doc.on.doc") {
                Clipboard.copy(anime.title)
            }
            Button("Remove from History", systemImage: "trash", role: .destructive) {
                history.remove(anime)
            }
            .disabled(entry == nil)
        }
    }

    private func load(fresh: Bool = false) async {
        if loaded.isEmpty { phase = .loading }
        let shown = anime.id
        do {
            // the source you picked (here, or earlier in the player) first; kept five minutes,
            // pull to refresh to look again
            let result = try await Catalog.episodes(for: show, preferring: chosenSource ?? entry?.chosenSource,
                                                    fresh: fresh)
            guard shown == anime.id else { return } // switched again meanwhile
            loadedToken = reloadToken
            learned = result.anime
            episodeSource = result.episodes.first?.source
            loaded = result.episodes
            switching = false
            phase = .loaded
        } catch is CancellationError {
            // view went away
        } catch {
            guard shown == anime.id else { return }
            if switching {
                loaded = []
                switching = false
            }
            phase = .failed(ProviderError(error))
        }
    }

    private func playPrimary() {
        guard let index = primaryIndex else { return }
        play(episodes[index])
    }

    private func play(_ episode: Episode) {
        guard !switching, let index = episodes.firstIndex(of: episode) else { return }
        let request = PlayerRequest(anime: show, episodes: episodes, startIndex: index, mode: mode)
        if let presenter { presenter.request = request } else { playerRequest = request }
    }
}

// MARK: - Coming in

/// In a bar: words or a symbol on a quiet capsule.
struct BarButton: ViewModifier {
    /// It stands for the heading too.
    var isHeading = false

    func body(content: Content) -> some View {
        content
            .font(isHeading ? .headline : .subheadline.weight(.semibold))
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 13)
            .frame(minWidth: 38, minHeight: 34)
            .foregroundStyle(Color.primary)
            .background(Color(.tertiarySystemFill), in: .capsule) // (named: a menu's label has greys of its own)
            .contentShape(.capsule)
    }
}

/// Fades in where it is as it's made; what's around it stays put.
struct ComesIn: ViewModifier {
    @State private var isIn = false

    func body(content: Content) -> some View {
        content
            .opacity(isIn ? 1 : 0)
            .animation(.easeOut(duration: 0.25), value: isIn)
            .geometryGroup()
            .onAppear { isIn = true }
    }
}

/// Words that aren't known yet: their place, in grey.
struct Unknown: ViewModifier {
    func body(content: Content) -> some View {
        content.redacted(reason: .placeholder).opacity(0.55).allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// Grey until it's known, then itself.
struct Known: ViewModifier {
    let isIn: Bool

    func body(content: Content) -> some View {
        content
            .redacted(reason: isIn ? [] : .placeholder)
            .opacity(isIn ? 1 : 0.55)
            .animation(.easeOut(duration: 0.25), value: isIn)
            .geometryGroup()
            .allowsHitTesting(isIn)
            .accessibilityHidden(!isIn)
    }
}

extension ShowInfo {
    /// The shape of a show's stats and synopsis, for before they're in.
    static let placeholder = ShowInfo(malID: 0, anilistID: 0, title: "", synopsis: String(repeating: "What it is about, in a few words. ", count: 9),
                                      score: 80, format: "TV", episodes: 12, status: "FINISHED", season: "FALL", seasonYear: 2024,
                                      studios: ["The Studio"], genres: ["Adventure", "Drama", "Fantasy"])
}
