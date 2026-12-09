import Foundation

/// Browsing lists a series once, as search does: the sites' lists (trending, top airing, a
/// genre) carry each season of a show as its own entry, and here a list's entries of one series
/// become one, where its first was, titled by the series. Which entries are one series comes
/// from TheTVDB (which keeps a show's seasons under one series) once a listing's artwork has
/// been looked up, and until then from the titles ("Frieren Season 2" is "Frieren").
nonisolated enum SeriesFolding {
    /// One entry per series, in the list's order (each where its series first appears), titled
    /// by the series; it opens `opens(series, entry)` (the season you've been watching, say).
    static func fold(_ items: [BrowseItem], series: (Anime) -> String,
                     opens: (String, Anime) -> Anime = { $1 }) -> [BrowseItem] {
        var order: [String] = []
        var groups: [String: [BrowseItem]] = [:]
        for item in items {
            let key = series(item.anime)
            if groups[key] == nil { order.append(key) }
            groups[key, default: []].append(item)
        }
        return order.compactMap { key in
            guard let members = groups[key], var first = members.first else { return nil }
            // the series' name: the shortest of its entries' that name no season (an arc's is
            // longer), else the first's without its season
            let plain = members.filter { seriesTitle($0.anime.title) == $0.anime.title }
                .min { $0.anime.title.count < $1.anime.title.count }
            let title = plain?.anime.title ?? seriesTitle(first.anime.title)
            first.seriesTitle = title == first.anime.title ? nil : title
            first.anime = opens(key, first.anime)
            return first
        }
    }

    /// The series' name from a season's: "Frieren: Beyond Journey's End Season 2" → "Frieren:
    /// Beyond Journey's End", "Attack on Titan: The Final Season Part 2" → "Attack on Titan",
    /// "Jujutsu Kaisen (TV)" → "Jujutsu Kaisen". Never strips a title to nothing.
    static func seriesTitle(_ title: String) -> String {
        let markers = [
            #"\s*[\(\[](?:TV|Dub|Dubbed|Sub|Subbed|Uncensored)[\)\]]\s*$"#,
            // after a colon or comma, a spaced dash, or a space (not a dash that's part of the
            // name: "Re:ZERO -Starting Life in Another World- Season 4")
            #"(?:\s*[:,]\s*|\s+[-–]\s+|\s+)(?:\d+(?:st|nd|rd|th)\s+Season|Season\s+\d+|(?:First|Second|Third|Fourth|Fifth|Sixth)\s+Season|(?:The\s+)?Final\s+Season|Part\s+(?:\d+|[IVX]+)|Cour\s+\d+)\s*$"#,
            #"\s+(?:II|III|IV)\s*$"#,
        ]
        var name = title.trimmingCharacters(in: .whitespaces)
        while true {
            var stripped = name
            for marker in markers {
                stripped = stripped.replacingOccurrences(of: marker, with: "", options: [.regularExpression, .caseInsensitive])
            }
            stripped = stripped.trimmingCharacters(in: .whitespaces)
            guard !stripped.isEmpty, stripped != name else { break }
            name = stripped
        }
        return name
    }
}
