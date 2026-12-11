import CoreGraphics
import Foundation
import Testing
@testable import SciRoo

/// SciRoo's ASS renderer, on the phone: ASS lines drawn where and as the file says, nothing between lines,
/// fades, and a sign that moves. Runs in the app's unit tests (iOS only).
@Suite("ASS renderer: as written")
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

    @Test func zoomedToFillKeepsDialogueOnScreenAndSignsOnThePicture() throws {
        let file = #"""
        [Script Info]
        PlayResX: 640
        PlayResY: 360

        [V4+ Styles]
        Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding
        Style: Default,Arial,32,&H00FFFFFF,&H000000FF,&H00000000,&H00000000,0,0,0,0,100,100,0,0,1,2,0,2,10,10,10,1

        [Events]
        Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
        Dialogue: 0,0:00:01.00,0:00:02.00,Default,,0,0,0,,Thank you so very much for everything you have done for all of us
        Dialogue: 0,0:00:03.00,0:00:04.00,Default,,0,0,0,,{\an4\pos(400,180)}Sign
        """#
        let renderer = try #require(ASSRenderer(content: file))
        // a square screen showing a 16:9 picture zoomed to fill it: 280 pixels cut off each side
        let screen = CGSize(width: 720, height: 720)
        let picture = CGRect(x: -280, y: 0, width: 1280, height: 720)
        let dialogue = try #require(renderer.renderNow(at: 1.5, frame: screen, picture: picture, storage: Self.video).frame)
        #expect(dialogue.rect.minX >= 0 && dialogue.rect.maxX <= screen.width)
        #expect(dialogue.rect.minY > screen.height / 2)
        // the sign's left edge at 400 of 640 across the whole picture: 800 in, 520 on screen
        let sign = try #require(renderer.renderNow(at: 3.5, frame: screen, picture: picture, storage: Self.video).frame)
        #expect(abs(sign.rect.minX - 520) < 16)
    }

    @Test func theTextSizeAndLiftAskedForGoToDialogueNotSigns() throws {
        let file = #"""
        [Script Info]
        PlayResX: 640
        PlayResY: 360

        [V4+ Styles]
        Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding
        Style: Default,Arial,24,&H00FFFFFF,&H000000FF,&H00000000,&H00000000,0,0,0,0,100,100,0,0,1,2,0,2,10,10,10,1

        [Events]
        Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
        Dialogue: 0,0:00:01.00,0:00:02.00,Default,,0,0,0,,Dialogue
        Dialogue: 0,0:00:03.00,0:00:04.00,Default,,0,0,0,,{\pos(320,180)}Sign
        """#
        let plain = try #require(ASSRenderer(content: file))
        let bigger = try #require(ASSRenderer(content: file))
        let asked = ASSRenderer.Options(textScale: 1.5, lift: 20)
        let line = try #require(plain.renderNow(at: 1.5, frame: Self.frame, storage: Self.video).frame)
        let big = try #require(bigger.renderNow(at: 1.5, frame: Self.frame, storage: Self.video, options: asked).frame)
        #expect(big.rect.height > line.rect.height * 1.3)
        // lifted a fifth of the way up
        #expect(big.rect.maxY < line.rect.maxY - Self.frame.height * 0.15)
        let sign = try #require(plain.renderNow(at: 3.5, frame: Self.frame, storage: Self.video).frame)
        let same = try #require(bigger.renderNow(at: 3.5, frame: Self.frame, storage: Self.video, options: asked).frame)
        #expect(abs(same.rect.height - sign.rect.height) < 4)
        #expect(abs(same.rect.midY - sign.rect.midY) < 4)
    }

    /// The colour (unpremultiplied) and coverage of the frame's pixel at `x`, `y` (frame pixels).
    static func pixel(_ frame: ASSRenderer.Frame, x: Int, y: Int) -> (red: Int, green: Int, blue: Int, alpha: Int) {
        let image = frame.image
        let column = x - Int(frame.rect.minX), row = y - Int(frame.rect.minY)
        guard column >= 0, row >= 0, column < image.width, row < image.height,
              let data = image.dataProvider?.data, let bytes = CFDataGetBytePtr(data) else { return (0, 0, 0, 0) }
        let at = row * image.bytesPerRow + column * 4
        let alpha = Int(bytes[at + 3])
        guard alpha > 0 else { return (0, 0, 0, 0) }
        return (Int(bytes[at]) * 255 / alpha, Int(bytes[at + 1]) * 255 / alpha, Int(bytes[at + 2]) * 255 / alpha, alpha)
    }

    static let effects = #"""
    [Script Info]
    PlayResX: 640
    PlayResY: 360
    ScaledBorderAndShadow: yes

    [V4+ Styles]
    Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding
    Style: Default,Arial,40,&H00FFFFFF,&H00FF0000,&H00000000,&H00000000,0,0,0,0,100,100,0,0,1,0,0,2,10,10,10,1
    Style: Box,Arial,30,&H00FFFFFF,&H00FF0000,&H000000FF,&H00000000,0,0,0,0,100,100,0,0,3,4,0,2,10,10,10,1

    [Events]
    Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
    Dialogue: 0,0:00:00.00,0:00:04.00,Default,,0,0,0,,{\an5\pos(320,180)\kf200}MMMMMMMM
    Dialogue: 0,0:00:10.00,0:00:11.00,Default,,0,0,0,,{\an7\pos(40,40)\p1}m 0 0 l 60 0 60 30 0 30
    Dialogue: 0,0:00:12.00,0:00:13.00,Default,,0,0,0,,{\an5\pos(320,180)\clip(300,0,340,360)}MMMMMMMM
    Dialogue: 0,0:00:14.00,0:00:15.00,Default,,0,0,0,,{\an5\pos(320,180)\frz90}MMMMMMMM
    Dialogue: 0,0:00:16.00,0:00:17.00,Default,,0,0,0,,First line
    Dialogue: 0,0:00:16.00,0:00:17.00,Default,,0,0,0,,Second line
    Dialogue: 0,0:00:18.00,0:00:19.00,Box,,0,0,0,,Boxed
    Dialogue: 0,0:00:20.00,0:00:21.00,Default,,0,0,0,,{\an5\pos(320,180)\frx80}MMMMMMMM
    """#

    @Test func karaokeSweepsAcrossASyllable() throws {
        let renderer = try #require(ASSRenderer(content: Self.effects))
        // halfway through: the left half sung (primary, white), the right half not (secondary, blue)
        let frame = try #require(renderer.renderNow(at: 1, frame: Self.frame, storage: Self.video).frame)
        let y = Int(frame.rect.midY)
        var left = (white: 0, blue: 0), right = (white: 0, blue: 0)
        for x in Int(frame.rect.minX)..<Int(frame.rect.maxX) {
            let pixel = Self.pixel(frame, x: x, y: y)
            guard pixel.alpha > 200 else { continue }
            let white = pixel.red > 200 && pixel.green > 200, blue = pixel.blue > 200 && pixel.red < 60
            if x < 600 { left.white += white ? 1 : 0; left.blue += blue ? 1 : 0 } else if x > 680 { right.white += white ? 1 : 0; right.blue += blue ? 1 : 0 }
        }
        #expect(left.white > 20 && left.blue == 0)
        #expect(right.blue > 20 && right.white == 0)
    }

    @Test func drawsADrawingWhereItSays() throws {
        let renderer = try #require(ASSRenderer(content: Self.effects))
        // a 60×30 box from (40,40) on the canvas: twice that in a 1280×720 frame
        let frame = try #require(renderer.renderNow(at: 10.5, frame: Self.frame, storage: Self.video).frame)
        #expect(abs(frame.rect.minX - 80) <= 2 && abs(frame.rect.minY - 80) <= 2)
        #expect(abs(frame.rect.width - 120) <= 3 && abs(frame.rect.height - 60) <= 3)
        #expect(Self.pixel(frame, x: 140, y: 110).alpha == 255)
    }

    @Test func clipsToTheBoxGiven() throws {
        let renderer = try #require(ASSRenderer(content: Self.effects))
        // \clip(300,0,340,360): only 600–680 across shows
        let frame = try #require(renderer.renderNow(at: 12.5, frame: Self.frame, storage: Self.video).frame)
        #expect(frame.rect.minX >= 599 && frame.rect.maxX <= 681)
    }

    @Test func turnsAboutItsOrigin() throws {
        let renderer = try #require(ASSRenderer(content: Self.effects))
        // \frz90: the wide line stands up, still centred on its spot
        let turned = try #require(renderer.renderNow(at: 14.5, frame: Self.frame, storage: Self.video).frame)
        #expect(turned.rect.height > turned.rect.width * 2)
        #expect(abs(turned.rect.midX - 640) < 30 && abs(turned.rect.midY - 360) < 30)
        // \frx80: tipped away almost edge-on, it's much shorter than it is wide
        let tipped = try #require(renderer.renderNow(at: 20.5, frame: Self.frame, storage: Self.video).frame)
        #expect(tipped.rect.height < 40 && tipped.rect.width > 300)
    }

    @Test func linesUpTogetherMakeRoomForEachOther() throws {
        let renderer = try #require(ASSRenderer(content: Self.effects))
        let frame = try #require(renderer.renderNow(at: 16.5, frame: Self.frame, storage: Self.video).frame)
        // two lines along the bottom, one above the other (80 pixels a line): from the upper one's
        // capitals to the lower one's baseline
        #expect(frame.rect.height > 110 && frame.rect.height < 165)
        #expect(abs(frame.rect.maxY - (720 - 20)) < 30)
    }

    @Test func boxesInTheOutlineColour() throws {
        let renderer = try #require(ASSRenderer(content: Self.effects))
        let frame = try #require(renderer.renderNow(at: 18.5, frame: Self.frame, storage: Self.video).frame)
        // the box's corner: red (&H000000FF), opaque
        let corner = Self.pixel(frame, x: Int(frame.rect.minX) + 3, y: Int(frame.rect.minY) + 3)
        #expect(corner.alpha == 255 && corner.red > 240 && corner.green < 20)
    }

    static func script(_ events: String, info: String = "", style: String = "Default,Arial,40,&H00FFFFFF,&H00FF0000,&H00000000,&H00000000,0,0,0,0,100,100,0,0,1,0,0,2,10,10,10,1") -> String {
        """
        [Script Info]
        PlayResX: 640
        PlayResY: 360
        ScaledBorderAndShadow: yes
        \(info)

        [V4+ Styles]
        Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding
        Style: \(style)

        [Events]
        Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
        \(events)
        """
    }

    @Test func aBannerCrossesTheScreen() throws {
        // 10 ms a canvas pixel, right to left: a second in, its left edge is 100 in from the right
        let renderer = try #require(ASSRenderer(content: Self.script("Dialogue: 0,0:00:00.00,0:00:20.00,Default,,0,0,0,Banner;10,A banner across")))
        let frame = try #require(renderer.renderNow(at: 1, frame: Self.frame, storage: Self.video).frame)
        #expect(abs(frame.rect.minX - 1080) < 12)
        #expect(frame.rect.maxX <= 1280)
        // left to right: it comes in from the left
        let reverse = try #require(ASSRenderer(content: Self.script("Dialogue: 0,0:00:00.00,0:00:20.00,Default,,0,0,0,Banner;10;1,A banner across")))
        let entering = try #require(reverse.renderNow(at: 1, frame: Self.frame, storage: Self.video).frame)
        #expect(entering.rect.minX >= 0 && abs(entering.rect.maxX - 200) < 12)
    }

    @Test func textScrollsThroughItsBand() throws {
        // up through 100–300, 10 ms a pixel: a second in, its top is at 200 (400 in the frame)
        let renderer = try #require(ASSRenderer(content: Self.script("Dialogue: 0,0:00:00.00,0:00:20.00,Default,,0,0,0,Scroll up;100;300;10,Rolling credits")))
        let frame = try #require(renderer.renderNow(at: 1, frame: Self.frame, storage: Self.video).frame)
        #expect(frame.rect.minY >= 400 && frame.rect.minY < 440)
        // just in: only the part inside the band shows
        let peeking = try #require(renderer.renderNow(at: 0.2, frame: Self.frame, storage: Self.video).frame)
        #expect(peeking.rect.maxY <= 601)
        #expect(peeking.rect.height < 40)
    }

    @Test func verticalFontsStandCJKUpright() throws {
        // 一 is a flat stroke; in an @ font it's turned a quarter, standing up
        let flat = try #require(ASSRenderer(content: Self.script(#"Dialogue: 0,0:00:00.00,0:00:05.00,Default,,0,0,0,,{\an5\pos(320,180)}一"#)))
        let lying = try #require(flat.renderNow(at: 1, frame: Self.frame, storage: Self.video).frame)
        #expect(lying.rect.width > lying.rect.height * 3)
        let vertical = try #require(ASSRenderer(content: Self.script(#"Dialogue: 0,0:00:00.00,0:00:05.00,Default,,0,0,0,,{\an5\pos(320,180)\fn@Arial}一"#)))
        let standing = try #require(vertical.renderNow(at: 1, frame: Self.frame, storage: Self.video).frame)
        #expect(standing.rect.height > standing.rect.width * 3)
    }

    @Test func kernsOnlyWhenTheScriptAsks() throws {
        let line = #"Dialogue: 0,0:00:00.00,0:00:05.00,Default,,0,0,0,,{\an5\pos(320,180)}AVAVAVAVAVAV"#
        let plain = try #require(ASSRenderer(content: Self.script(line)))
        let kerned = try #require(ASSRenderer(content: Self.script(line, info: "Kerning: yes")))
        let wide = try #require(plain.renderNow(at: 1, frame: Self.frame, storage: Self.video).frame)
        let tight = try #require(kerned.renderNow(at: 1, frame: Self.frame, storage: Self.video).frame)
        #expect(tight.rect.width < wide.rect.width - 10)
    }

    @Test func borderStyle4BoxesTheWholeLine() throws {
        let style = "Box,Arial,30,&H00FFFFFF,&H000000FF,&H00000000,&H00FF0000,0,0,0,0,100,100,0,0,4,4,0,2,10,10,10,1"
        let renderer = try #require(ASSRenderer(content: Self.script(#"Dialogue: 0,0:00:00.00,0:00:05.00,Box,,0,0,0,,First row\Nand a longer second row"#, style: style)))
        let frame = try #require(renderer.renderNow(at: 1, frame: Self.frame, storage: Self.video).frame)
        // one box, in the back colour (blue), from corner to corner, over the short row's sides too
        let topLeft = Self.pixel(frame, x: Int(frame.rect.minX) + 6, y: Int(frame.rect.minY) + 4)
        let topRight = Self.pixel(frame, x: Int(frame.rect.maxX) - 7, y: Int(frame.rect.minY) + 4)
        #expect(topLeft.alpha == 255 && topLeft.blue > 240 && topLeft.red < 20)
        #expect(topRight.alpha == 255 && topRight.blue > 240)
    }

    @Test func drawsColourEmoji() throws {
        let renderer = try #require(ASSRenderer(content: Self.script(#"Dialogue: 0,0:00:00.00,0:00:05.00,Default,,0,0,0,,{\an5\pos(320,180)}😀"#)))
        let frame = try #require(renderer.renderNow(at: 1, frame: Self.frame, storage: Self.video).frame)
        // a yellow face, not a white glyph
        var yellow = 0
        for y in stride(from: Int(frame.rect.minY), to: Int(frame.rect.maxY), by: 2) {
            for x in stride(from: Int(frame.rect.minX), to: Int(frame.rect.maxX), by: 2) {
                let pixel = Self.pixel(frame, x: x, y: y)
                if pixel.alpha > 200, pixel.red > 200, pixel.green > 140, pixel.blue < 120 { yellow += 1 }
            }
        }
        #expect(yellow > 50)
    }

    @Test func correctsColoursForTheVideosMatrix() throws {
        let line = #"Dialogue: 0,0:00:00.00,0:00:05.00,Default,,0,0,0,,{\an5\pos(320,180)\c&H0000FF&\fs80}██"#
        func middle(_ info: String) throws -> (red: Int, green: Int, blue: Int, alpha: Int) {
            let renderer = try #require(ASSRenderer(content: Self.script(line, info: info)))
            let frame = try #require(renderer.renderNow(at: 1, frame: Self.frame, storage: Self.video).frame)
            return Self.pixel(frame, x: Int(frame.rect.midX), y: Int(frame.rect.midY))
        }
        // red chosen against BT.601, shown on HD (BT.709) video: as the typesetter saw it
        let corrected = try middle("YCbCr Matrix: TV.601")
        #expect(corrected.red > 240 && corrected.green > 15)
        let asWritten = try middle("YCbCr Matrix: TV.709")
        #expect(asWritten.red > 240 && asWritten.green < 5)
    }

    @Test func reverseCollisionsStackTheOtherWay() throws {
        let lines = """
        Dialogue: 0,0:00:00.00,0:00:05.00,Default,,0,0,0,,{\\an5}First
        Dialogue: 0,0:00:00.00,0:00:05.00,Default,,0,0,0,,{\\an5}Second
        """
        let normal = try #require(ASSRenderer(content: Self.script(lines)))
        let reverse = try #require(ASSRenderer(content: Self.script(lines, info: "Collisions: Reverse")))
        // middle lines make room downwards (as VSFilter's and libass's do); reversed, upwards
        let down = try #require(normal.renderNow(at: 1, frame: Self.frame, storage: Self.video).frame)
        let up = try #require(reverse.renderNow(at: 1, frame: Self.frame, storage: Self.video).frame)
        #expect(down.rect.midY > up.rect.midY + 40)
    }

    @Test func karaokeSweepsRightToLeftInRightToLeftText() throws {
        let renderer = try #require(ASSRenderer(content: Self.script(#"Dialogue: 0,0:00:00.00,0:00:04.00,Default,,0,0,0,,{\an5\pos(320,180)\kf200}שלוםשלוםשלום"#)))
        let frame = try #require(renderer.renderNow(at: 1, frame: Self.frame, storage: Self.video).frame)
        let y = Int(frame.rect.midY)
        var left = (white: 0, blue: 0), right = (white: 0, blue: 0)
        for x in Int(frame.rect.minX)..<Int(frame.rect.maxX) {
            let pixel = Self.pixel(frame, x: x, y: y)
            guard pixel.alpha > 200 else { continue }
            let white = pixel.red > 200 && pixel.green > 200, blue = pixel.blue > 200 && pixel.red < 60
            if x < Int(frame.rect.midX) - 30 { left.white += white ? 1 : 0; left.blue += blue ? 1 : 0 }
            if x > Int(frame.rect.midX) + 30 { right.white += white ? 1 : 0; right.blue += blue ? 1 : 0 }
        }
        // sung from the right: the right half white (primary), the left still blue (secondary)
        #expect(right.white > 10 && right.blue == 0)
        #expect(left.blue > 10 && left.white == 0)
    }

    @Test func notAnASSFile() {
        #expect(ASSRenderer(content: "WEBVTT\n\n00:01.000 --> 00:02.000\nHi\n") == nil)
    }
}
