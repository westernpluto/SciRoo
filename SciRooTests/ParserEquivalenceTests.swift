import Foundation
import Testing
@testable import SciRoo

/// The fast parsers against the regex versions they replaced (kept here as the reference): the
/// same answers on the captured pages, and on full-size saved pages when `SCIROO_PAGES` is set.
@Suite("Parsers match their regex reference")
nonisolated struct ParserEquivalenceTests {
    static var pages: [String: String] {
        guard let folder = Bench.folder else { return [:] }
        var found: [String: String] = [:]
        for name in ["hianime-home.html", "hianime-popular.html", "hianime-search.html",
                     "hianime-episodes-onepiece.json", "hianime-episodes-frieren.json"] {
            found[name] = try? String(contentsOf: folder.appending(path: name), encoding: .utf8)
        }
        return found
    }

    @Test func listingCards() {
        var htmls = [BrowseTests.homePage, BrowseTests.actionPage, LiveShapeTests.searchPage]
        for name in ["hianime-home.html", "hianime-popular.html", "hianime-search.html"] {
            if let page = Self.pages[name] { htmls.append(page) }
        }
        var compared = 0
        for html in htmls {
            let new = HiAnime.parseItems(html)
            let old = Reference.parseItems(html)
            #expect(new == old)
            if new != old {
                for (a, b) in zip(new, old) where a != b { Issue.record("differs: \(a) vs \(b)") }
            }
            compared += old.count
        }
        #expect(compared > 0)
        print("SCIROO-EQ \(compared) cards identical across \(htmls.count) pages")
    }

    @Test func homeFeed() {
        var pages = [BrowseTests.homePage]
        if let page = Self.pages["hianime-home.html"] { pages.append(page) }
        for page in pages {
            let new = HiAnime.parseHome(page), old = Reference.parseHome(page)
            #expect(new.spotlight == old.spotlight)
            #expect(new.trending == old.trending)
            #expect(new.sections.map(\.title) == old.sections.map(\.title))
            #expect(new.sections.map(\.items) == old.sections.map(\.items))
            #expect(new.sections.map(\.category) == old.sections.map(\.category))
            #expect(new.top10 == old.top10)
            #expect(new.genres == old.genres)
            #expect(!new.isEmpty)
            print("SCIROO-EQ home feed identical: \(new.spotlight.count) spotlight, \(new.sections.count) rows, \(new.genres.count) genres")
        }
    }

    @Test func episodeLists() {
        var cases: [(String, String)] = [(LiveShapeTests.episodeList, "frieren-beyond-journeys-end-481")]
        if let page = Self.pages["hianime-episodes-onepiece.json"] { cases.append((page, "one-piece-1")) }
        if let page = Self.pages["hianime-episodes-frieren.json"] { cases.append((page, "frieren-beyond-journeys-end-481")) }
        for (page, slug) in cases {
            let new = HiAnime.parseEpisodes(page, slug: slug)
            #expect(new == Reference.parseEpisodes(page, slug: slug))
            #expect(!new.isEmpty)
            print("SCIROO-EQ \(new.count) episodes identical (\(slug))")
        }
    }

    @Test func titleKeys() {
        let titles = ["Frieren: Beyond Journey’s End", "Sousou no Frieren 2nd Season", "Bōken no Owari", "Tom & Jerry",
                      "  ", "ＳＰＹ×ＦＡＭＩＬＹ", "Re:Zero − Starting Life in Another World 3rd Season", "Attack on Titan Season 3 Part 2",
                      "86 EIGHTY-SIX", "Mob Psycho 100 II", "Kaguya-sama: Love is War -Ultra Romantic-", "Dr. STONE 4th SEASON",
                      "进击的巨人", "Ⅱ", "x2nd season", "2nd seasons", "The 1st Season"]
        var all = titles
        for name in ["hianime-search.html", "hianime-home.html"] {
            if let page = Self.pages[name] { all += HiAnime.parseItems(page).flatMap { [$0.anime.title] + $0.anime.altTitles } }
        }
        for title in all {
            #expect(Anime.matchKey(title) == Reference.matchKey(title), "\(title)")
        }
        print("SCIROO-EQ \(all.count) title keys identical")
    }

    @Test func subtitles() throws {
        var files = ["WEBVTT\n\n00:20.240 --> 00:29.210\n<b>Beyond Journey's End</b>\n\n01:29.980 --> 01:39.740\n<b>At the northernmost end of the continent,\nI arrived at the place that</b>\n"]
        if let folder = Bench.folder, let vtt = try? String(contentsOf: folder.appending(path: "subs.vtt"), encoding: .utf8) {
            files.append(vtt)
        }
        files.append("WEBVTT\r\n\r\n1\r\n00:01.000 --> 00:02.000\r\n<i>Hello</i> &amp; bye\r\n\r\n00:03.000 --> 00:02.000\r\nbackwards\r\n")
        files.append("\u{FEFF}WEBVTT\n\nNOTE a note\n\n00:00:01,500 --> 00:00:03.000 line:90%\n  first  \n\n  \nsecond\n\n00:04.000 --> 00:05.000\n\n")
        for file in files {
            let new = WebVTT.parse(file), old = Reference.parseSubtitles(file)
            #expect(new == old)
            #expect(!new.isEmpty)
        }
        print("SCIROO-EQ \(files.count) subtitle files identical")
    }

    @Test func entities() {
        let samples = ["Tom &amp; Jerry &quot;S1&quot; &#039;99 &#x2764; &lt;3", "no entities", "&", "&amp", "&;", "&#;", "&#xZZ;",
                       "a&b;c", "&notanentity;", "R&amp;D&#8212;Ω &nbsp;é", "&#128512;", String(repeating: "&amp;é", count: 50),
                       "&veryveryverylongname;", "trailing &"]
        for sample in samples {
            #expect(sample.htmlDecoded == Reference.htmlDecoded(sample), "\(sample)")
        }
    }
}

