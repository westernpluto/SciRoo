import Foundation

/// One entry point for every source. Shows are combined across sources: a show found on one is
/// linked to the same show on the others (by MAL id when both know it, otherwise by title), and
/// episodes and streams come from whichever source answers, the preferred one first.
nonisolated enum Catalog {
    /// The source tried first for episodes and playback (Settings → Preferred Source).
    static var preferredSource: Source {
        UserDefaults.standard.string(forKey: Prefs.preferredSource).flatMap(Source.init(rawValue:)) ?? .hianime
    }

    // MARK: Search

    private static let searches = TimedCache<[Anime]>()
    private static let episodeLists = TimedCache<(anime: Anime, episodes: [Episode])>()

    @concurrent
    static func search(_ query: String, in source: Source) async throws -> [Anime] {
        // "Frieren", "frieren " and "FRIEREN" are the same search
        let key = "\(source.rawValue)|\(query.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " "))"
        if let kept = searches.value(for: key) { return kept }
        let results = try await searchUncached(query, in: source)
        // an empty answer may be a blocked page read as "no results": ask again next time
        if !results.isEmpty { searches.store(results, for: key) }
        return results
    }

    @concurrent
    private static func searchUncached(_ query: String, in source: Source) async throws -> [Anime] {
        switch source {
        case .hianime: try await HiAnime.shared.search(query)
        case .miruro: try await Miruro.shared.search(query)
        case .animeheaven: try await AnimeHeaven.shared.search(query)
        case .animegg: try await AnimeGG.shared.search(query)
        }
    }

    /// Combines per-source results into one list: the first list's order, with the same show
    /// from later lists folded in as links, and shows only later lists have appended.
    static func merge(_ lists: [[Anime]]) -> [Anime] {
        var merged: [Anime] = []
        var mergedKeys: [Set<String>] = [] // normalized titles, worked out once per show
        for list in lists {
            for anime in list {
                let keys = anime.matchKeys
                if let index = merged.indices.first(where: { isSameShow(merged[$0], mergedKeys[$0], anime, keys) }) {
                    merged[index].merge(anime)
                    mergedKeys[index].formUnion(keys)
                } else {
                    merged.append(anime)
                    mergedKeys.append(keys)
                }
            }
        }
        return merged
    }

    /// Same MAL id when both know it; otherwise a shared normalized title, and never two shows
    /// from the same source.
    static func isSameShow(_ a: Anime, _ b: Anime) -> Bool {
        isSameShow(a, a.matchKeys, b, b.matchKeys)
    }

    private static func isSameShow(_ a: Anime, _ aKeys: Set<String>, _ b: Anime, _ bKeys: Set<String>) -> Bool {
        if a.sources.contains(b.source) { return a.listing(on: b.source)?.id == b.id }
        if let x = a.malID, let y = b.malID { return x == y }
        return !aKeys.isDisjoint(with: bKeys)
    }

    /// The candidate that is `anime`, if any.
    static func bestMatch(for anime: Anime, in candidates: [Anime]) -> Anime? {
        if let mal = anime.malID, let match = candidates.first(where: { $0.malID == mal }) { return match }
        let keys = anime.matchKeys
        return candidates.first { candidate in
            (candidate.malID == nil || anime.malID == nil) && !candidate.matchKeys.isDisjoint(with: keys)
        }
    }

    // MARK: Linking

    /// Finds `anime` on `target` (one search there, remembered for this run) and returns it with
    /// the link added; nil when the source doesn't have it.
    @concurrent
    static func link(_ anime: Anime, to target: Source) async throws -> Anime? {
        if anime.listing(on: target) != nil { return anime }
        if let known = LinkCache.shared.lookup(anime.id, target) {
            guard let found = known else { return nil }
            var linked = anime
            linked.merge(found)
            return linked
        }
        var found: Anime?
        for query in [anime.title] + anime.altTitles.prefix(1) where found == nil {
            found = bestMatch(for: anime, in: try await search(query, in: target))
        }
        LinkCache.shared.store(found, for: anime.id, target)
        guard let found else { return nil }
        var linked = anime
        linked.merge(found)
        return linked
    }

    // MARK: Episodes

    /// Episodes from the first source that has them: `preferring` (or the preferred source),
    /// then the show's own, then the rest. Also returns the show with any links learned.
    /// The preferred source is asked first (it usually answers); the next is asked as soon as it
    /// fails, or alongside it if it's slow, and the first in order of preference that has them
    /// wins (see `firstSuccess`). Kept for five minutes unless `fresh`.
    @concurrent
    static func episodes(for anime: Anime, preferring: Source? = nil,
                         fresh: Bool = false) async throws -> (anime: Anime, episodes: [Episode]) {
        let sources = order(for: anime, preferring: preferring ?? preferredSource)
        let key = "\(anime.id)|\(sources[0].rawValue)"
        if !fresh, let kept = episodeLists.value(for: key) {
            var show = kept.anime
            show.merge(anime)
            return (show, kept.episodes)
        }

        let attempt: @Sendable (Source) async throws -> (anime: Anime, episodes: [Episode])? = { source in
            guard let linked = try await link(anime, to: source), let listing = linked.listing(on: source) else { return nil }
            let list = try await episodes(onSourceOf: listing)
            return list.isEmpty ? nil : (linked, list)
        }

        let attempts: [@Sendable () async throws -> (anime: Anime, episodes: [Episode])?] = sources.map { source in
            { try await attempt(source) }
        }
        // the episode guide, alongside (the show's MAL id, then its episodes), for a few seconds
        // at most: kept for twelve hours, so next time it's there at once
        async let guided = within(guideLimit) { await guide(for: anime) }
        let (found, errors) = await firstSuccess(attempts, stagger: hedgeDelay,
                                                 preferenceGrace: preferring == nil ? preferenceGrace : nil)
        try Task.checkCancellation()
        let guide = await guided ?? nil
        if let found {
            let complete: (anime: Anime, episodes: [Episode])
            if let guide, let combined = EpisodeGuide.combine(found.episodes, with: guide.guide, today: EpisodeGuide.today,
                                                              guideOnlySource: found.episodes.first?.source ?? sources[0]) {
                var show = found.anime
                if show.malID == nil { show.malID = guide.malID }
                complete = (show, combined)
            } else {
                complete = await fillingGaps(found, from: sources)
            }
            episodeLists.store(complete, for: key)
            return complete
        }
        // no source could list it, but the guide can: episodes play by number
        if let guide, let combined = EpisodeGuide.combine([], with: guide.guide, today: EpisodeGuide.today,
                                                          guideOnlySource: sources[0]), !combined.isEmpty {
            var show = anime
            if show.malID == nil { show.malID = guide.malID }
            return (show, combined)
        }
        if let first = errors.first(where: { !($0 is CancellationError) }) { throw first }
        return (anime, [])
    }

    /// How long the episode guide is waited for when it isn't kept yet.
    static let guideLimit: Duration = .seconds(4)

    /// The show's episode guide: by its MAL id (known, revealed by a stream, or found on AniList
    /// by exact title).
    @concurrent
    static func guide(for anime: Anime) async -> (malID: Int, guide: EpisodeGuide.Guide)? {
        var malID = anime.malID ?? MALIDMemo.shared.malID(for: anime.id)
        if malID == nil { malID = await MALLookup.malID(for: anime) }
        // art without episodes (a movie, a show not out yet) is no episode list
        guard let malID, let guide = await EpisodeGuide.guide(malID: malID), !guide.entries.isEmpty else { return nil }
        MALIDMemo.shared.store(malID, for: anime.id)
        return (malID, guide)
    }

    // MARK: Show info and seasons

    /// Synopsis, stats and the franchise's seasons, from AniList by the show's MAL id.
    @concurrent
    static func showInfo(for anime: Anime) async -> ShowInfo? {
        var malID = anime.malID ?? MALIDMemo.shared.malID(for: anime.id)
        if malID == nil { malID = await MALLookup.malID(for: anime) }
        guard let malID else { return nil }
        MALIDMemo.shared.store(malID, for: anime.id)
        return await ShowInfoProvider.info(malID: malID)
    }

    /// After AniList held requests back (too many in a minute: it says for how long), waits until
    /// it lets them through and asks again: a walk it cut short isn't kept, so this answer is
    /// whole. Nil when AniList isn't holding anything back, or the page went away meanwhile.
    static func showInfoOnceAniListAllows(for anime: Anime) async -> ShowInfo? {
        let wait = AniListGate.shared.blockedUntil.timeIntervalSinceNow
        guard wait > 0, (try? await Task.sleep(for: .seconds(min(wait, 65) + 1))) != nil else { return nil }
        return await showInfo(for: anime)
    }

    /// Another season (or a movie) of a show, as a source lists it: searched by its titles on
    /// each source in turn and matched exactly (by MAL id where the source gives one, else by
    /// title), with its MAL id, so its episode guide and the MAL-keyed player work at once.
    @concurrent
    static func findShow(_ entry: ShowInfo.Entry) async -> Anime? {
        let keys = Set(([entry.title] + entry.altTitles).map(Anime.matchKey).filter { !$0.isEmpty })
        let queries = Array(([entry.title] + entry.altTitles).prefix(2))
        let attempts: [@Sendable () async throws -> Anime?] = order(for: Anime(id: "", title: entry.title), preferring: preferredSource)
            .map { source in
                { @Sendable in
                    for query in queries {
                        let results = try await search(query, in: source)
                        let match = results.first { entry.malID != nil && $0.malID == entry.malID }
                            ?? results.first { !$0.matchKeys.isDisjoint(with: keys) }
                        if var match {
                            if match.malID == nil { match.malID = entry.malID }
                            if match.poster == nil { match.poster = entry.cover }
                            return match
                        }
                    }
                    return nil
                }
            }
        let found = await firstSuccess(attempts, stagger: hedgeDelay, preferenceGrace: preferenceGrace).value
        if let found, let malID = found.malID { MALIDMemo.shared.store(malID, for: found.id) }
        return found
    }

    /// A season's info and episode guide (its art), fetched ahead of opening it in a show page's
    /// place, so the page changes in one step.
    @concurrent
    static func warmSeason(malID: Int?, franchise: ShowInfo? = nil) async {
        guard let malID else { return }
        async let info = ShowInfoProvider.info(malID: malID, franchise: franchise)
        async let guide = EpisodeGuide.guide(malID: malID)
        _ = await (info, guide)
    }

    /// A show's episode list (kept five minutes), fetched ahead of opening it; at most 8 seconds.
    @concurrent
    static func warmEpisodes(of anime: Anime) async {
        _ = await within(.seconds(8)) { (try? await episodes(for: anime)) != nil }
    }

    /// The next episode to air, from the guide (if it's been fetched for this show).
    static func upcomingEpisode(for anime: Anime) -> EpisodeGuide.Entry? {
        guard let malID = anime.malID ?? MALIDMemo.shared.malID(for: anime.id),
              let guide = EpisodeGuide.cached(malID: malID)
        else { return nil }
        return guide.upcoming(after: EpisodeGuide.today)
    }

    // MARK: Styled subtitles

    /// The styled file of an episode's subtitles, whatever source it plays from (see
    /// `Subtitles.styled`): as the source's other servers list it, else as Miruro does, which has
    /// the original of most shows. Nil when there's none that fits.
    @concurrent
    static func styledSubtitles(like cues: [WebVTT.Cue], as track: SubtitleTrack, for info: StreamInfo,
                                episode: Episode, of anime: Anime, mode: AudioMode) async -> Subtitles.Fetched? {
        if let found = await Subtitles.styled(like: cues, as: track, among: info.otherSubtitles) { return found }
        guard info.otherSubtitles.isEmpty, let linked = try? await link(anime, to: .miruro),
              let listing = linked.listing(on: .miruro),
              let offers = try? await Miruro.shared.subtitleOffers(for: episode, of: listing, mode: mode)
        else { return nil }
        return await Subtitles.styled(like: cues, as: track, among: offers)
    }

    /// `body`'s answer, or nil if it takes longer than `limit` (it's cancelled then).
    @concurrent
    static func within<T: Sendable>(_ limit: Duration, _ body: @escaping @Sendable () async -> T?) async -> T? {
        await withTaskGroup(of: T?.self) { group in
            group.addTask { await body() }
            group.addTask {
                try? await Task.sleep(for: limit)
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }

    // MARK: Gaps

    /// A source can be missing a stretch of a show (AnimeHeaven has One Piece 1–130 and
    /// 1033–1180, nothing between): the missing episodes come from the next source that has
    /// them, each keeping its own source, so it plays from there and next/previous carry on
    /// across. Only asked when the list has holes, and for a few seconds at most.
    @concurrent
    static func fillingGaps(_ found: (anime: Anime, episodes: [Episode]),
                            from sources: [Source]) async -> (anime: Anime, episodes: [Episode]) {
        let missing = missingNumbers(in: found.episodes)
        guard !missing.isEmpty else { return found }
        let primary = found.episodes.first?.source
        let attempts: [@Sendable () async throws -> (anime: Anime, episodes: [Episode])?] = sources
            .filter { $0 != primary }
            .map { source in
                { @Sendable in
                    guard let linked = try await link(found.anime, to: source), let listing = linked.listing(on: source)
                    else { return nil }
                    let fills = try await episodes(onSourceOf: listing).filter { $0.integerNumber.map(missing.contains) ?? false }
                    return fills.isEmpty ? nil : (linked, fills)
                }
            }
        let fill = await withTaskGroup(of: (anime: Anime, episodes: [Episode])?.self) { group in
            group.addTask { await firstSuccess(attempts, stagger: hedgeDelay, preferenceGrace: preferenceGrace).value }
            group.addTask {
                try? await Task.sleep(for: gapFillLimit)
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
        guard let fill else { return found }
        var anime = found.anime
        anime.merge(fill.anime)
        return (anime, filling(found.episodes, with: fill.episodes))
    }

    /// The longest the gaps are waited for before the list is shown as it is.
    static let gapFillLimit: Duration = .seconds(6)

    /// Whole episode numbers missing between a list's first and last (not before its first: a
    /// season numbered 25–48 on one site isn't missing 1–24).
    static func missingNumbers(in episodes: [Episode]) -> Set<Int> {
        let numbers = Set(episodes.compactMap(\.integerNumber))
        guard let first = numbers.min(), let last = numbers.max(), last > first, last - first < 10_000 else { return [] }
        return Set(first...last).subtracting(numbers)
    }

    /// `episodes` with each missing number taken from `fill` (once), in order.
    static func filling(_ episodes: [Episode], with fill: [Episode]) -> [Episode] {
        let missing = missingNumbers(in: episodes)
        var taken = Set<Int>()
        let extra = fill.filter { episode in
            guard let number = episode.integerNumber, missing.contains(number) else { return false }
            return taken.insert(number).inserted
        }
        return (episodes + extra).sorted { $0.sortKey < $1.sortKey }
    }

    /// How long a source gets before the next one is asked as well (see `firstSuccess`).
    static let hedgeDelay: Duration = .seconds(2.5)
    /// How long a preferred source that hasn't answered is still waited for once another has.
    static let preferenceGrace: Duration = .seconds(4)

    /// Returns the first success in the attempts' order (nil means "not here"): an earlier
    /// attempt wins even if a later one answers first, and nothing waits for a later one once an
    /// earlier one has succeeded. Also returns the errors, in order.
    ///
    /// Without `stagger` every attempt starts at once. With it, attempts start one at a time:
    /// the next one starts as soon as everything started so far has failed, or when the last
    /// one has had `stagger` without an answer (a hedge against a slow source), whichever
    /// comes first. A source that answers quickly is never doubled up; a slow one doesn't hold
    /// up the rest.
    ///
    /// With `preferenceGrace`, an earlier attempt that's still running gets only that long once
    /// a later one has answered; then the later answer is used. Without it an earlier attempt is
    /// always waited for (up to its own timeouts: a host that hangs held a stream up for 39 s).
    static func firstSuccess<T: Sendable>(_ attempts: [@Sendable () async throws -> T?],
                                          stagger: Duration? = nil,
                                          preferenceGrace: Duration? = nil) async -> (value: T?, errors: [any Error]) {
        guard !attempts.isEmpty else { return (nil, []) }
        return await withTaskGroup(of: AttemptEvent<T>.self) { group in
            var results = [Result<T?, any Error>?](repeating: nil, count: attempts.count)
            var started = 0
            var next = 0 // the first attempt that hasn't settled without a value
            var graceStarted = false

            func bestAnswer() -> T? {
                for result in results {
                    if case .success(let value?)? = result { return value }
                }
                return nil
            }

            func launch(_ group: inout TaskGroup<AttemptEvent<T>>) {
                let index = started
                let attempt = attempts[index]
                started += 1
                group.addTask {
                    do {
                        return .settled(index, .success(try await attempt()))
                    } catch {
                        return .settled(index, .failure(error))
                    }
                }
                if let stagger, started < attempts.count {
                    let upcoming = started
                    group.addTask {
                        try? await Task.sleep(for: stagger)
                        return .hedge(upcoming)
                    }
                }
            }

            func errors() -> [any Error] {
                results.compactMap { result -> (any Error)? in
                    if case .failure(let error)? = result { return error }
                    return nil
                }
            }

            if stagger == nil {
                while started < attempts.count { launch(&group) }
            } else {
                launch(&group)
            }

            while let event = await group.next() {
                switch event {
                case .hedge(let index):
                    // the last one is taking a while: start the next alongside it
                    if index == started, started < attempts.count, !Task.isCancelled { launch(&group) }
                case .grace:
                    // the earlier attempts had their chance: go with the best answer so far
                    if let value = bestAnswer() {
                        group.cancelAll()
                        return (value, errors())
                    }
                case .settled(let index, let result):
                    results[index] = result
                    while next < results.count, let settled = results[next] {
                        if case .success(let value?) = settled {
                            group.cancelAll()
                            return (value, errors())
                        }
                        next += 1
                    }
                    if next == attempts.count {
                        group.cancelAll() // pending hedge timers
                        return (nil, errors())
                    }
                    // a later attempt answered while an earlier one is still out: give it a moment
                    if let preferenceGrace, !graceStarted, bestAnswer() != nil {
                        graceStarted = true
                        group.addTask {
                            try? await Task.sleep(for: preferenceGrace)
                            return .grace
                        }
                    }
                    // everything started so far came up empty: don't wait for the timer
                    if next == started, started < attempts.count, !Task.isCancelled { launch(&group) }
                }
            }
            return (nil, errors())
        }
    }

    @concurrent
    private static func episodes(onSourceOf listing: Anime) async throws -> [Episode] {
        switch listing.source {
        case .hianime: try await HiAnime.shared.episodes(for: listing)
        case .miruro: try await Miruro.shared.episodes(for: listing)
        case .animeheaven: try await AnimeHeaven.shared.episodes(for: listing)
        case .animegg: try await AnimeGG.shared.episodes(for: listing)
        }
    }

    // MARK: Streams

    /// The episode's stream, kept for a few minutes and shared with a request already running, so
    /// the show page can fetch the Resume episode ahead of the tap (and the player the next one
    /// near the end). `fresh` skips what's kept (a kept link that stopped working).
    @concurrent
    static func stream(for episode: Episode, of anime: Anime, mode: AudioMode, fresh: Bool = false) async throws -> StreamInfo {
        let key = streamKey(episode, anime, mode)
        let info = try await StreamStore.shared.stream(key: key, fresh: fresh) {
            try await resolveStream(for: episode, of: anime, mode: mode)
        }
        if anime.malID == nil, let malID = info.malID { MALIDMemo.shared.store(malID, for: anime.id) }
        return info
    }

    /// The source is part of the key: after switching source, the other source's stream from a
    /// few minutes ago must not come back.
    static func streamKey(_ episode: Episode, _ anime: Anime, _ mode: AudioMode) -> String {
        "\(anime.id)|\(episode.source.rawValue)|\(episode.number)|\(mode.rawValue)"
    }

    /// The same episode on `target`, chosen by hand (in the player, when one source's copy has no
    /// subtitles, say): no falling back to other sources. Returns the stream, `target`'s episode
    /// list (so next and previous carry on there) and the show with the link learned.
    @concurrent
    static func stream(on target: Source, for episode: Episode, of anime: Anime,
                       mode: AudioMode) async throws -> (info: StreamInfo, episodes: [Episode], anime: Anime) {
        guard mode == .sub || target.hasDub else {
            throw ProviderError.unavailable("\(target.name) has no dubs.")
        }
        guard let linked = try await link(anime, to: target), let listing = linked.listing(on: target) else {
            throw ProviderError.unavailable("\(target.name) doesn’t have this show.")
        }
        var list = try await episodes(onSourceOf: listing)
        guard let match = list.first(where: { $0.isSameNumber(as: episode) }) else {
            throw ProviderError.unavailable("\(target.name) doesn’t have episode \(episode.number).")
        }
        if let malID = linked.malID ?? anime.malID ?? MALIDMemo.shared.malID(for: anime.id),
           let guide = EpisodeGuide.cached(malID: malID),
           let combined = EpisodeGuide.combine(list, with: guide, today: EpisodeGuide.today, guideOnlySource: target) {
            list = combined
        }
        let info = try await StreamStore.shared.stream(key: streamKey(match, linked, mode), fresh: false) {
            try await stream(match, on: listing, mode: mode)
        }
        return (info, list, linked)
    }

    /// The episode's stream from its own source; failing that, the MAL-keyed player hianime
    /// embeds (any show with a MAL id); failing that, the same episode number on another source.
    ///
    /// The steps are hedged (see `firstSuccess`): if the episode's own source hasn't answered in
    /// a few seconds the next is asked too, but an answer from an earlier step still wins.
    @concurrent
    private static func resolveStream(for episode: Episode, of anime: Anime, mode: AudioMode) async throws -> StreamInfo {
        let (found, failures) = await firstSuccess(streamAttempts(for: episode, of: anime, mode: mode),
                                                   stagger: streamHedgeDelay, preferenceGrace: preferenceGrace)
        try Task.checkCancellation()
        if let found { return found }
        let errors = failures.filter { !($0 is CancellationError) }
        // a sub/dub that doesn't exist anywhere says so; otherwise the first failure explains best
        if !errors.isEmpty, errors.allSatisfy({ ($0 as? ProviderError) == .noSources(mode) }) {
            throw ProviderError.noSources(mode)
        }
        throw errors.first ?? ProviderError.noSources(mode)
    }

    /// A stream resolve is several requests (server list, embed page, playlist), so a source gets
    /// a little longer than for an episode list before the next is asked.
    static let streamHedgeDelay: Duration = .seconds(3.5)

    /// Where to look for an episode's stream, in order: its own source, the MAL-keyed player, then
    /// the same episode number on every other source (that has dubs, for a dub).
    static func streamAttempts(for episode: Episode, of anime: Anime,
                               mode: AudioMode) -> [@Sendable () async throws -> StreamInfo?] {
        streamPlan(for: episode, of: anime, mode: mode).map(\.attempt)
    }

    /// `streamAttempts` with a name for each step (what the tests check the order by).
    ///
    /// hianime's server list only ever points at the MAL-keyed player (the same
    /// `…/stream/mal/<id>/<episode>` it lists), so for a hianime episode whose show's MAL id is
    /// known (learned on its first play) that player goes first: one request fewer for every
    /// later play, resume and next episode. The server list stays next, for a show whose
    /// numbering differs.
    static func streamPlan(for episode: Episode, of anime: Anime,
                           mode: AudioMode) -> [(name: String, attempt: @Sendable () async throws -> StreamInfo?)] {
        var plan: [(name: String, attempt: @Sendable () async throws -> StreamInfo?)] = []
        var own: (@Sendable () async throws -> StreamInfo?)?
        if let listing = anime.listing(on: episode.source) {
            if !episode.isGuideOnly {
                own = { @Sendable in try await stream(episode, on: listing, mode: mode) }
            } else if episode.source == .miruro {
                // Miruro plays any episode by its number
                let byNumber = Episode(id: episode.number, number: episode.number, source: .miruro)
                own = { @Sendable in try await stream(byNumber, on: listing, mode: mode) }
            }
            // otherwise the source doesn't list it (that's why it's guide-only): don't ask it
        }
        var malPlayer: (@Sendable () async throws -> StreamInfo?)?
        // the show's MAL id, or the one an earlier stream of it revealed this session
        if let malID = anime.malID ?? MALIDMemo.shared.malID(for: anime.id), let number = episode.integerNumber {
            malPlayer = { @Sendable in try await HiAnime.shared.stream(malID: malID, episode: number, mode: mode) }
        }
        if episode.source == .hianime, let malPlayer {
            plan.append(("MAL player", malPlayer))
            if let own { plan.append((episode.source.name, own)) }
        } else {
            if let own { plan.append((episode.source.name, own)) }
            if let malPlayer { plan.append(("MAL player", malPlayer)) }
        }
        for source in order(for: anime, preferring: preferredSource)
        where source != episode.source && (mode == .sub || source.hasDub) {
            plan.append((source.name, {
                guard let linked = try await link(anime, to: source), let listing = linked.listing(on: source) else { return nil }
                let match: Episode?
                switch source {
                case .miruro:
                    match = Episode(id: episode.number, number: episode.number, source: .miruro)
                default:
                    match = try await episodes(onSourceOf: listing).first { $0.isSameNumber(as: episode) }
                }
                guard let match else { return nil }
                return try await stream(match, on: listing, mode: mode)
            }))
        }
        return plan
    }

    @concurrent
    private static func stream(_ episode: Episode, on listing: Anime, mode: AudioMode) async throws -> StreamInfo {
        var info: StreamInfo
        switch listing.source {
        case .hianime: info = try await HiAnime.shared.stream(for: episode, mode: mode)
        case .miruro: info = try await Miruro.shared.stream(for: episode, of: listing, mode: mode)
        case .animeheaven: info = try await AnimeHeaven.shared.stream(for: episode, mode: mode)
        case .animegg: info = try await AnimeGG.shared.stream(for: episode, mode: mode)
        }
        info.source = listing.source
        return info
    }

    /// `preferring` first if the show is (or may be) there, then the show's known sources, then the rest.
    static func order(for anime: Anime, preferring: Source) -> [Source] {
        var order = [preferring]
        for source in anime.sources + Source.allCases where !order.contains(source) {
            order.append(source)
        }
        return order
    }
}

/// Resolved streams for five minutes (stream links can be signed and expire), and requests in
/// flight, so a second ask for the same episode waits for the first instead of starting over.
actor StreamStore {
    static let shared = StreamStore()
    private var kept: [String: (info: StreamInfo, date: Date)] = [:]
    private var running: [String: Task<StreamInfo, any Error>] = [:]

    func stream(key: String, fresh: Bool,
                resolve: @escaping @Sendable () async throws -> StreamInfo) async throws -> StreamInfo {
        if !fresh, let hit = kept[key], Date.now.timeIntervalSince(hit.date) < 300 {
            var info = hit.info
            info.fromCache = true
            return info
        }
        if !fresh, let task = running[key] { return try await task.value }
        let task = Task { try await resolve() }
        running[key] = task
        defer { if running[key] == task { running[key] = nil } }
        let info = try await task.value
        kept[key] = (info, .now)
        return info
    }
}

/// MAL ids revealed by streams (hianime's player URLs carry them), by show, for this run: the
/// next stream of the show goes straight to the MAL-keyed player, before the id has reached the
/// show itself through history.
nonisolated final class MALIDMemo: @unchecked Sendable {
    static let shared = MALIDMemo()
    private let lock = NSLock()
    private var ids: [String: Int] = [:]

    func malID(for showID: String) -> Int? {
        lock.withLock { ids[showID] }
    }

    func store(_ malID: Int, for showID: String) {
        lock.withLock { ids[showID] = malID }
    }

    func forget(_ showID: String) {
        lock.withLock { ids[showID] = nil }
    }
}

/// Cross-source matches found during this run (a miss is remembered for ten minutes).
nonisolated private final class LinkCache: @unchecked Sendable {
    static let shared = LinkCache()
    private let lock = NSLock()
    private var entries: [String: (anime: Anime?, date: Date)] = [:]

    /// `.some(nil)` means "looked, not there".
    func lookup(_ id: String, _ source: Source) -> Anime?? {
        lock.withLock {
            guard let entry = entries["\(id)|\(source.rawValue)"] else { return nil }
            if entry.anime == nil, Date.now.timeIntervalSince(entry.date) > 600 { return nil }
            return .some(entry.anime)
        }
    }

    func store(_ anime: Anime?, for id: String, _ source: Source) {
        lock.withLock { entries["\(id)|\(source.rawValue)"] = (anime, .now) }
    }
}

/// What `Catalog.firstSuccess` hears from its child tasks.
nonisolated enum AttemptEvent<T: Sendable>: Sendable {
    case settled(Int, Result<T?, any Error>)
    /// The hedge timer for the attempt at this index.
    case hedge(Int)
    /// The time an earlier attempt gets once a later one has answered is up.
    case grace
}
