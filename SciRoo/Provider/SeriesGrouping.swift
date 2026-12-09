import Foundation

// Search lists a series once. The sources list every season, movie, special and dub as a show
// of its own; AniList knows which belong together (sequels and prequels, and the movies,
// specials, side stories, recaps and spin-offs hung off them: what a show page lists), so a
// search asks it once, alongside the sources, and folds each series into one result. That result shows the series as the search names it (its first season, or
// the season or movie searched for), with that listing's own poster, and opens where you left
// off; the others are a tap away in its page's seasons row.

/// What AniList finds for a search: its shows, and the series each belongs to.
nonisolated struct SeriesIndex: Sendable, Equatable {
    nonisolated struct Show: Sendable, Equatable {
        let anilistID: Int
        let malID: Int?
        /// `Anime.matchKey` of its English and romaji titles and synonyms.
        let keys: Set<String>
        /// AniList's format: TV, TV_SHORT, ONA, MOVIE, OVA, SPECIAL, MUSIC.
        let format: String?
        /// yyyymmdd, unknown parts high so they sort last.
        let start: Int
        /// The series: the same for every show those relations connect.
        var series: Int
        /// Its AniList cover: for a listing that has no poster of its own.
        var cover: URL? = nil
        /// Whether it's one of the series' seasons, when the answer says (an ONA is when it
        /// continues a TV series; a side-story ONA, like Frieren's mini-anime, is a special).
        var season: Bool? = nil

        var isSeason: Bool { season ?? ["TV", "TV_SHORT", "ONA"].contains(format ?? "") }
    }

    var shows: [Show]

    /// The show a search result is: by MAL id when the source gave one, else by a shared title
    /// (its own title before its other names, which can be shared), never one whose MAL id
    /// differs from the result's.
    func show(for anime: Anime, keys: Set<String>) -> Show? {
        if let mal = anime.malID, let match = shows.first(where: { $0.malID == mal }) { return match }
        let matches = shows.filter { show in
            !show.keys.isDisjoint(with: keys) && (anime.malID == nil || show.malID == nil || show.malID == anime.malID)
        }
        let own = Anime.matchKey(anime.title)
        return matches.first { $0.keys.contains(own) } ?? matches.first
    }
}

