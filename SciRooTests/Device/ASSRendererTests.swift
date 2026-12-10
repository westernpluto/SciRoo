import CoreGraphics
import Foundation
import Testing
@testable import SciRoo

/// libass, on the phone: ASS lines drawn where and as the file says, nothing between lines,
/// fades, and a sign that moves. Runs in the app's unit tests (iOS only).
@Suite("libass: ASS as written")
struct ASSRendererTests {
    static let frame = CGSize(width: 1280, height: 720)
    static let video = CGSize(width: 1920, height: 1080)

    /// How many pixels of the image are mostly opaque, and the bounds of those in each third
    /// of the frame's height that has any (top, middle, bottom).
    static func ink(_ frame: ASSRenderer.Frame) -> (count: Int, rows: Set<Int>) {
        let image = frame.image
        guard let data = image.dataProvider?.data, let bytes = CFDataGetBytePtr(data) else { return (0, []) }
        var count = 0
        var rows = Set<Int>()
        for y in 0..<image.height {
            for x in 0..<image.width where bytes[y * image.bytesPerRow + x * 4 + 3] > 200 {
                count += 1
                rows.insert(Int((frame.rect.minY + CGFloat(y)) / (Self.frame.height / 3)))
            }
        }
        return (count, rows)
    }

    @Test func drawsDialogueAlongTheBottomAndASignAlongTheTop() throws {
        let renderer = try #require(ASSRenderer(content: SubtitlesTests.crunchyroll))
        // 0:13: "Mom!" (Default, bottom) and "Thank you very much!" (OnTop)
        let result = renderer.renderNow(at: 13, frame: Self.frame, storage: Self.video)
        let frame = try #require(result.frame)
        #expect(result.changed)
        let ink = Self.ink(frame)
        #expect(ink.count > 500)
        #expect(ink.rows.contains(0)) // the sign, along the top
        #expect(ink.rows.contains(2)) // the dialogue, along the bottom
        #expect(!ink.rows.contains(1)) // nothing across the middle
        // the same moment again: nothing changed
        #expect(!renderer.renderNow(at: 13, frame: Self.frame, storage: Self.video).changed)
        // between lines: nothing
        #expect(renderer.renderNow(at: 14.5, frame: Self.frame, storage: Self.video).frame == nil)
    }

    @Test func placesASignWhereTheFileSays() throws {
        let renderer = try #require(ASSRenderer(content: SubtitlesTests.crunchyroll))
        // 0:16: "Peeps Pet Shop" at \pos(320,60) of a 640×360 canvas: centred, a sixth down
        let frame = try #require(renderer.renderNow(at: 16, frame: Self.frame, storage: Self.video).frame)
        #expect(abs(frame.rect.midX - Self.frame.width / 2) < 40)
        #expect(frame.rect.minY < Self.frame.height * 60 / 360 + 10)
    }

    @Test func fadesAndMovesAsWritten() throws {
        let file = #"""
        [Script Info]
        PlayResX: 640
        PlayResY: 360

        [V4+ Styles]
        Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding
        Style: Default,Arial,32,&H00FFFFFF,&H000000FF,&H00000000,&H00000000,0,0,0,0,100,100,0,0,1,2,0,5,10,10,10,1

        [Events]
        Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
        Dialogue: 0,0:00:01.00,0:00:03.00,Default,,0,0,0,,{\fad(1000,0)}Fading in
        Dialogue: 0,0:00:05.00,0:00:07.00,Default,,0,0,0,,{\move(100,180,540,180)}Moving
        """#
        let renderer = try #require(ASSRenderer(content: file))
        // a quarter of the way into its fade, less of it is opaque than once it's in
        let early = try #require(renderer.renderNow(at: 1.25, frame: Self.frame, storage: Self.video).frame)
        let full = try #require(renderer.renderNow(at: 2.5, frame: Self.frame, storage: Self.video).frame)
        #expect(Self.ink(early).count < Self.ink(full).count / 2)
        // the moving sign: further right later on
        let start = try #require(renderer.renderNow(at: 5.1, frame: Self.frame, storage: Self.video).frame)
        let later = try #require(renderer.renderNow(at: 6.5, frame: Self.frame, storage: Self.video).frame)
        #expect(later.rect.midX > start.rect.midX + 300)
    }

    @Test func notAnASSFile() {
        #expect(ASSRenderer(content: "WEBVTT\n\n00:01.000 --> 00:02.000\nHi\n") == nil)
    }
}
