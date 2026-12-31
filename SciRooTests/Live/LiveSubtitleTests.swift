import Foundation
import Testing
@testable import SciRoo

/// Real episodes' subtitles, read as the app reads them and looked at for every moment of the
/// episode: nothing left over from a conversion on screen, never more lines than fit, and no
/// line left out for want of room. Shows heavy on typeset signs, where conversions go wrong.
@Suite("Live: subtitles", .serialized, .enabled(if: Live.isEnabled), .timeLimit(.minutes(10)))
struct LiveSubtitleTests {
    static let shows = ["Frieren", "Solo Leveling", "Shangri-La Frontier", "BOFURI", "Log Horizon"]

    /// `SCIROO_SUBTITLE_SHOWS="One Piece@3,Bocchi the Rock"` looks at others (an episode after "@").
    static var asked: [(query: String, episode: Int)] {
        let list = Live.environment["SCIROO_SUBTITLE_SHOWS"]?.split(separator: ",").map(String.init) ?? shows
        return list.map { entry in
            let parts = entry.split(separator: "@")
            return (parts[0].trimmingCharacters(in: .whitespaces), parts.count > 1 ? Int(parts[1]) ?? 1 : 1)
        }
    }

    /// Where to find them: hianime, or `SCIROO_SUBTITLE_SOURCE=miruro` (when a network blocks one).
    static var source: Source { Live.environment["SCIROO_SUBTITLE_SOURCE"].flatMap(Source.init) ?? .hianime }

    @Test func everyMomentOfAnEpisodeIsClean() async throws {
        await withTaskGroup(of: Void.self) { group in
            // a few shows at a time: the sites are asked politely
            var waiting = Self.asked[...]
            for _ in 0..<3 { if let next = waiting.popFirst() { group.addTask { await Self.look(at: next.query, episode: next.episode) } } }
            while await group.next() != nil {
                if let next = waiting.popFirst() { group.addTask { await Self.look(at: next.query, episode: next.episode) } }
            }
        }
    }

    private static func look(at query: String, episode number: Int) async {
        await softStep("Subtitles", "\(query), episode \(number)") {
            guard let show = try await Catalog.search(query, in: source).first else { throw LiveFailure("not found") }
            let list = try await Catalog.episodes(for: show, preferring: source)
            guard let episode = list.episodes.first(where: { $0.number == String(number) }) ?? list.episodes.first else {
                throw LiveFailure("no episodes")
            }
            let info = try await Catalog.stream(for: episode, of: list.anime, mode: .sub)
            guard !info.source.burnsInSubtitles else { throw LiveKnownLimit(description: "played from \(info.source.name), whose subtitles are in the picture") }
            let found = await Subtitles.choose(info.subtitles) { await Subtitles.load($0.url, for: info) }
            guard let track = found.track else { throw LiveFailure("none loaded: \(found.problem ?? "?")") }
            if let folder = Live.environment["SCIROO_SUBTITLE_DIR"] {
                let name = Anime.matchKey(query).replacingOccurrences(of: " ", with: "-") + "-\(episode.number).txt"
                try? found.body.write(to: URL(filePath: folder).appending(path: name), atomically: true, encoding: .utf8)
            }
            let survey = SubtitleSurvey(found.cues, isASS: Subtitles.isASS(found.body))
            let detail = "\(info.source.name) · \(track.label) · \(Subtitles.isASS(found.body) ? "ASS" : "WebVTT") · \(survey.summary)"
            guard survey.problems.isEmpty else { throw LiveFailure(detail + " · " + survey.problems.joined(separator: "; ")) }
            return detail
        } detail: { $0 }
    }
}

/// What a set of cues puts on screen, at every moment something changes.
nonisolated struct SubtitleSurvey {
    private(set) var problems: [String] = []
    private(set) var summary = ""

    init(_ cues: [WebVTT.Cue], isASS: Bool) {
        let moments = Set(cues.map(\.start)).sorted()
        let bounds = CGRect(x: 0, y: 0, width: 874, height: 402) // a phone on its side
        let picture = CGRect(x: 80, y: 0, width: 714, height: 402)
        let placer = SubtitlePlacer(picture: picture, bounds: bounds, bottomInset: 14)
        var most = 0, blocks = 0, leftOut = 0
        var leftOvers: [String] = []
        for moment in moments {
            let shown = WebVTT.active(at: moment + 0.001, in: cues)
            most = max(most, shown.count)
            if shown.contains(where: \.look.isCrowded) { blocks += 1 }
            for cue in shown where Self.isLeftOver(cue.text) { leftOvers.append("\(TimeFormat.string(moment)) “\(cue.text.prefix(40))”") }
            // (an ASS file's are placed by its own renderer)
            guard !isASS else { continue }
            let lines = shown.map { cue in (look: cue.look, size: Self.size(of: cue, within: placer.width(for: cue.look), height: picture.height)) }
            leftOut += placer.frames(for: lines).filter { $0 == nil }.count
        }
        if !leftOvers.isEmpty { problems.append("\(leftOvers.count) lines with markup or drawings left in: \(leftOvers.prefix(3).joined(separator: ", "))") }
        if leftOut > 0 { problems.append("\(leftOut) lines had no room") }
        if !isASS, most > 5 { problems.append("\(most) lines at once") }
        summary = "\(cues.count) lines, at most \(most) at once, signs gathered at \(blocks) moments"
    }

    /// A conversion's leavings: override tags, drawing commands, markup, undecoded entities.
    static func isLeftOver(_ text: String) -> Bool {
        text.contains("{\\") || text.contains("\\N") || text.contains("-->")
            || text.range(of: #"\bm -?\d+(\.\d+)? -?\d+"#, options: .regularExpression) != nil
            || text.range(of: #"</?[a-zA-Z][^>]*>"#, options: .regularExpression) != nil
            || text.range(of: #"&(#\d+|#x[0-9a-fA-F]+|[a-zA-Z]{2,8});"#, options: .regularExpression) != nil
    }

    /// About how big a line is drawn (letters are about half as wide as they're tall).
    private static func size(of cue: WebVTT.Cue, within width: CGFloat, height: CGFloat) -> CGSize {
        let font = max(cue.look.isCrowded ? 12 : 16, (cue.look.isCrowded ? 0.036 : 0.062) * height)
        let rows = cue.text.split(separator: "\n").reduce(0) { $0 + max(1, Int((CGFloat($1.count) * font * 0.5 / width).rounded(.up))) }
        let longest = cue.text.split(separator: "\n").map(\.count).max() ?? 1
        return CGSize(width: min(CGFloat(longest) * font * 0.5, width), height: CGFloat(rows) * font * 1.2)
    }
}