/// The implementations the fast ones replaced, unchanged.
nonisolated enum Reference {
    static func parseHome(_ html: String) -> HomeFeed {
        var feed = HomeFeed()

        // Section headings, in page order: "Trending", "Top Airing", "Latest Episode", …
        let headingPattern = #"<h2 class="cat-heading">\s*([^<]+?)\s*</h2>|class="anif-block-header">\s*([^<]+?)\s*<"#
        let matches = html.regexMatches(headingPattern)
        let headings: [(title: String, start: String.Index, end: String.Index)] = matches.compactMap { match in
            guard let range = Range(match.range, in: html) else { return nil }
            let group = match.range(at: 1).location != NSNotFound ? 1 : 2
            guard let titleRange = Range(match.range(at: group), in: html) else { return nil }
            return (String(html[titleRange]).htmlDecoded, range.lowerBound, range.upperBound)
        }

        // Spotlight: the slider above the first heading.
        if let slider = html.range(of: "id=\"slider\"") {
            let end = headings.first(where: { $0.start > slider.upperBound })?.start ?? html.endIndex
            feed.spotlight = String(html[slider.upperBound..<end])
                .components(separatedBy: "class=\"deslide-item\"").dropFirst()
                .compactMap(HiAnime.parseSpotlight)
        }

        for (index, heading) in headings.enumerated() {
            let end = index + 1 < headings.count ? headings[index + 1].start : html.endIndex
            let chunk = String(html[heading.end..<end])
            switch heading.title.lowercased() {
            case "trending":
                feed.trending = HiAnime.parseItems(chunk)
            case "genres":
                feed.genres = HiAnime.parseGenres(chunk)
            case "top 10":
                for period in HomeFeed.Period.allCases {
                    let id = "id=\"top-viewed-\(period == .day ? "day" : period == .week ? "week" : "month")\""
                    guard let start = chunk.range(of: id) else { continue }
                    let rest = chunk[start.upperBound...]
                    let stop = rest.range(of: "id=\"top-viewed-")?.lowerBound ?? rest.endIndex
                    feed.top10[period] = HiAnime.parseItems(String(rest[..<stop]))
                }
            default:
                let items = HiAnime.parseItems(chunk)
                guard !items.isEmpty else { continue }
                feed.sections.append(.init(title: heading.title, items: items, category: HiAnime.viewMoreForTests(in: chunk, title: heading.title)))
            }
        }
        return feed
    }

    static func parseItems(_ html: String) -> [BrowseItem] {
        let starts = #"(?=<div class="flw-item|<li(?: class="[^"]*")?>|<div class="item">)"#
        let positions = html.regexMatches(starts).compactMap { Range($0.range, in: html)?.lowerBound }
        var seen = Set<String>()
        var items: [BrowseItem] = []
        for (index, start) in positions.enumerated() {
            let end = index + 1 < positions.count ? positions[index + 1] : html.endIndex
            guard let item = parseItem(String(html[start..<end])), seen.insert(item.id).inserted else { continue }
            items.append(item)
        }
        return items
    }

    static func parseItem(_ chunk: String) -> BrowseItem? {
        let link = chunk.captures(#"<h3 class="film-name">\s*<a\s+href="([^"]*)"\s+title="([^"]*)""#)
            ?? chunk.captures(#"<a\s+href="([^"]*)"\s+class="film-poster"\s+title="([^"]*)""#)
        guard let link, let slug = HiAnime.slug(fromLink: link[0]), !link[1].isEmpty else { return nil }
        let title = link[1].htmlDecoded
        var item = BrowseItem(anime: Anime(id: slug, title: title, source: .hianime,
                                           poster: posterURL(in: chunk), altTitles: japaneseName(in: chunk, besides: title)))
        item.type = chunk.captures(#"class="fdi-item">\s*([^<]+?)\s*<"#)?.first?
            .replacingOccurrences(of: #"\s*\(\?\s*eps\)"#, with: "", options: .regularExpression)
        item.sub = number(after: "tick-sub", in: chunk)
        item.dub = number(after: "tick-dub", in: chunk)
        item.episodes = chunk.captures(#"tick-eps">\s*(\d+)"#)?.first.flatMap { Int($0) }
        item.isAdult = chunk.contains("tick-rate\">18+")
        item.rank = chunk.captures(#"(?:class="number"|class="film-number")>\s*<span>\s*(\d+)"#)?.first.flatMap { Int($0) }
        return item
    }

    static func posterURL(in chunk: String) -> URL? {
        guard let tag = chunk.captures(#"(<img[^>]*film-poster-img[^>]*>)"#)?.first else { return nil }
        let source = tag.captures(#"data-src="([^"]+)""#)?.first ?? tag.captures(#"\ssrc="([^"]+)""#)?.first
        return source.flatMap { URL(string: $0.htmlDecoded, relativeTo: HiAnime.base)?.absoluteURL }
    }

    static func japaneseName(in chunk: String, besides title: String) -> [String] {
        guard let name = chunk.captures(#"data-jname="([^"]*)""#)?.first?.htmlDecoded
                .trimmingCharacters(in: .whitespacesAndNewlines),
              !name.isEmpty, name != title
        else { return [] }
        return [name]
    }

    static func number(after marker: String, in chunk: String) -> Int? {
        chunk.captures(marker + #"">\s*(?:<i[^>]*>\s*</i>)?\s*(\d+)"#)?.first.flatMap { Int($0) }
    }

    static func parseEpisodes(_ page: String, slug: String) -> [Episode] {
        let escapedSlug = NSRegularExpression.escapedPattern(for: slug)
        let pattern = #"data-number="([^"]*)".*data-id="([0-9]+)".*/watch/"# + escapedSlug + #"[?]ep="#
        var seen = Set<String>()
        let episodes: [Episode] = page.replacingOccurrences(of: "\\", with: "")
            .components(separatedBy: "ep-item")
            .compactMap { chunk in
                guard let c = chunk.captures(pattern), seen.insert(c[1]).inserted else { return nil }
                return Episode(id: c[1], number: c[0])
            }
        return episodes.sorted { $0.sortKey < $1.sortKey }
    }

    static func matchKey(_ name: String) -> String {
        var text = name.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: nil)
            .replacingOccurrences(of: "&", with: " and ")
            .replacingOccurrences(of: "['\u{2019}\u{2018}`\u{00B4}\u{02BC}]", with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: #"\b(\d+)(?:st|nd|rd|th)\s+season\b"#, with: "season $1",
                                         options: .regularExpression)
        return text.replacingOccurrences(of: #"[^\p{L}\p{N}]+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }

    static func parseSubtitles(_ source: String) -> [WebVTT.Cue] {
        let normalized = source
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(of: "\u{FEFF}", with: "")
        var cues: [WebVTT.Cue] = []
        for block in normalized.components(separatedBy: "\n\n") {
            let lines = block.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
            guard let timingIndex = lines.firstIndex(where: { $0.contains("-->") }) else { continue }
            let timing = lines[timingIndex].components(separatedBy: "-->")
            guard timing.count == 2,
                  let start = WebVTT.timestamp(timing[0]),
                  let end = WebVTT.timestamp(timing[1].trimmingCharacters(in: .whitespaces).components(separatedBy: " ").first ?? ""),
                  end > start
            else { continue }
            let text = lines[(timingIndex + 1)...].map(cleanLine).filter { !$0.isEmpty }.joined(separator: "\n")
            guard !text.isEmpty else { continue }
            cues.append(WebVTT.Cue(start: start, end: end, text: text))
        }
        return cues.sorted { $0.start < $1.start }
    }

    static func cleanLine(_ line: String) -> String {
        var output = ""
        var insideTag = false
        for character in line {
            if character == "<" { insideTag = true; continue }
            if character == ">" && insideTag { insideTag = false; continue }
            if !insideTag { output.append(character) }
        }
        return htmlDecoded(output).trimmingCharacters(in: .whitespaces)
    }

    static func htmlDecoded(_ string: String) -> String {
        guard string.contains("&") else { return string }
        let named: [Substring: String] = ["amp": "&", "quot": "\"", "apos": "'", "lt": "<", "gt": ">", "nbsp": "\u{00A0}"]
        var result = ""
        var index = string.startIndex
        while index < string.endIndex {
            let character = string[index]
            guard character == "&", let semicolon = string[index...].prefix(12).firstIndex(of: ";") else {
                result.append(character)
                index = string.index(after: index)
                continue
            }
            let entity = string[string.index(after: index)..<semicolon]
            var decoded: String?
            if entity.hasPrefix("#x") || entity.hasPrefix("#X") {
                decoded = UInt32(entity.dropFirst(2), radix: 16).flatMap(Unicode.Scalar.init).map { String($0) }
            } else if entity.hasPrefix("#") {
                decoded = UInt32(entity.dropFirst()).flatMap(Unicode.Scalar.init).map { String($0) }
            } else {
                decoded = named[entity]
            }
            if let decoded {
                result += decoded
                index = string.index(after: semicolon)
            } else {
                result.append(character)
                index = string.index(after: index)
            }
        }
        return result
    }
}
