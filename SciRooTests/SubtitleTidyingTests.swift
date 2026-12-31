import Foundation
import Testing
#if canImport(CoreGraphics)
import CoreGraphics
#endif
@testable import SciRoo

/// ASS typesetting converted to WebVTT or SRT without its places: what used to fill the screen
/// with drawing commands and lines on top of each other.
@Suite("Subtitles converted from ASS")
struct SubtitleTidyingTests {
    static func file(_ cues: [(start: Double, end: Double, text: String)]) -> String {
        func time(_ seconds: Double) -> String {
            String(format: "%02d:%02d:%06.3f", Int(seconds) / 3600, Int(seconds) / 60 % 60, seconds.truncatingRemainder(dividingBy: 60))
        }
        return "WEBVTT\n\n" + cues.map { "\(time($0.start)) --> \(time($0.end))\n\($0.text)" }.joined(separator: "\n\n") + "\n"
    }

    /// A game's status window: eight signs, a bar drawn beside each, over a line of dialogue.
    static let labels = ["Arlen", "Class", "Runesmith's Heir", "Rank", "Mythic", "Title", "The One Who Remains", "Level 42"]
    static let statusWindow = file(labels.flatMap { [(10.0, 16.0, $0), (10.0, 16.0, "m 0 0 l 75 0 75 6 0 6")] }
        + [(12.0, 14.0, "What is this window doing here?")])

    @Test(arguments: [
        ("m 0 0 l 75 0 75 6 0 6", ""),
        ("m 0 0", ""),
        ("m -12.5 0 b 10 0 20 5.5 20 15 b 20 25 10 30 0 30 l 0 0 c", ""),
        ("m 0 0 l 30 0 30 6 0 6 m 40 0 l 70 0 70 6 40 6", ""),
        ("m 0 0 l 30 0\n30 6 0 6", ""), // wrapped by the conversion
        ("m 0 0 l 30 0 30 6 0 6Title", "Title"), // the words after it run on
        ("Rank m 0 0 l 30 0 30 6 0 6", "Rank"),
        ("I'm 30 today", "I'm 30 today"),
        ("Room 5 0 1", "Room 5 0 1"),
        ("m 5 of them left", "m 5 of them left"),
        ("Team 1 2 let's go!", "Team 1 2 let's go!"),
    ])
    func drawingsAreNotWords(text: String, expected: String) {
        #expect(SubtitleTidying.withoutDrawings(text).trimmingCharacters(in: .whitespacesAndNewlines) == expected)
    }

