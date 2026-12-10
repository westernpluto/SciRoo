import Foundation
import Testing
@testable import SciRoo

@Suite("Subtitles that say they're on show")
struct SubtitlesTests {
    static func track(_ label: String, _ name: String, isDefault: Bool = false) -> SubtitleTrack {
        SubtitleTrack(label: label, url: URL(string: "https://subs.example/\(name).vtt")!, isDefault: isDefault)
    }

    /// Dialogue cues: a line every couple of seconds for 20 minutes.
    static let dialogue = (0..<500).map { WebVTT.Cue(start: Double($0) * 2.4, end: Double($0) * 2.4 + 2, text: "Line \($0)") }
    /// Signs and songs: a few lines over the same 20 minutes.
    static let signs = (0..<40).map { WebVTT.Cue(start: Double($0) * 30, end: Double($0) * 30 + 3, text: "Sign \($0)") }

    @Test func englishDialogueFirst() {
        let tracks = [Self.track("Arabic", "ar", isDefault: true), Self.track("English (Signs & Songs)", "en-signs"),
                      Self.track("English", "en"), Self.track("Español", "es")]
        #expect(Subtitles.ranked(tracks).map(\.label) == ["English", "English (Signs & Songs)"])
        // no English at all: the stream's default, then the rest
        let foreign = [Self.track("Español", "es"), Self.track("Deutsch", "de", isDefault: true)]
        #expect(Subtitles.ranked(foreign).map(\.label) == ["Deutsch", "Español"])
        #expect(Subtitles.isEnglish(Self.track("en-US", "x")))
        #expect(Subtitles.isEnglish(Self.track("ENG", "x")))
        #expect(!Subtitles.isEnglish(Self.track("Bengali", "x"))) // "eng" inside a word isn't English
        #expect(Subtitles.isSignsOnly(Self.track("English - Forced", "x")))
    }

    @Test func signsAreSparseDialogueIsNot() {
        #expect(!Subtitles.isSparse(Self.dialogue))
        #expect(Subtitles.isSparse(Self.signs))
        #expect(Subtitles.isSparse([]))
    }

    /// The first track that loads with dialogue; one that doesn't load, or is signs only though
    /// labelled plainly, is passed over; signs only when nothing fuller loads.
    @Test func theTrackThatShowsDialogueWins() async {
        let tracks = [Self.track("English", "en-broken", isDefault: true), Self.track("English", "en-signs"),
                      Self.track("English CC", "en-full")]
        let loads: [String: [WebVTT.Cue]] = ["en-broken": [], "en-signs": Self.signs, "en-full": Self.dialogue]
        let chosen = await Subtitles.choose(tracks) { loads[$0.url.deletingPathExtension().lastPathComponent] ?? [] }
        #expect(chosen?.track.label == "English CC")
        #expect(chosen?.cues.count == 500)

        let onlySigns = await Subtitles.choose([Self.track("English", "en-signs")]) { _ in Self.signs }
        #expect(onlySigns?.cues.count == 40)
        let nothing = await Subtitles.choose([Self.track("English", "en")]) { _ in [] }
        #expect(nothing == nil)
    }

    @Test func readsASS() {
        let ass = """
        [Script Info]
        Title: Episode 1

        [Events]
        Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
        Dialogue: 0,0:00:12.34,0:00:14.00,Default,,0,0,0,,{\\i1}Mom!{\\i0}
        Dialogue: 0,0:00:15.00,0:00:18.50,Default,,0,0,0,,Thank you, very much!\\NSee you.
        Dialogue: 0,0:00:20.00,0:00:21.00,Sign,,0,0,0,,{\\p1}m 0 0 l 100 0 100 100{\\p0}
        """
        let cues = Subtitles.parse(ass)
        #expect(cues.map(\.text) == ["Mom!", "Thank you, very much!\nSee you."])
        #expect(cues.first?.start == 12.34)
        #expect(cues.last?.end == 18.5)
    }

    @Test func readsVTTAndSRT() {
        let vtt = "WEBVTT\n\n00:00:12.000 --> 00:00:14.000\nMom!\n"
        let srt = "1\n00:00:12,000 --> 00:00:14,000\nMom!\n\n2\n00:00:15,500 --> 00:00:17,000\nThanks.\n"
        #expect(Subtitles.parse(vtt).map(\.text) == ["Mom!"])
        #expect(Subtitles.parse(srt).map(\.start) == [12, 15.5])
    }

    /// A download's subtitles, written back as WebVTT, read the same.
    @Test func writtenBackAsWebVTT() {
        let cues = [WebVTT.Cue(start: 12.34, end: 14, text: "Mom!"), WebVTT.Cue(start: 3725.5, end: 3727, text: "Two\nlines")]
        let written = Subtitles.webVTT(cues)
        #expect(written.hasPrefix("WEBVTT"))
        #expect(written.contains("01:02:05.500 --> 01:02:07.000"))
        #expect(Subtitles.parse(written) == cues)
    }
}
