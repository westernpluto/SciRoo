import Foundation
import Testing
@testable import SciRoo

/// A track's styled original told by its lines, wherever it's listed.
@Suite("The styled file of converted subtitles")
struct StyledSubtitlesTests {
    static let lines = ["So this is where it begins.", "I never said any of that.", "What is this window for?", "Currency", "Silver",
                        "We should go before dark.", "Then lead the way, please.", "Nobody has seen her since.", "It was on the table.",
                        "Give me one good reason.", "That makes two of us."]

    static func plain(from start: Double = 10) -> [WebVTT.Cue] {
        lines.enumerated().map { WebVTT.Cue(start: start + Double($0) * 3, end: start + Double($0) * 3 + 2, text: $1) }
    }

    static func ass(from start: Double = 10, lines: [String] = lines) -> String {
        func time(_ s: Double) -> String { String(format: "%d:%02d:%05.2f", Int(s) / 3600, Int(s) / 60 % 60, s.truncatingRemainder(dividingBy: 60)) }
        return "[Script Info]\nPlayResX: 640\nPlayResY: 360\n\n[V4+ Styles]\nFormat: Name, Fontname, Fontsize, PrimaryColour, Alignment\n"
            + "Style: Default,Arial,24,&H00FFFFFF,2\n\n[Events]\nFormat: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text\n"
            + lines.enumerated().map { index, text in
                let at = start + Double(index) * 3
                return "Dialogue: 0,\(time(at)),\(time(at + 2)),Default,,0,0,0,,{\\pos(320,\(100 + index))\\c&H00FFFF&}\(text)"
            }.joined(separator: "\n")
    }

    @Test func toldByItsLinesAndTheirTimes() throws {
        let same = try #require(Subtitles.fit(of: Subtitles.parse(Self.ass()), to: Self.plain()))
        #expect(abs(same.offset) < 0.001)
        // another server's video starts four and a half seconds later
        let later = try #require(Subtitles.fit(of: Subtitles.parse(Self.ass(from: 14.5)), to: Self.plain()))
        #expect(abs(later.offset + 4.5) < 0.01)
    }

    @Test func anotherTranslationIsNotIt() {
        let other = Self.ass(lines: Self.lines.map { "Well, \($0.reversed())" })
        #expect(Subtitles.fit(of: Subtitles.parse(other), to: Self.plain()) == nil)
        // the same words at times that don't agree: another cut of the episode
        let drifting = Subtitles.parse(Self.ass()).enumerated().map { WebVTT.Cue(start: $1.start + Double($0) * 1.7, end: $1.end + Double($0) * 1.7, text: $1.text) }
        #expect(Subtitles.fit(of: drifting, to: Self.plain()) == nil)
        #expect(Subtitles.fit(of: [], to: Self.plain()) == nil)
    }

    /// Moved to this video's time, everything else in the file as it was.
    @Test func movedByTheTimeBetween() {
        let moved = ASS.shifted(Self.ass(from: 14.5), by: -4.5)
        #expect(Subtitles.parse(moved).map(\.start) == Subtitles.parse(Self.ass()).map(\.start))
        #expect(moved.contains("{\\pos(320,104)\\c&H00FFFF&}Silver"))
        #expect(moved.contains("Style: Default,Arial,24,&H00FFFFFF,2"))
        let commas = "[Events]\nFormat: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text\nDialogue: 0,1:59:59.50,2:00:01.00,A,,0,0,0,,One, two, three"
        #expect(ASS.shifted(commas, by: 1).contains("Dialogue: 0,2:00:00.50,2:00:02.00,A,,0,0,0,,One, two, three"))
        #expect(ASS.shifted(commas, by: -9000).contains("0:00:00.00,0:00:00.00"))
    }