    @Test func aDrawingIsNeverALine() {
        #expect(WebVTT.parse(Self.file([(1, 2, "m 0 0 l 75 0 75 6 0 6"), (1, 2, "<b>m 0 0 l 75 0 75 6 0 6</b>"),
                                        (3, 4, "{\\p1}m 0 0 l 9 9{\\p0}"), (5, 6, "{\\p2}12 4 l{\\p0}Hello")])).map(\.text) == ["Hello"])
    }

    /// The reported screen: the signs in one block along the top, the dialogue where it always is.
    @Test func aCrowdOfSignsIsOneBlockAndTheDialogueStays() throws {
        let cues = Subtitles.parse(Self.statusWindow)
        let shown = WebVTT.active(at: 13, in: cues)
        #expect(shown.count == 2)
        let block = try #require(shown.first), line = try #require(shown.last)
        #expect(block.look.isCrowded)
        #expect(block.look.alignment == 8)
        #expect(block.text.replacingOccurrences(of: "\u{00A0}", with: " ") == Self.labels.joined(separator: " · "))
        #expect(line.text == "What is this window doing here?")
        #expect(line.look == .standard)
        // the block's the same before and after the line, and gone when the window is
        #expect(WebVTT.active(at: 11, in: cues) == [block])
        #expect(WebVTT.active(at: 15, in: cues) == [block])
        #expect(WebVTT.active(at: 16, in: cues).isEmpty)
    }

    /// However many signs there are, the block stays a few lines long, the newest kept.
    @Test func theBlockStaysSmall() throws {
        let many = (0..<60).map { (10 + Double($0) * 0.2, 40.0, "Sign number \($0) of the wall") }
        let shown = WebVTT.active(at: 30, in: WebVTT.parse(Self.file(many)))
        let gathered = shown.filter { $0.look.isCrowded }
        let block = try #require(gathered.first)
        #expect(block.text.count <= SubtitleTidying.blockLimit)
        #expect(block.text.contains("59"))
        #expect(shown.count <= 3)
    }

    /// Windows opening one after another: a row each, their broken sentences whole again.
    @Test func eachWindowIsARow() throws {
        let cues = WebVTT.parse(Self.file([
            (10, 16, "Class"), (10, 16, "Runesmith's Heir"), (10, 16, "Rank"), (10, 16, "Mythic"),
            (11, 16, "* Carried weight is over the limit."), (11, 16, "Walking and crafting speed"), (11, 16, "is down by 100%"),
        ]))
        let block = try #require(WebVTT.active(at: 12, in: cues).first)
        #expect(block.text.replacingOccurrences(of: "\u{00A0}", with: " ")
            == "Class · Runesmith's Heir · Rank · Mythic\nCarried weight is over the limit. · Walking and crafting speed is down by 100%")
    }

    /// Someone talking over a notice, stopping the moment it goes: still someone talking.
    @Test func speechThatEndsWithASignIsSpeech() {
        let cues = WebVTT.parse(Self.file([
            (10, 12.5, "After all we signed,"), (10.4, 15, "<i>Goal: defeat the old captain\nand both of his guards.</i>"),
            (11.8, 15, "The captain? You've gotta be joking!"), (12.5, 15.4, "you went and broke your word\nover something this small..."),
        ]))
        let shown = WebVTT.active(at: 13, in: cues)
        #expect(shown.filter { $0.look.isCrowded }.map(\.text) == ["Goal: defeat the old captain and both of his guards."])
        #expect(shown.filter { !$0.look.isCrowded }.count == 2)
    }

    /// A small window's labels, in the order they're written, not stacked upwards over the picture.
    @Test func aFewLabelsTogetherAreOneWindow() {
        let cues = WebVTT.parse(Self.file([(10, 12, "<b>Currency</b>"), (10, 12, "<b>Gold</b>"), (10, 12, "<b>Silver</b>"), (10.5, 12, "That's all I have?")]))
        let shown = WebVTT.active(at: 11, in: cues)
        #expect(shown.map(\.text) == ["Currency · Gold · Silver", "That's all I have?"])
        #expect(shown.last?.look.isCrowded == false)
        // two people answering at once aren't
        let both = WebVTT.parse(Self.file([(10, 12, "Yes!"), (10, 12, "Of course!")]))
        #expect(both.allSatisfy { !$0.look.isCrowded })
    }

    /// A notice that says "you" is still a notice: it doesn't take the voice's place.
    @Test func aLongNoticeGivesWayToTheVoice() {
        let cues = WebVTT.parse(Self.file([
            (10, 15, "Order: Save the Baker's Oven"), (10.2, 15, "The night watch has noticed you\nand the order has begun.\nGood luck!"),
            (10.5, 14, "<i>You have accepted the order,\n\"Save the Baker's Oven.\"</i>"),
        ]))
        let shown = WebVTT.active(at: 12, in: cues)
        #expect(shown.filter { !$0.look.isCrowded }.map(\.text) == ["You have accepted the order,\n\"Save the Baker's Oven.\""])
        #expect(shown.first?.text.contains("Good luck!") == true)
    }

    /// A whole panel in one line, columns and all: in the block, though nothing else is up.
    @Test func aPanelInOneLineIsASign() throws {
        let panel = "No Name\nTitle: Night Baker\nSkills:\n[Kneading LV2]               [Proofing LV4]\n[Crust LV9]        [Glaze LV1]\n[Scoring LV2]"
        let cues = WebVTT.parse(Self.file([(1, 6, panel)]))
        let shown = WebVTT.active(at: 2, in: cues)
        #expect(shown.count == 1)
        #expect(shown.first?.look.isCrowded == true)
        #expect(shown.first?.text.replacingOccurrences(of: "\u{00A0}", with: " ")
            == "No Name · Title: Night Baker · Skills: · [Kneading LV2] · [Proofing LV4] · [Crust LV9] · [Glaze LV1] · [Scoring LV2]")
        // three rows is still someone's line
        #expect(WebVTT.parse(Self.file([(1, 6, "One thing,\nthen another,\nand then the last.")])).first?.look == .standard)
    }

    /// A list's points in one sign are told apart; its sentences aren't broken up.
    @Test func pointsInOneSign() throws {
        let sign = "Knows the old recipes.\n*Odds of a good crust\nare higher.\n*Can use any oven,\nat a cost."
        let block = try #require(WebVTT.active(at: 2, in: WebVTT.parse(Self.file([(1, 6, sign)]))).first)
        #expect(block.text.replacingOccurrences(of: "\u{00A0}", with: " ")
            == "Knows the old recipes. · Odds of a good crust are higher. · Can use any oven, at a cost.")
    }

    /// Everyday overlaps are left alone: two people at once, and a sign over them.
    @Test func aFewLinesTogetherStayAsTheyAre() {
        let cues = WebVTT.parse(Self.file([(1, 4, "Where were you?"), (2, 4, "Right here."), (2, 5, "Cafe Lumen")]))
        #expect(WebVTT.active(at: 3, in: cues).map(\.text) == ["Where were you?", "Right here.", "Cafe Lumen"])
        #expect(cues.allSatisfy { $0.look == .standard })
    }

    /// Lines that follow each other, a few hundredths over, are no crowd.
    @Test func dialogueHandingOverIsNoCrowd() {
        let lines = (0..<200).map { (Double($0) * 2, Double($0) * 2 + 2.04, "And then I said line \($0).") }
        let cues = WebVTT.parse(Self.file(lines))
        #expect(cues.count == 200)
        #expect(cues.allSatisfy { !$0.look.isCrowded })
    }

    /// A sign's glow and letters on a layer each, and a moving sign with a line for every frame.
    @Test func aRepeatedLineShowsOnce() {
        let layers = WebVTT.parse(Self.file([(1, 4, "Cafe Lumen"), (1, 4, "Cafe Lumen"), (1, 4, "<b>Cafe Lumen</b>")]))
        #expect(layers.map(\.text) == ["Cafe Lumen"])
        let everyFrame = (0..<48).map { frame -> (start: Double, end: Double, text: String) in
            let start = 1 + Double(frame) / 24
            return (start, start + 1.0 / 24, "Cafe Lumen")
        }
        let frames = WebVTT.parse(Self.file(everyFrame))
        #expect(frames.count == 1)
        #expect(abs((frames.first?.end ?? 0) - 3) < 0.01)
        // said again later, it's a line of its own
        #expect(WebVTT.parse(Self.file([(1, 2, "Run!"), (3, 4, "Run!")])).count == 2)
    }

    /// A song typeset a syllable at a time: nothing to read in the pieces.
    @Test func scrapsOfALineAreDropped() {
        let syllables = ["ka", "ze", "no", "u", "ta"].map { (1.0, 5.0, $0) }
        let cues = WebVTT.parse(Self.file(syllables + [(2, 4, "I can hear it.")]))
        #expect(WebVTT.active(at: 3, in: cues).map(\.text) == ["I can hear it."])
    }

    /// Signs that kept places of their own aren't gathered: they're where they belong.
    @Test func placedSignsKeepTheirPlaces() {
        let file = "WEBVTT\n\n" + (0..<6).map {
            "00:00:01.000 --> 00:00:04.000 line:\(10 + $0 * 12)% position:\(15 + $0 * 12)%\nSign \($0)"
        }.joined(separator: "\n\n")
        let cues = WebVTT.parse(file)
        #expect(cues.count == 6)
        #expect(cues.allSatisfy { !$0.look.isCrowded })
    }

    @Test func aMissingBlankLineEndsACueToo() {
        let srt = "1\n00:00:01,000 --> 00:00:02,000\nOne\n2\n00:00:03,000 --> 00:00:04,000\nTwo\n"
        #expect(WebVTT.parse(srt).map(\.text) == ["One", "Two"])
        #expect(WebVTT.parse(srt).map(\.start) == [1, 3])
    }

    @Test func fontColoursInSRT() {
        let srt = "1\n00:00:01,000 --> 00:00:02,000\n<font color=\"#ffff00\">Yellow</font>\n\n2\n00:00:03,000 --> 00:00:04,000\n<font color=cyan face=\"Arial\">Blue</font>\n"
        #expect(WebVTT.parse(srt).map(\.look.color) == [.init(red: 1, green: 1, blue: 0), .init(red: 0, green: 1, blue: 1)])
    }

    /// Listed as ASS and WebVTT both, a track is read as ASS: its signs still have their places.
    @Test func theStyledFileFirst() {
        func track(_ label: String, _ file: String, isDefault: Bool = false) -> SubtitleTrack {
            SubtitleTrack(label: label, url: URL(string: "https://subs.example/\(file)")!, isDefault: isDefault)
        }
        let tracks = [track("English", "en.vtt", isDefault: true), track("English CC", "cc.ass"), track("English", "en.ass")]
        #expect(Subtitles.ranked(tracks).map(\.url.lastPathComponent) == ["en.ass", "en.vtt", "cc.ass"])
    }

    /// The most a file can throw at it stays quick.
    @Test func aHugeFileIsQuick() {
        let cues = (0..<20_000).map { WebVTT.Cue(start: Double($0) * 0.05, end: Double($0) * 0.05 + 2, text: "Sign \($0 % 997)") }
        let clock = ContinuousClock()
        #expect(clock.measure { _ = SubtitleTidying.tidied(cues) } < .seconds(5))
    }
}