/// One search result: a show, or a series of them shown as one.
nonisolated struct SeriesHit: Identifiable, Sendable, Equatable {
    /// What the result shows (its title and poster): the series' first season, or the season or
    /// movie the search names.
    var face: Anime
    /// What it opens: the same, or the season of it you watched last.
    var anime: Anime
    /// Every result that's part of the same series, both of those included, in search order.
    var members: [Anime]
    /// "3 seasons · Movie", when the series is more than one show.
    var summary: String?
    /// "Season 2", when it opens on a later season than its face shows.
    var continues: String?
    /// The face's MAL id, when AniList matched it (its series poster needs no lookup then).
    var faceMalID: Int?
    /// What the card's called: the series' name ("Jujutsu Kaisen", not "… (TV)" or "… Season
    /// 2"), unless the search named a season or movie.
    var title: String

    init(face: Anime, anime: Anime? = nil, members: [Anime]? = nil, summary: String? = nil, continues: String? = nil,
         faceMalID: Int? = nil, title: String? = nil) {
        self.face = face
        self.anime = anime ?? face
        self.members = members ?? [face]
        self.summary = summary
        self.continues = continues
        self.faceMalID = faceMalID
        self.title = title ?? face.title
    }

    /// Whether a search names a season or movie ("frieren season 2", "jujutsu kaisen 0 movie").
    static func namesASeason(_ query: String) -> Bool {
        Anime.matchKey(query).split(separator: " ").contains { word in
            ["season", "part", "cour", "final", "movie", "film", "ova", "special", "specials", "ii", "iii", "iv"].contains(word)
                || word.range(of: #"^\d+(st|nd|rd|th)$"#, options: .regularExpression) != nil
        }
    }

    var id: String { face.id }
}

nonisolated enum SeriesGrouping {
    // MARK: AniList

    /// AniList's answer for a search, kept ten minutes; nil when it can't be reached (then
    /// only a source's separate dub listings are folded, see `group`). Results show meanwhile.
    @concurrent
    static func index(for query: String) async -> SeriesIndex? {
        let key = Anime.matchKey(query)
        guard !key.isEmpty else { return nil }
        if let kept = cache.value(for: key) { return kept }
        // the person is searching: as pressing as a show page (the minute's reserve is theirs too)
        guard let data = try? await ShowInfoProvider.query(searchQuery, variables: ["search": query], timeout: 6),
              let index = parseIndex(data)
        else { return nil }
        cache.store(index, for: key)
        return index
    }

    static let searchQuery = "query ($search: String) { Page(perPage: 25) { media(search: $search, type: ANIME, sort: SEARCH_MATCH) { id idMal format episodes title { english romaji } synonyms startDate { year month day } coverImage { extraLarge large } relations { edges { relationType node { id type format title { english romaji } } } } } } }"

    private static let cache = TimedCache<SeriesIndex>(lifetime: 600, limit: 40)

    /// `Page.media` → shows, each with its series: shows linked by sequel or prequel edges,
    /// directly or through a show the page doesn't list, are one series.
    static func parseIndex(_ data: Data) -> SeriesIndex? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let page = (root["data"] as? [String: Any])?["Page"] as? [String: Any],
              let media = page["media"] as? [[String: Any]]
        else { return nil }
        var parent: [Int: Int] = [:]
        func find(_ id: Int) -> Int {
            var id = id
            while let up = parent[id], up != id { id = up }
            return id
        }
        func join(_ a: Int, _ b: Int) {
            if parent[a] == nil { parent[a] = a }
            if parent[b] == nil { parent[b] = b }
            let ra = find(a), rb = find(b)
            if ra != rb { parent[max(ra, rb)] = min(ra, rb) }
        }
        var shows: [SeriesIndex.Show] = []
        for object in media {
            guard let id = object["id"] as? Int else { continue }
            join(id, id)
            let related = ShowInfoProvider.neighbours(of: object, types: ShowInfoProvider.franchiseRelations)
                .union(ShowInfoProvider.sameNamed(of: object, names: ShowInfoProvider.seriesNames(of: object)))
            for neighbour in related { join(id, neighbour) }
            let titles = object["title"] as? [String: Any]
            let names = [titles?["english"], titles?["romaji"]].compactMap { $0 as? String }
                + (object["synonyms"] as? [String] ?? [])
            let start = object["startDate"] as? [String: Any]
            let cover = object["coverImage"] as? [String: Any]
            let ymd = ((start?["year"] as? Int) ?? 9999) * 10000 + ((start?["month"] as? Int) ?? 99) * 100
                + ((start?["day"] as? Int) ?? 99)
            let format = object["format"] as? String
            shows.append(.init(anilistID: id, malID: object["idMal"] as? Int,
                               keys: Set(names.map(Anime.matchKey).filter { !$0.isEmpty }),
                               format: format, start: ymd, series: id,
                               cover: ((cover?["extraLarge"] ?? cover?["large"]) as? String).flatMap { URL(string: $0) },
                               season: isSeason(format: format, media: object)))
        }
        for index in shows.indices { shows[index].series = find(shows[index].anilistID) }
        return SeriesIndex(shows: shows)
    }

    /// TV and TV shorts are seasons; an ONA (a web series) is too, unless it's a side story of
    /// another show (Frieren's mini-anime) or a single episode (One Piece's "MONSTERS").
    static func isSeason(format: String?, media: [String: Any]) -> Bool {
        switch format {
        case "TV", "TV_SHORT": return true
        case "ONA":
            guard media["episodes"] as? Int != 1 else { return false }
            return ShowInfoProvider.neighbours(of: media, types: ["PARENT"]).isEmpty
        default: return false
        }
    }

    // MARK: Grouping (pure, covered by unit tests)

    /// Folds `results` (the combined search, best first) into one hit per series, each where
    /// its best-placed show was. Results are one series when AniList says so; a result AniList
    /// doesn't know joins the one whose title it shares once "Season 2", "Part 2", "Movie" or
    /// "(Dub)" is set aside (without AniList, only "(Dub)": a season with no page listing its
    /// seasons would be lost). `watched` ranks shows in history, most recent 0.
    static func group(_ results: [Anime], index: SeriesIndex?, query: String,
                      watched: (Anime) -> Int? = { _ in nil }, tvdb: (Anime) -> Int? = { _ in nil }) -> [SeriesHit] {
        let count = results.count
        let cardTitle = { (face: Anime) in SeriesHit.namesASeason(query) ? face.title : SeriesFolding.seriesTitle(face.title) }
        guard count > 1 else {
            return results.map { anime in
                var anime = anime
                let show = show(for: anime, keys: anime.matchKeys, in: index)
                if anime.poster == nil { anime.poster = show?.cover }
                return SeriesHit(face: anime, faceMalID: show?.malID, title: cardTitle(anime))
            }
        }
        let keys = results.map(\.matchKeys)
        let shows = results.indices.map { show(for: results[$0], keys: keys[$0], in: index) }
        let bases = keys.map { Set($0.map { seriesKey($0, seasons: index != nil) }) }
        // a result's names and, when AniList knows it, AniList's (its romaji, English, synonyms)
        let names = results.indices.map { keys[$0].union(shows[$0]?.keys ?? []) }

        var parent = Array(0..<count)
        var seriesOf: [Int: Set<Int>] = [:] // group root → its AniList series
        for i in 0..<count { if let series = shows[i]?.series { seriesOf[i] = [series] } }
        func find(_ i: Int) -> Int {
            var i = i
            while parent[i] != i { i = parent[i] }
            return i
        }
        func join(_ a: Int, _ b: Int, force: Bool = false) {
            let ra = find(a), rb = find(b)
            guard ra != rb else { return }
            // never two series AniList tells apart, whatever their titles share (unless TheTVDB
            // says they're one)
            if !force, let sa = seriesOf[ra], let sb = seriesOf[rb], sa.isDisjoint(with: sb) { return }
            let (root, child) = (min(ra, rb), max(ra, rb))
            parent[child] = root
            seriesOf[root] = (seriesOf[root] ?? []).union(seriesOf[child] ?? [])
        }
        // TheTVDB's series first: one show, whatever AniList's links say (One Piece's pilot,
        // Black Clover's festival special, Dragon Ball Z's movies)
        let tvdbIDs = results.map(tvdb)
        for i in 0..<count {
            guard let id = tvdbIDs[i] else { continue }
            for j in (i + 1)..<count where tvdbIDs[j] == id { join(i, j, force: true) }
        }
        for i in 0..<count {
            for j in (i + 1)..<count {
                if let a = shows[i], let b = shows[j] {
                    if a.series == b.series { join(i, j) }
                } else if !bases[i].isDisjoint(with: bases[j]) {
                    join(i, j)
                } else if shows[i] != nil, isExtra(keys[j], of: keys[i]) {
                    join(i, j)
                } else if shows[j] != nil, isExtra(keys[i], of: keys[j]) {
                    join(i, j)
                }
            }
        }

        var order: [Int] = []
        var groups: [Int: [Int]] = [:]
        for i in 0..<count {
            let root = find(i)
            if groups[root] == nil { order.append(root) }
            groups[root, default: []].append(i)
        }

        let queryWords = Set(Anime.matchKey(query).split(separator: " ").map(String.init))
        /// Extra words in the closest of the show's names holding every word searched for;
        /// nil when none holds them all.
        func fit(_ i: Int) -> Int? {
            names[i].compactMap { key -> Int? in
                let words = key.split(separator: " ").map(String.init)
                return queryWords.isSubset(of: words) ? words.count - queryWords.count : nil
            }.min()
        }
        /// Whether the result's own title holds every word searched for (it's what the card shows).
        func titled(_ i: Int) -> Bool {
            queryWords.isSubset(of: Anime.matchKey(results[i].title).split(separator: " ").map(String.init))
        }
        /// A source's separate dub (or sub) listing: never the one a series opens on.
        func dubbed(_ i: Int) -> Bool {
            ["dub", "dubbed", "sub", "subbed"].contains(Anime.matchKey(results[i].title).split(separator: " ").last.map(String.init) ?? "")
        }

        /// A result with the site's own poster (its title-card art); AniList's cover only when
        /// the listing has none.
        func listed(_ i: Int) -> Anime {
            var anime = results[i]
            if anime.poster == nil { anime.poster = shows[i]?.cover }
            return anime
        }

        return order.map { root in
            let members = groups[root] ?? [root]
            guard members.count > 1 else {
                return SeriesHit(face: listed(root), faceMalID: shows[root]?.malID, title: cardTitle(results[root]))
            }
            // of the shows holding every word searched for: what the search names exactly, else
            // the first season; and to open, the one of those watched last, if any
            let named = members.filter { fit($0) != nil }
            let candidates = named.isEmpty ? members : named
            func best(_ watched: (Int) -> Int?) -> Int {
                candidates.min { a, b in
                    rank(a, watched(a), fit(a), dubbed(a), titled(a), shows[a])
                        .lexicographicallyPrecedes(rank(b, watched(b), fit(b), dubbed(b), titled(b), shows[b]))
                } ?? root
            }
            let face = best { _ in nil }
            let opens = best { watched(results[$0]) }
            return SeriesHit(face: listed(face), anime: listed(opens), members: members.map { results[$0] },
                             summary: summary(members.map { (results[$0], shows[$0]) }),
                             continues: opens == face ? nil : seasonLabel(results[opens], show: shows[opens]),
                             faceMalID: shows[face]?.malID, title: cardTitle(results[face]))
        }
    }

    /// In order: watched most recently; named exactly by the search; a season (before a movie,
    /// before a show AniList doesn't know); the earliest; the closest name; not a dub listing;
    /// titled with what was searched for; placed first.
    private static func rank(_ i: Int, _ watched: Int?, _ fit: Int?, _ dubbed: Bool, _ titled: Bool,
                             _ show: SeriesIndex.Show?) -> [Int] {
        [watched ?? Int.max,
         fit == 0 ? 0 : 1,
         show.map { $0.isSeason ? 0 : 1 } ?? 2,
         show?.start ?? Int.max,
         fit ?? Int.max,
         dubbed ? 1 : 0,
         titled ? 0 : 1,
         i]
    }

    /// The AniList show a result is: by its names; else by them without "(TV)" or "(Dub)";
    /// else, for a "… Movie", a movie AniList names without the word.
    static func show(for anime: Anime, keys: Set<String>, in index: SeriesIndex?) -> SeriesIndex.Show? {
        guard let index else { return nil }
        if let show = index.show(for: anime, keys: keys) { return show }
        let bare = Set(keys.map { seriesKey($0, seasons: false) })
        if bare != keys, let show = index.show(for: anime, keys: bare) { return show }
        let movie = Set(keys.compactMap(withoutMovieWord))
        if !movie.isEmpty, let show = index.show(for: anime, keys: movie), show.format == "MOVIE" { return show }
        return nil
    }

    /// A movie or special AniList doesn't know, of a series it does: its title is the series'
    /// name and then a movie's or special's ("One Piece Movie 1", "One Piece: Episode of
    /// Skypiea", "One Piece 3D: Strawhat Chase"). A title that only starts with the name ("Mobile
    /// Suit Gundam Wing") isn't enough: that can be a series of its own.
    static func isExtra(_ keys: Set<String>, of series: Set<String>) -> Bool {
        keys.contains { key in
            series.contains { name in
                guard name.count >= 4, key.hasPrefix(name + " ") else { return false }
                let rest = key.dropFirst(name.count + 1).split(separator: " ").map(String.init)
                return rest.contains { ["movie", "movies", "film", "films", "special", "specials", "ova", "ovas", "oad", "recap"].contains($0)
                    || $0.hasPrefix("3d") }
                    || zip(rest, rest.dropFirst()).contains { $0 == "episode" && $1 == "of" }
            }
        }
    }

    /// "Season 2", "Final Season" or "Movie", from AniList's format or the show's own title; nil
    /// when neither says.
    static func seasonLabel(_ anime: Anime, show: SeriesIndex.Show?) -> String? {
        if show?.format == "MOVIE" { return "Movie" }
        let words = Anime.matchKey(anime.title).split(separator: " ").map(String.init)
        guard let index = words.lastIndex(of: "season") else { return nil }
        if index + 1 < words.count, let number = Int(words[index + 1]) { return "Season \(number)" }
        if index > 0, words[index - 1] == "final" { return "Final Season" }
        return nil
    }

    /// "3 seasons · Movie · 2 specials": AniList's shows by kind. Only when AniList knows none
    /// of them, a result counts as a season when its title names one (two sources can name the
    /// same season differently, and a dub listing counts as nothing).
    static func summary(_ members: [(anime: Anime, show: SeriesIndex.Show?)]) -> String? {
        var seen = Set<Int>()
        var seasons = 0, movies = 0, specials = 0
        let known = members.contains { $0.show != nil }
        for (anime, show) in members where (show != nil) == known {
            if let show {
                guard seen.insert(show.anilistID).inserted else { continue }
                if show.isSeason { seasons += 1 } else if show.format == "MOVIE" { movies += 1 } else { specials += 1 }
            } else {
                let key = Anime.matchKey(anime.title)
                if seriesKey(key) != seriesKey(key, seasons: false) { seasons += 1 }
            }
        }
        guard seasons + movies + specials > 1 else { return nil }
        var parts: [String] = []
        if seasons > 0 { parts.append(seasons == 1 ? "1 season" : "\(seasons) seasons") }
        if movies > 0 { parts.append(movies == 1 ? "Movie" : "\(movies) movies") }
        if specials > 0 { parts.append(specials == 1 ? "Special" : "\(specials) specials") }
        return parts.joined(separator: " · ")
    }

    /// "jujutsu kaisen 0 movie" → "jujutsu kaisen 0" (and "… the movie" likewise); nil when the
    /// key doesn't end that way. Only for matching a show AniList lists as a movie.
    static func withoutMovieWord(_ key: String) -> String? {
        var words = key.split(separator: " ").map(String.init)
        guard words.count > 1, let last = words.last, ["movie", "film"].contains(last) else { return nil }
        words.removeLast()
        if words.count > 1, words.last == "the" { words.removeLast() }
        return words.joined(separator: " ")
    }

    /// A title key without what tells one show of a series from another: "season 2" ("2nd
    /// Season" reads that way already), "second season", "part 2" or "part II", "cour 2",
    /// "final season", a trailing "2" or "II", "movie", and a "(TV)", dub or sub marker; only
    /// the markers when `seasons` is false. Never strips a title down to nothing.
    static func seriesKey(_ key: String, seasons: Bool = true) -> String {
        var words = key.split(separator: " ").map(String.init)
        func dropThe() { if words.count > 1, words.last == "the" { words.removeLast() } }
        let romans: Set<String> = ["i", "ii", "iii", "iv", "v", "vi"]
        let ordinals: Set<String> = ["first", "second", "third", "fourth", "fifth", "sixth", "final"]
        while words.count > 1, let last = words.last {
            let previous = words[words.count - 2]
            if ["dub", "dubbed", "sub", "subbed", "uncensored", "tv"].contains(last) {
                words.removeLast()
            } else if !seasons {
                break
            } else if words.count > 2, ["season", "part", "cour"].contains(previous), Int(last) != nil || romans.contains(last) {
                words.removeLast(2)
            } else if words.count > 2, last == "season", ordinals.contains(previous) {
                words.removeLast(2)
                dropThe()
            } else if ["movie", "film"].contains(last) {
                words.removeLast()
                dropThe()
            } else if ["ii", "iii", "iv"].contains(last) || (words.count > 2 && ["2", "3", "4", "5", "6", "7", "8", "9"].contains(last)) {
                words.removeLast()
            } else {
                break
            }
        }
        return words.joined(separator: " ")
    }
}