    /// Found on another server though nothing in its address says what it is.
    @Test func foundAmongOtherServers() async throws {
        let folder = URL.temporaryDirectory.appending(path: "styled-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        func file(_ name: String, _ body: String) throws -> URL {
            let url = folder.appending(path: name)
            try body.write(to: url, atomically: true, encoding: .utf8)
            return url
        }
        let converted = SubtitleTrack(label: "English (CR English)", url: try file("a.vtt", Subtitles.webVTT(Self.plain())), isDefault: true)
        let offers = [
            SubtitleOffer(tracks: [converted], headers: [:]),
            SubtitleOffer(tracks: [
                SubtitleTrack(label: "German", url: try file("de.jpeg", Self.ass()), isDefault: false),
                SubtitleTrack(label: "English (Forced)", url: try file("forced.jpeg", Self.ass(lines: ["Currency", "Silver"])), isDefault: false),
                SubtitleTrack(label: "English (SDH)", url: try file("sdh.jpeg", Subtitles.webVTT(Self.plain())), isDefault: false),
                SubtitleTrack(label: "English", url: try file("en.jpeg", Self.ass(from: 12)), isDefault: true),
            ], headers: ["Referer": "https://other.example/"]),
        ]
        let found = try #require(await Subtitles.styled(like: Self.plain(), as: converted, among: offers))
        #expect(Subtitles.isASS(found.body))
        #expect(found.cues.first?.start == 10) // on this video's time
        #expect(found.cues[4].look.position != nil)
        #expect(await Subtitles.styled(like: Self.plain(), as: converted, among: [offers[0]]) == nil)
    }

    /// This server's subtitles don't load, another's do: those, not another source or none.
    @Test func anotherServersWhenItsOwnDoNotLoad() async throws {
        let file = URL.temporaryDirectory.appending(path: "other-\(UUID().uuidString).vtt")
        try Subtitles.webVTT(Self.plain()).write(to: file, atomically: true, encoding: .utf8)
        let missing = SubtitleTrack(label: "English", url: URL.temporaryDirectory.appending(path: "missing-\(UUID().uuidString).vtt"), isDefault: true)
        var info = StreamInfo(master: URL(string: "https://v.example/m.m3u8")!, variants: [], referer: "", subtitles: [missing], malID: nil, source: .miruro)
        #expect(await Subtitles.find(for: info).track == nil)
        info.otherSubtitles = [
            SubtitleOffer(tracks: [missing], headers: [:]),
            SubtitleOffer(tracks: [SubtitleTrack(label: "French", url: file, isDefault: true)], headers: [:]),
            SubtitleOffer(tracks: [SubtitleTrack(label: "English", url: file, isDefault: true)], headers: [:]),
        ]
        let found = await Subtitles.find(for: info)
        #expect(found.track?.label == "English")
        #expect(found.cues.count == Self.lines.count)
    }

    @Test func plainBeforeHardOfHearing() {
        func track(_ label: String) -> SubtitleTrack { SubtitleTrack(label: label, url: URL(string: "https://s.example/\(label.count)")!, isDefault: false) }
        #expect(Subtitles.ranked([track("English (SDH)"), track("English")]).map(\.label) == ["English", "English (SDH)"])
    }

    /// Each provider's list once, and every server given all of them.
    @Test func everyServersTracksOnce() {
        func server(_ name: String, _ file: String) -> StreamInfo {
            StreamInfo(master: URL(string: "https://v.example/\(name).m3u8")!, variants: [], referer: "https://\(name).example/",
                       subtitles: [SubtitleTrack(label: "English", url: URL(string: "https://s.example/\(file)")!, isDefault: true)], malID: nil, source: .miruro)
        }
        let offers = Miruro.subtitleOffers([server("one", "a.vtt"), server("two", "a.vtt"), server("three", "b.jpeg")])
        #expect(offers.map { $0.tracks[0].url.lastPathComponent } == ["a.vtt", "b.jpeg"])
        #expect(offers[1].headers["Referer"] == "https://three.example/")
    }
}
