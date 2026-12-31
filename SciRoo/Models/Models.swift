import Foundation

// Value types are `nonisolated` so their Codable/Hashable conformances can be used from any
// context (the target defaults to MainActor isolation).

/// The sites the app scrapes. From ani-cli's history: hianime (5.1) and Miruro (5.2+, current);
/// allanime (v4) changed its API keys and anidb.app (5.0) redirects to an unrelated site. Added
/// from other maintained scrapers (Aniyomi's extensions), checked on 2026-12-07: AnimeHeaven
/// (MP4, burned-in English subtitles) and AnimeGG (MP4, sub and dub, up to 1080p).
nonisolated enum Source: String, Codable, CaseIterable, Identifiable, Sendable {
    case hianime, miruro, animeheaven, animegg

    var id: String { rawValue }
    var name: String {
        switch self {
        case .hianime: "HiAnime"
        case .miruro: "Miruro"
        case .animeheaven: "AnimeHeaven"
        case .animegg: "AnimeGG"
        }
    }
    var defaultHost: String {
        switch self {
        case .hianime: "hianime.fm" // hianime.at redirects here; starting here saves new installs that round trip
        case .miruro: "miruro.cx"
        case .animeheaven: "animeheaven.me"
        case .animegg: "www.animegg.org"
        }
    }
    /// Whether the source has English dubs at all.
    var hasDub: Bool { self != .animeheaven }
    /// Its sub's subtitles are part of the picture (no track to load, nothing to fail).
    var burnsInSubtitles: Bool { self == .animeheaven || self == .animegg }
}

/// The same show on another source.
nonisolated struct SourceLink: Codable, Hashable, Sendable {
    let source: Source
    let id: String
    var path: String?
}

nonisolated struct Anime: Identifiable, Hashable, Codable, Sendable {
    /// Stable and unique across sources: the hianime slug ("some-show-12345") or
    /// "miruro:<AniList id>" (Miruro's own ids can change, so history keys on AniList like ani-cli).
    let id: String
    let title: String
    var source: Source
    /// Where the source serves the show, when that differs from `id` (Miruro's watch id).
    var path: String?
    /// MyAnimeList id, when the source lists it; AniSkip needs it.
    var malID: Int?
    /// Cover art, when the listing it came from had one.
    var poster: URL?
    /// The same show on the other sources it's been matched with.
    var links: [SourceLink]
    /// Other names (romaji, English) used to match the show across sources.
    var altTitles: [String]

    init(id: String, title: String, source: Source = .hianime, path: String? = nil,
         malID: Int? = nil, poster: URL? = nil, links: [SourceLink] = [], altTitles: [String] = []) {
        self.id = id
        self.title = title
        self.source = source
        self.path = path
        self.malID = malID
        self.poster = poster
        self.links = links
        self.altTitles = altTitles
    }

    private enum CodingKeys: String, CodingKey { case id, title, source, path, malID, poster, links, altTitles }

    /// History saved before sources existed has neither `source` nor `path`: it's hianime.
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        title = try container.decode(String.self, forKey: .title)
        source = try container.decodeIfPresent(Source.self, forKey: .source) ?? .hianime
        path = try container.decodeIfPresent(String.self, forKey: .path)
        malID = try container.decodeIfPresent(Int.self, forKey: .malID)
        poster = try container.decodeIfPresent(URL.self, forKey: .poster)
        links = try container.decodeIfPresent([SourceLink].self, forKey: .links) ?? []
        altTitles = try container.decodeIfPresent([String].self, forKey: .altTitles) ?? []
    }

    /// Every source known to have the show, its own first.
    var sources: [Source] {
        [source] + links.map(\.source).filter { $0 != source }
    }

    /// The show as `target` lists it, when it's on that source.
    func listing(on target: Source) -> Anime? {
        if target == source { return self }
        guard let link = links.first(where: { $0.source == target }) else { return nil }
        return Anime(id: link.id, title: title, source: target, path: link.path, malID: malID,
                     poster: poster, altTitles: altTitles)
    }

    /// Adds `other` (the same show on another source) as a link, filling in what this one lacks.
    mutating func merge(_ other: Anime) {
        if other.source != source, !links.contains(where: { $0.source == other.source }) {
            links.append(SourceLink(source: other.source, id: other.id, path: other.path))
        }
        for link in other.links where link.source != source && !links.contains(where: { $0.source == link.source }) {
            links.append(link)
        }
        if malID == nil { malID = other.malID }
        if poster == nil { poster = other.poster }
        for name in [other.title] + other.altTitles where name != title && !altTitles.contains(name) {
            altTitles.append(name)
        }
    }

    /// Normalized names for matching ("Frieren: Beyond Journey's End" → "frieren beyond journeys end").
    var matchKeys: Set<String> {
        Set(([title] + altTitles).map(Anime.matchKey).filter { !$0.isEmpty })
    }

    /// Lowercased, without accents, letters and numbers only, single-spaced; "&" reads "and"
    /// and "2nd Season" reads "season 2". One pass over the scalars (it runs for every title in
    /// every search answer).
    static func matchKey(_ name: String) -> String {
        let folded = name.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: nil)
        var words: [String] = []
        var word = String.UnicodeScalarView()
        func endWord() {
            if !word.isEmpty { words.append(String(word)) }
            word = String.UnicodeScalarView()
        }
        for scalar in folded.unicodeScalars {
            if scalar == "&" {
                endWord()
                words.append("and")
            } else if apostrophes.contains(scalar) {
                // part of the word: "Journey's" is "journeys" (a site may write "Journeys")
                continue
            } else if isLetterOrNumber(scalar) {
                word.append(scalar)
            } else {
                endWord()
            }
        }
        endWord()
        // "2nd Season" and "Season 2" are the same season
        var index = 0
        while index + 1 < words.count {
            if words[index + 1] == "season", let number = ordinalNumber(words[index]) {
                words[index] = "season"
                words[index + 1] = number
                index += 2
            } else {
                index += 1
            }
        }
        return words.joined(separator: " ")
    }

    private static let apostrophes: Set<Unicode.Scalar> = ["'", "\u{2019}", "\u{2018}", "`", "\u{00B4}", "\u{02BC}"]

    private static func isLetterOrNumber(_ scalar: Unicode.Scalar) -> Bool {
        if scalar.isASCII {
            return (scalar >= "a" && scalar <= "z") || (scalar >= "A" && scalar <= "Z") || (scalar >= "0" && scalar <= "9")
        }
        switch scalar.properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter,
             .decimalNumber, .letterNumber, .otherNumber:
            return true
        default:
            return false
        }
    }

    /// "2nd" → "2" (also "1st", "3rd", "4th"); nil for anything else.
    private static func ordinalNumber(_ word: String) -> String? {
        guard word.count > 2, ["st", "nd", "rd", "th"].contains(String(word.suffix(2))) else { return nil }
        let digits = word.dropLast(2)
        return digits.allSatisfy(\.isASCII) && digits.allSatisfy(\.isNumber) ? String(digits) : nil
    }
}