/// Lines on the screen: at their edge, clear of each other and of the controls.
@Suite("Placing subtitles")
struct SubtitlePlacerTests {
    static let bounds = CGRect(x: 0, y: 0, width: 1000, height: 703)
    static let picture = CGRect(x: 0, y: 70, width: 1000, height: 562)

    static func placer(inset: CGFloat = 14) -> SubtitlePlacer { SubtitlePlacer(picture: picture, bounds: bounds, bottomInset: inset) }
    static func look(_ alignment: Int, across: Double? = nil) -> SubtitleLook {
        var look = SubtitleLook.standard
        look.alignment = alignment
        look.across = across
        return look
    }

    /// No two lines ever cover each other, however many there are, at every edge at once.
    @Test func linesNeverCoverEachOther() {
        let lines = (0..<40).map { (look: Self.look([2, 8, 1, 3, 5][$0 % 5]), size: CGSize(width: 200 + Double($0 * 17 % 300), height: 42)) }
        let frames = Self.placer().frames(for: lines).compactMap { $0 }
        #expect(frames.count > 10)
        for (index, frame) in frames.enumerated() {
            #expect(Self.bounds.contains(frame))
            for other in frames.dropFirst(index + 1) { #expect(!frame.intersects(other)) }
        }
    }

    @Test func stacksUpFromTheBottomAndDownFromTheTop() throws {
        let size = CGSize(width: 300, height: 40)
        let frames = Self.placer().frames(for: [(Self.look(2), size), (Self.look(2), size), (Self.look(8), size), (Self.look(8), size)]).compactMap { $0 }
        try #require(frames.count == 4)
        #expect(abs(frames[0].maxY - (632 - 0.05 * 562)) < 0.5)
        #expect(frames[1].maxY <= frames[0].minY)
        #expect(abs(frames[2].minY - (70 + 0.05 * 562)) < 0.5)
        #expect(frames[3].minY >= frames[2].maxY)
        #expect(frames.allSatisfy { abs($0.midX - 500) < 0.5 })
    }

    /// A WebVTT line with a position lifts over the controls like any other, and stacks.
    @Test func aLineAcrossThePictureLiftsAndStacks() throws {
        let size = CGSize(width: 300, height: 40)
        let frames = Self.placer(inset: 200).frames(for: [(Self.look(2, across: 0.3), size), (Self.look(2), size)]).compactMap { $0 }
        try #require(frames.count == 2)
        #expect(abs(frames[0].midX - 300) < 0.5)
        #expect(frames[0].maxY <= 703 - 200 + 0.5)
        #expect(!frames[0].intersects(frames[1]))
    }

    /// A sign along the top is clear of the title bar while the controls are up.
    @Test func topLinesClearTheTitleBar() {
        let size = CGSize(width: 300, height: 40)
        let whole = CGRect(x: 0, y: 0, width: 874, height: 402)
        let placer = SubtitlePlacer(picture: whole, bounds: whole, bottomInset: 96, topInset: 68)
        #expect(placer.frames(for: [(Self.look(8), size)])[0]?.minY == 68)
        // letterboxed below the bar already: nothing to clear
        #expect(abs((Self.placer().frames(for: [(Self.look(8), size)])[0]?.minY ?? 0) - 98.1) < 0.1)
    }

    @Test func aPositionedSignIsWhereItSays() {
        var sign = SubtitleLook.standard
        sign.alignment = 5
        sign.position = .init(x: 0.25, y: 0.5)
        let frame = Self.placer().frames(for: [(sign, CGSize(width: 100, height: 30))])[0]
        #expect(frame.map { CGPoint(x: $0.midX, y: $0.midY) } == CGPoint(x: 250, y: 351))
    }

    /// A line too long for the screen still shows.
    @Test func aLoneLineAlwaysShows() {
        #expect(Self.placer().frames(for: [(Self.look(2), CGSize(width: 1200, height: 900))])[0]?.origin == .zero)
    }
}
