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
    /// labelled plainly, is passed over; signs only when nothing fuller loads; with nothing,
    /// why the last try failed.
    @Test func theTrackThatShowsDialogueWins() async {
        let tracks = [Self.track("English", "en-broken", isDefault: true), Self.track("English", "en-signs"),
                      Self.track("English CC", "en-full")]
        let loads: [String: Subtitles.Fetched] = [
            "en-broken": .init(cues: [], problem: "HTTP 403 from subs.example"),
            "en-signs": .init(cues: Self.signs), "en-full": .init(cues: Self.dialogue),
        ]
        let chosen = await Subtitles.choose(tracks) { loads[$0.url.deletingPathExtension().lastPathComponent] ?? .init(cues: []) }
        #expect(chosen.track?.label == "English CC")
        #expect(chosen.cues.count == 500)

        let onlySigns = await Subtitles.choose([Self.track("English", "en-signs")]) { _ in .init(cues: Self.signs) }
        #expect(onlySigns.cues.count == 40)
        let nothing = await Subtitles.choose([Self.track("English", "en")]) { _ in .init(cues: [], problem: "HTTP 403 from subs.example") }
        #expect(nothing.track == nil)
        #expect(nothing.problem == "HTTP 403 from subs.example")
    }

    /// A subtitle file is asked for as the stream is: its Referer and its Origin (what ani-cli
    /// sends for Miruro, whose subtitle hosts check the Origin); then the Referer alone, the
    /// source site's, no one.
    @Test func askedForAsTheStreamIs() {
        let info = StreamInfo(master: URL(string: "https://cdn.example/m.m3u8")!, variants: [], referer: "https://megaplay.example/",
                              subtitles: [], malID: nil, origin: "https://megaplay.example", source: .miruro)
        let sets = Subtitles.headerSets(for: info)
        #expect(sets.first == ["Referer": "https://megaplay.example/", "Origin": "https://megaplay.example"])
        #expect(sets[1] == ["Referer": "https://megaplay.example/"])
        #expect(sets[2]["Origin"]?.hasPrefix("https://") == true)
        #expect(sets.last == [:])
    }

    /// For Sub, a copy made for it comes before a dub's copy carrying a Japanese track too,
    /// whatever their quality; for Dub, quality decides.
    @Test func subsOwnCopyFirst() {
        func copy(_ server: String, height: Int, audio: [AudioLanguage.Track] = []) -> StreamInfo {
            var info = StreamInfo(master: URL(string: "https://cdn.example/\(server).m3u8")!,
                                  variants: [StreamVariant(height: height, width: 0, bandwidth: 0, url: URL(string: "https://cdn.example/v.m3u8")!)],
                                  referer: "", subtitles: [], malID: nil, source: .miruro, server: server)
            info.audioTracks = audio
            return info
        }
        let dual = copy("dual", height: 1080, audio: [.init(language: "ja", name: "Japanese"), .init(language: "en", name: "English")])
        let own = copy("own", height: 720)
        #expect(Miruro.rank([dual, own], mode: .sub).map(\.server) == ["own", "dual"])
        #expect(Miruro.rank([dual, own], mode: .dub).map(\.server) == ["dual", "own"])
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

    /// The way Crunchyroll's subtitles come (Miruro passes them on as ASS): a canvas, styles,
    /// dialogue, a sign at the top, one placed over the picture, italics in a line.
    static let crunchyroll = #"""
    [Script Info]
    ScriptType: v4.00+
    PlayResX: 640
    PlayResY: 360

    [V4+ Styles]
    Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding
    Style: Default,Trebuchet MS,24,&H00FFFFFF,&H000000FF,&H00000000,&H00000000,-1,0,0,0,100,100,0,0,1,2,1,2,0040,0040,0018,1
    Style: OnTop,Trebuchet MS,24,&H00FFFFFF,&H000000FF,&H00000000,&H00000000,-1,0,0,0,100,100,0,0,1,2,1,8,0040,0040,0018,1
    Style: Flashback,Trebuchet MS,24,&H00FFFFFF,&H000000FF,&H00000000,&H00000000,-1,-1,0,0,100,100,0,0,1,2,1,2,0040,0040,0018,1

    [Events]
    Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
    Dialogue: 0,0:00:12.00,0:00:14.00,Default,,0000,0000,0000,,Mom!
    Dialogue: 0,0:00:12.50,0:00:14.00,OnTop,,0000,0000,0000,,Thank you very much!
    Dialogue: 1,0:00:15.00,0:00:18.00,Default,,0000,0000,0000,,{\pos(320,60)\c&H00FFFF&\fs30}Peeps Pet Shop
    Dialogue: 0,0:00:19.00,0:00:21.00,Default,,0000,0000,0000,,I {\i1}really{\i0} mean it.
    Dialogue: 0,0:00:22.00,0:00:24.00,Flashback,,0000,0000,0000,,Back then...
    Dialogue: 0,0:00:25.00,0:00:26.00,Default,,0000,0000,0000,,{\an8}A sign up top
    """#

    @Test func readsASSStylesAndPlaces() throws {
        let cues = Subtitles.parse(Self.crunchyroll)
        #expect(cues.map(\.text) == ["Mom!", "Thank you very much!", "Peeps Pet Shop", "I really mean it.", "Back then...", "A sign up top"])
        let mom = cues[0].look
        #expect(mom.alignment == 2)
        #expect(mom.font == "Trebuchet MS")
        #expect(abs((mom.size ?? 0) - 24.0 / 360) < 0.0001) // against the canvas: the same on any screen
        #expect(abs((mom.outline ?? 0) - 2.0 / 360) < 0.0001)
        #expect(mom.bold)
        #expect(abs((mom.margin ?? 0) - 18.0 / 360) < 0.0001)
        #expect(cues[1].look.alignment == 8) // a style along the top
        let sign = cues[2].look
        #expect(sign.position == SubtitleLook.Point(x: 0.5, y: 60.0 / 360))
        #expect(sign.color == SubtitleLook.Color(red: 1, green: 1, blue: 0)) // &H00FFFF& is BGR: yellow
        #expect(abs((sign.size ?? 0) - 30.0 / 360) < 0.0001)
        #expect(sign.layer == 1)
        let spans = try #require(cues[3].look.spans)
        #expect(spans.map(\.text) == ["I ", "really", " mean it."])
        #expect(spans.map(\.italic) == [false, true, false])
        #expect(cues[4].look.italic) // an italic style
        #expect(cues[4].look.spans == nil)
        #expect(cues[5].look.alignment == 8) // {\an8}
        // two at once: drawn by layer, then start
        #expect(WebVTT.active(at: 13, in: cues).map(\.text) == ["Mom!", "Thank you very much!"])
        #expect(WebVTT.active(at: 16, in: cues).map(\.text) == ["Peeps Pet Shop"])
        #expect(WebVTT.active(at: 30, in: cues).isEmpty)
    }

    @Test func assDetailsAndOldFiles() {
        #expect(ASS.color("&H00FFFFFF") == SubtitleLook.Color(red: 1, green: 1, blue: 1))
        #expect(ASS.color("&H80000000")?.alpha ?? 0 < 0.51) // half see-through black
        #expect(ASS.color("nonsense") == nil)
        #expect(ASS.numpad(fromLegacy: 6) == 8) // SSA's top centre
        #expect(ASS.numpad(fromLegacy: 10) == 5) // SSA's middle centre
        // no canvas given: ASS's own 384×288
        let bare = "[Events]\nFormat: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text\nDialogue: 0,0:00:01.00,0:00:02.00,Default,,0,0,0,,{\\pos(192,144)}Middle"
        #expect(Subtitles.parse(bare).first?.look.position == SubtitleLook.Point(x: 0.5, y: 0.5))
        // \N breaks a line; a drawing (\p1) isn't text
        let lines = "[Events]\nFormat: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text\nDialogue: 0,0:00:01.00,0:00:02.00,Default,,0,0,0,,One\\NTwo\nDialogue: 0,0:00:03.00,0:00:04.00,Default,,0,0,0,,{\\p1}m 0 0 l 10 10{\\p0}"
        #expect(Subtitles.parse(lines).map(\.text) == ["One\nTwo"])
    }

    /// ASS files are often UTF-16: read either way round, with or without a byte-order mark.
    @Test func readsUTF16Files() {
        let text = Self.crunchyroll
        let little = Data([0xFF, 0xFE]) + text.data(using: .utf16LittleEndian)!
        let big = Data([0xFE, 0xFF]) + text.data(using: .utf16BigEndian)!
        let unmarked = text.data(using: .utf16LittleEndian)!
        for data in [little, big, unmarked, Data(text.utf8)] {
            #expect(Subtitles.parse(Subtitles.decode(data)).count == 6)
        }
    }

    /// A file off from its video by a fixed amount: nudged a quarter second at a time, kept to
    /// a twentieth of a second and ten seconds either way, remembered per show and source.
    @Test func subtitleTiming() {
        #expect(SubtitleTiming.normalized(0.26) == 0.25)
        #expect(SubtitleTiming.normalized(-0.249) == -0.25)
        #expect(SubtitleTiming.normalized(42) == 10)
        #expect(SubtitleTiming.normalized(0.01) == 0)
        #expect(SubtitleTiming.describe(0) == "on time")
        #expect(SubtitleTiming.describe(0.25) == "0.25 s later")
        #expect(SubtitleTiming.describe(-1.5) == "1.5 s earlier")
        let defaults = UserDefaults(suiteName: "subtitle-timing-\(UUID().uuidString)")!
        SubtitleTiming.save(0.5, showID: "frieren-481", source: .miruro, in: defaults)
        #expect(SubtitleTiming.saved(showID: "frieren-481", source: .miruro, in: defaults) == 0.5)
        #expect(SubtitleTiming.saved(showID: "frieren-481", source: .hianime, in: defaults) == 0) // per source
        SubtitleTiming.save(0, showID: "frieren-481", source: .miruro, in: defaults)
        #expect(SubtitleTiming.saved(showID: "frieren-481", source: .miruro, in: defaults) == 0)
    }

    /// A line is on screen from its start up to (not at) its end, to the frame.
    @Test func linesComeAndGoOnTheirTimes() {
        let cues = [WebVTT.Cue(start: 10, end: 12.5, text: "One"), WebVTT.Cue(start: 12.5, end: 14, text: "Two")]
        #expect(WebVTT.active(at: 9.99, in: cues).isEmpty)
        #expect(WebVTT.active(at: 10, in: cues).map(\.text) == ["One"])
        #expect(WebVTT.active(at: 12.49, in: cues).map(\.text) == ["One"])
        #expect(WebVTT.active(at: 12.5, in: cues).map(\.text) == ["Two"]) // no overlap at the hand-over
        #expect(WebVTT.active(at: 14, in: cues).isEmpty)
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