nonisolated struct Episode: Identifiable, Hashable, Codable, Sendable {
    let id: String      // hianime episode id; the episode number on Miruro
    let number: String  // "1", "12.5", ...
    /// The source the id belongs to.
    var source: Source = .hianime
    /// From the episode guide (see `EpisodeGuide`), when the show is in it.
    var title: String? = nil
    /// `YYYY-MM-DD`, as the guide gives it.
    var airDate: String? = nil
    var thumbnail: URL? = nil
    /// A line or two about the episode.
    var overview: String? = nil
    /// Minutes.
    var runtime: Int? = nil
    /// Out of 10.
    var rating: Double? = nil

    /// Listed by the episode guide but by no source yet: plays by its number (the MAL-keyed
    /// player, or another source's episode with that number).
    var isGuideOnly: Bool { id.hasPrefix(Self.guidePrefix) }

    /// An episode the guide lists and the source doesn't. Its id is unique like any other
    /// (lists are drawn by id: hundreds sharing one drew as one cell and hundreds of blanks).
    static func guideOnly(number: Int, source: Source) -> Episode {
        Episode(id: guidePrefix + String(number), number: String(number), source: source)
    }

    static let guidePrefix = "guide:"

    /// Unique within any list of a show's episodes, whatever the sources' ids: what lists are
    /// drawn by.
    var listID: String { "\(source.rawValue)|\(id)|\(number)" }

    /// Same episode, whatever the source ("1" and "1.0" match).
    func isSameNumber(as other: Episode) -> Bool {
        if let a = Double(number), let b = Double(other.number) { return a == b }
        return number == other.number
    }

    /// Numeric value used for ordering ("12.5" sorts between 12 and 13).
    var sortKey: Double { Double(number) ?? .greatestFiniteMagnitude }
    /// Whole episode number, used by AniSkip (which has no half episodes).
    var integerNumber: Int? { Int(number) }
}

nonisolated enum AudioMode: String, CaseIterable, Codable, Identifiable, Sendable {
    case sub, dub
    var id: String { rawValue }
    var label: String { self == .sub ? "Sub" : "Dub" }
    var toggled: AudioMode { self == .sub ? .dub : .sub }
}

nonisolated struct StreamVariant: Identifiable, Hashable, Sendable {
    let height: Int
    let width: Int
    let bandwidth: Int
    let url: URL
    var id: URL { url }
    var label: String { height > 0 ? "\(height)p" : "Default" }
}

nonisolated struct SubtitleTrack: Identifiable, Hashable, Sendable {
    let label: String
    let url: URL
    let isDefault: Bool
    var id: URL { url }
}

