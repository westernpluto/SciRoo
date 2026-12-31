import SwiftUI
import Testing
import UIKit
@testable import SciRoo

/// The app's own subtitle overlay on the phone, with the kind of file that used to fill the
/// screen: a game's status windows, typeset in ASS, converted to WebVTT without their places.
@Suite("Subtitle overlay: a crowd of signs")
struct SubtitleOverlayTests {
    /// Three windows of signs over one line of dialogue. The conversion kept every sign's
    /// words, dropped where they go, and left the windows' vector drawings in as text.
    static let statusWindows: String = {
        var file = "WEBVTT\n"
        func cue(_ start: String, _ end: String, _ text: String) {
            file += "\n00:00:\(start) --> 00:00:\(end)\n\(text)\n"
        }
        for (label, bar) in [("Arlen", "m 0 0 l 40 0 40 8 0 8"), ("Class", "m 0 0 l 30 0 30 6 0 6"),
                             ("Runesmith's Heir", "m 0 0 l 75 0 75 6 0 6"), ("Rank", "m 0 0 l 30 0 30 6 0 6"),
                             ("Mythic", "m 0 0 l 75 0 75 6 0 6"), ("Title", "m 0 0 l 30 0 30 6 0 6"),
                             ("The One Who Remains", "m 0 0 l 75 0 75 6 0 6")] {
            cue("10.000", "16.000", label)
            cue("10.000", "16.000", bar)
        }
        for line in ["* Carried weight is over the limit.", "Walking and crafting speed", "is down by 100%"] {
            cue("11.000", "16.000", line)
            cue("11.000", "16.000", line) // its glow, on a layer of its own
        }
        for line in ["* Adds options when crafting", "and raises the odds of upgrades", "* Can wear any gear,", "with a penalty for its limits."] {
            cue("12.000", "16.000", line)
        }
        cue("12.500", "14.500", "What is this window doing here?")
        return file
    }()

    static let landscape = CGSize(width: 1000, height: 703), folded = CGSize(width: 466, height: 678)

    @Test func aCrowdOfSignsLeavesThePictureClear() async throws {
        let cues = Subtitles.parse(Self.statusWindows)
        let shown = WebVTT.active(at: 13, in: cues)
        #expect(shown.count == 2) // the signs' block and the line of dialogue
        #expect(shown.allSatisfy { !$0.text.contains("m 0 0 l") })
        #expect(shown.last?.text == "What is this window doing here?")
        for (name, size) in [("landscape", Self.landscape), ("folded", Self.folded)] {
            await Snapshots.render(SubtitleSample(cues: shown), size: .init(name: name, size: size), name: "crowd", settle: .milliseconds(400))
            await Snapshots.render(SubtitleSample(cues: shown, scale: 1.6, bottomInset: 96), size: .init(name: name, size: size),
                                   name: "crowd-large-lifted", settle: .milliseconds(400))
        }
    }

    /// Everyday lines, all up together: a plain one, italics, a sign at the top, one to a side.
    @Test func everydayLines() async {
        let file = """
        WEBVTT

        00:00:01.000 --> 00:00:09.000
        I never said that. <i>Did I?</i>

        00:00:01.000 --> 00:00:09.000
        <i>(He isn't listening…)</i>

        00:00:01.000 --> 00:00:09.000 line:5%
        [Cafe Lumen]

        00:00:01.000 --> 00:00:09.000 line:84%,end position:20%,start align:start
        Over here!
        """
        let shown = WebVTT.active(at: 5, in: Subtitles.parse(file))
        #expect(shown.count == 4)
        for (name, size) in [("landscape", Self.landscape), ("folded", Self.folded)] {
            await Snapshots.render(SubtitleSample(cues: shown), size: .init(name: name, size: size), name: "everyday", settle: .milliseconds(400))
        }
    }

    /// The lines as laid out on the phone: each its own space, all of them on the screen.
    @Test(arguments: [0.7, 1.0, 1.6])
    func nothingOverlaps(scale: Double) {
        let lines = (0..<14).map { WebVTT.Cue(start: 0, end: 9, text: "Line \($0), long enough to matter here", look: .standard) }
        let picture = SubtitleOverlay.pictureRect(video: CGSize(width: 1920, height: 1080), in: Self.landscape, fill: false)
        let placer = SubtitlePlacer(picture: picture, bounds: CGRect(origin: .zero, size: Self.landscape), bottomInset: 14)
        let measured = lines.map { cue in
            let host = UIHostingController(rootView: SubtitleLineView(cue: cue, pictureSize: picture.size, scale: scale))
            return (look: cue.look, size: host.sizeThatFits(in: CGSize(width: placer.width(for: cue.look), height: .greatestFiniteMagnitude)))
        }
        let frames = placer.frames(for: measured).compactMap { $0 }
        #expect(frames.count >= 4)
        for (index, frame) in frames.enumerated() {
            #expect(frame.minY >= 0 && frame.maxY <= Self.landscape.height)
            for other in frames.dropFirst(index + 1) { #expect(!frame.intersects(other)) }
        }
    }
}