nonisolated struct StreamInfo: Sendable {
    let master: URL
    let variants: [StreamVariant]   // best first
    let referer: String             // may be empty
    let subtitles: [SubtitleTrack]
    /// MyAnimeList id (from the embed URL or the source's listing); used for AniSkip intro/outro times.
    let malID: Int?
    /// Some Miruro servers also check `Origin`.
    var origin: String? = nil
    /// The source that answered (the player says so when it isn't the show's usual one).
    var source: Source = .hianime
    /// The server it came from, when the source names several.
    var server: String? = nil
    /// Other servers that answered, best first; the player moves on to them if this one fails.
    var fallbacks: [StreamInfo] = []
    /// Fetched a few minutes ago (see `StreamStore`): if it doesn't play, fetch it again.
    var fromCache = false
    /// The audio tracks its playlist declares (none when the audio is inside the video): a dub's
    /// copy carries the Japanese and the English, a sub's own copy neither.
    var audioTracks: [AudioLanguage.Track] = []
    /// A download, played from the phone (a file, or a stream served on its loopback).
    var offline = false
    /// The same episode's subtitles as every server of the source lists them, whether or not the
    /// server itself plays: one may have the styled file the others only have converted (see
    /// `Subtitles.styled`).
    var otherSubtitles: [SubtitleOffer] = []

    var isOffline: Bool { offline || master.isFileURL }

    /// The track tried first (see `Subtitles.ranked`): English dialogue, the default one first.
    var subtitleURL: URL? { Subtitles.ranked(subtitles).first?.url }

    /// Headers the stream host expects (ani-cli passes them with `--referrer` / `-H`).
    var httpHeaders: [String: String] {
        var headers: [String: String] = [:]
        if !referer.isEmpty { headers["Referer"] = referer }
        if let origin, !origin.isEmpty { headers["Origin"] = origin }
        return headers
    }
}

/// Subtitle tracks one server lists, and the headers its hosts want.
nonisolated struct SubtitleOffer: Sendable {
    let tracks: [SubtitleTrack]
    let headers: [String: String]
}

nonisolated struct HistoryEntry: Codable, Identifiable, Hashable, Sendable {
    var anime: Anime
    var lastEpisode: String
    var mode: AudioMode
    var updated: Date
    /// The source you picked for this show (on its page or in the player); resuming uses it.
    /// Automatic fallbacks don't set it.
    var chosenSource: Source? = nil
    var id: String { anime.id }
}

nonisolated struct EpisodeProgress: Codable, Hashable, Sendable {
    var position: Double
    var duration: Double

    var fraction: Double { duration > 0 ? min(max(position / duration, 0), 1) : 0 }
    /// Within the last 90 seconds (credits) counts as watched.
    var isFinished: Bool { duration > 0 && position >= duration - 90 }
    /// Worth offering to resume: past the cold open and not finished.
    var isResumable: Bool { position > 15 && !isFinished }
}

/// A request to open the player, passed to `fullScreenCover(item:)`.
nonisolated struct PlayerRequest: Identifiable, Hashable, Sendable {
    var anime: Anime
    /// Can change in the player: switching source carries on with that source's list.
    var episodes: [Episode]
    let startIndex: Int
    let mode: AudioMode
    /// This time of asking: a player screen that SwiftUI builds again (when the window rotates
    /// or resizes) carries on with the same playback (see `PlayerSessions`).
    let session = UUID()
    var id: String {
        let episode = episodes.indices.contains(startIndex) ? episodes[startIndex].id : ""
        return "\(anime.id)#\(episode)#\(mode.rawValue)"
    }
}

nonisolated enum LoadPhase: Equatable, Sendable {
    case idle, loading, loaded, failed(ProviderError)
}

nonisolated extension ProviderError {
    init(_ error: any Error) {
        if let known = error as? ProviderError {
            self = known
            return
        }
        if Self.isCertificateProblem(error) {
            // not connected to, and rightly: said plainly, without iOS's paragraph
            let host = (error as? URLError)?.failingURL?.host() ?? "The site"
            self = .unavailable("\(host) couldn’t be reached securely. This network may be blocking it: try another, or its filter’s settings.")
            return
        }
        // iOS's messages end in a full stop, and so does ours
        var message = error.localizedDescription
        while message.last == "." { message.removeLast() }
        self = .network(message)
    }

    /// Something other than the site answered for it: nearly always a router's or a network's
    /// filter putting its own page in the way (the site's own certificate gone wrong is rare).
    static func isCertificateProblem(_ error: any Error) -> Bool {
        let codes: Set<URLError.Code> = [.serverCertificateUntrusted, .serverCertificateHasBadDate,
                                         .serverCertificateNotYetValid, .serverCertificateHasUnknownRoot]
        return (error as? URLError).map { codes.contains($0.code) } ?? false
    }
}

/// "1:02:03" or "2:03" for a position in seconds.
nonisolated enum TimeFormat {
    static func string(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "--:--" }
        let total = Int(seconds.rounded(.down))
        let hours = total / 3600, minutes = (total % 3600) / 60, secs = total % 60
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, secs)
            : String(format: "%d:%02d", minutes, secs)
    }
}
