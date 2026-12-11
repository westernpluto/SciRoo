import Foundation
import Testing
@testable import SciRoo

/// SciRoo's own ASS engine, the parts that run anywhere: reading scripts, playing override
/// tags out over time, drawings, coverage masks (softening, clipping, blending) and lines
/// making room for each other.
@Suite("ASS engine")
struct ASSEngineTests {
    static let script = #"""
    [Script Info]
    PlayResX: 640
    PlayResY: 360
    WrapStyle: 0
    ScaledBorderAndShadow: yes

    [V4+ Styles]
    Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding
    Style: Default,Arial,20,&H00FFFFFF,&H000000FF,&H00000000,&H80000000,0,0,0,0,100,100,0,0,1,2,1,2,10,10,10,1
    Style: Sign,Georgia,30,&H0000FFFF,&H000000FF,&H00101010,&H00000000,-1,-1,0,0,120,100,1.5,5,1,3,0,8,20,20,30,1

    [Events]
    Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
    Dialogue: 0,0:00:01.00,0:00:03.00,Default,,0,0,0,,Hello, world
    Dialogue: 2,0:00:02.50,0:00:04.00,*Sign,,0,0,25,,{\pos(320,40)}Sign
    """#

    static func event(_ text: String, start: Double = 0, end: Double = 2) -> ASSScript.Event {
        ASSScript.Event(index: 0, start: start, end: end, style: "Default", text: text)
    }

    static func line(_ text: String, at time: Double, start: Double = 0, end: Double = 2) throws -> ASSTags.Line {
        let script = try #require(ASSScript(Self.script))
        return ASSTags.line(event(text, start: start, end: end), in: script, at: time)
    }

    // MARK: Scripts

    @Test func readsTheCanvasStylesAndEvents() throws {
        let script = try #require(ASSScript(Self.script))
        #expect(script.playResX == 640 && script.playResY == 360)
        #expect(script.scaledBorderAndShadow)
        #expect(script.styles.map(\.name) == ["Default", "Sign"])
        let sign = script.style(named: "*Sign")
        #expect(sign.fontName == "Georgia" && sign.fontSize == 30 && sign.weight == 700 && sign.italic)
        #expect(sign.primary == ASSScript.Color(red: 255, green: 255, blue: 0))
        #expect(sign.scaleX == 1.2 && sign.spacing == 1.5 && sign.angle == 5 && sign.alignment == 8 && sign.marginV == 30)
        #expect(script.style(named: "Default").back.alpha == 0x80)
        #expect(script.events.count == 2)
        let second = script.events[1]
        #expect(second.layer == 2 && second.start == 2.5 && second.end == 4 && second.marginV == 25 && second.marginL == nil)
        #expect(script.events[0].text == "Hello, world")
        // a style it doesn't have: Default
        #expect(script.style(named: "Nope").name == "Default")
    }

    @Test func fillsInTheCanvasWhenUnsaid() throws {
        let none = try #require(ASSScript("[Script Info]\n[Events]\n"))
        #expect(none.playResX == 384 && none.playResY == 288)
        let wide = try #require(ASSScript("[Script Info]\nPlayResX: 1280\n"))
        #expect(wide.playResY == 1024)
        let tall = try #require(ASSScript("[Script Info]\nPlayResY: 720\n"))
        #expect(tall.playResX == 960)
        #expect(ASSScript("WEBVTT\n\n00:01.000 --> 00:02.000\nHi\n") == nil)
    }

    @Test func readsColoursAsWritten() {
        #expect(ASSScript.Color.parse("&H000000FF") == ASSScript.Color(red: 255, green: 0, blue: 0))
        #expect(ASSScript.Color.parse("&H80FF0000")?.alpha == 0x80)
        #expect(ASSScript.Color.parse("&HFF0000&")?.blue == 255)
        #expect(ASSScript.Color.parse("16777215") == ASSScript.Color.white)
        #expect(ASSScript.hexNumber("&H00FFFF&") == 0x00FFFF)
        #expect(ASSScript.hexNumber("H80zz") == 0x80)
    }

    @Test func readsTheFontsItCarries() throws {
        let bytes: [UInt8] = Array(0..<200).map { UInt8($0 * 7 % 256) }
        let encoded = Self.uuencode(bytes)
        let lines = stride(from: 0, to: encoded.count, by: 80).map { start -> String in
            let from = encoded.index(encoded.startIndex, offsetBy: start)
            let to = encoded.index(from, offsetBy: min(80, encoded.count - start))
            return String(encoded[from..<to])
        }
        let text = "[Script Info]\nPlayResX: 640\n\n[Fonts]\nfontname: test_0.ttf\n" + lines.joined(separator: "\n") + "\n\n[Events]\n"
        let script = try #require(ASSScript(text))
        #expect(script.fonts.count == 1)
        #expect(script.fonts.first.map(Array.init) == bytes)
    }

    /// ASS's uuencoding, for the test: three bytes to four characters (offset by 33).
    static func uuencode(_ bytes: [UInt8]) -> String {
        var out = ""
        var index = 0
        func char(_ value: UInt32) -> Character { Character(UnicodeScalar(UInt8(value & 63) + 33)) }
        while index + 3 <= bytes.count {
            let value = UInt32(bytes[index]) << 16 | UInt32(bytes[index + 1]) << 8 | UInt32(bytes[index + 2])
            out.append(char(value >> 18)); out.append(char(value >> 12)); out.append(char(value >> 6)); out.append(char(value))
            index += 3
        }
        let rest = bytes.count - index
        if rest == 1 {
            let value = UInt32(bytes[index]) << 16
            out.append(char(value >> 18)); out.append(char(value >> 12))
        } else if rest == 2 {
            let value = UInt32(bytes[index]) << 16 | UInt32(bytes[index + 1]) << 8
            out.append(char(value >> 18)); out.append(char(value >> 12)); out.append(char(value >> 6))
        }
        return out
    }

    // MARK: Override tags

    @Test func placesColoursAndSizes() throws {
        let line = try Self.line(#"{\pos(320,60)\c&H00FFFF&\fs30\bord3\shad0\an7}Peeps Pet Shop"#, at: 1)
        #expect(line.position?.x == 320 && line.position?.y == 60)
        #expect(line.alignment == 7)
        #expect(line.segments.count == 1)
        let style = try #require(line.segments.first?.style)
        #expect(style.primary == ASSScript.Color(red: 255, green: 255, blue: 0))
        #expect(style.fontSize == 30 && style.borderX == 3 && style.borderY == 3 && style.shadowX == 0)
        #expect(line.segments.first?.text == "Peeps Pet Shop")
    }

    @Test func theFirstPositionAndAlignmentCountTheLastClip() throws {
        let line = try Self.line(#"{\pos(1,2)\an8\clip(0,0,10,10)}a{\pos(3,4)\an1\clip(5,5,20,20)}b"#, at: 1)
        #expect(line.position?.x == 1 && line.position?.y == 2)
        #expect(line.alignment == 8)
        #expect(line.clip == .rect(x1: 5, y1: 5, x2: 20, y2: 20))
    }

    @Test func stretchesKeepTheirOwnStyle() throws {
        let line = try Self.line(#"I {\i1}really{\i0} {\b1\fnGeorgia}mean{\r} it"#, at: 1)
        #expect(line.segments.map(\.text) == ["I ", "really", " ", "mean", " it"])
        #expect(line.segments.map(\.style.italic) == [false, true, false, false, false])
        #expect(line.segments[3].style.weight == 700 && line.segments[3].style.fontName == "Georgia")
        #expect(line.segments[4].style.weight == 400 && line.segments[4].style.fontName == "Arial")
    }

    @Test func aTagWithNoValueGoesBackToTheStyle() throws {
        let line = try Self.line(#"{\bord5\c&H0000FF&\fs40}a{\bord\c\fs}b"#, at: 1)
        #expect(line.segments[0].style.borderX == 5 && line.segments[0].style.primary.red == 255)
        #expect(line.segments[1].style.borderX == 2 && line.segments[1].style.primary == .white && line.segments[1].style.fontSize == 20)
        // \r with a style's name starts over from that style
        let reset = try Self.line(#"{\rSign}x"#, at: 1)
        #expect(reset.segments[0].style.fontName == "Georgia" && reset.segments[0].style.italic)
    }

    @Test func animatesWithT() throws {
        // halfway through a second-long \t, the size is halfway there; eased (accel 2), a quarter
        let plain = try Self.line(#"{\t(0,1000,\fs40\frz90\c&H0000FF&)}Hi"#, at: 0.5)
        let style = try #require(plain.segments.first?.style)
        #expect(abs(style.fontSize - 30) < 0.001)
        #expect(abs(style.rotateZ - 45) < 0.001)
        #expect(style.primary.red == 255 && abs(Int(style.primary.green) - 128) <= 1)
        #expect(plain.isAnimated)
        let eased = try Self.line(#"{\t(0,1000,2,\fs40)}Hi"#, at: 0.5)
        #expect(abs((eased.segments.first?.style.fontSize ?? 0) - 25) < 0.001)
        // before it starts and after it ends
        #expect(try Self.line(#"{\t(500,1000,\fs40)}Hi"#, at: 0.2).segments.first?.style.fontSize == 20)
        #expect(try Self.line(#"{\t(500,1000,\fs40)}Hi"#, at: 1.5).segments.first?.style.fontSize == 40)
        // with no times, over the whole line
        #expect(abs((try Self.line(#"{\t(\fscx200)}Hi"#, at: 1).segments.first?.style.scaleX ?? 0) - 1.5) < 0.001)
        // a clip's box, eased from the one before
        let clip = try Self.line(#"{\clip(0,0,100,100)\t(0,1000,\clip(0,0,200,300))}Hi"#, at: 0.5)
        #expect(clip.clip == .rect(x1: 0, y1: 0, x2: 150, y2: 200))
    }

    @Test func fadesAndMoves() throws {
        // \fad(200,200) on a two-second line: half in at 0.1 s, all in at 1 s, half out at 1.9 s
        #expect(abs(try Self.line(#"{\fad(200,200)}Hi"#, at: 0.1).fade - 127.5) < 0.01)
        #expect(try Self.line(#"{\fad(200,200)}Hi"#, at: 1).fade == 0)
        #expect(abs(try Self.line(#"{\fad(200,200)}Hi"#, at: 1.9).fade - 127.5) < 0.01)
        #expect(try Self.line(#"{\fade(255,0,255,0,500,1500,2000)}Hi"#, at: 1).fade == 0)
        let moving = try Self.line(#"{\move(0,0,100,50)}Hi"#, at: 1)
        #expect(moving.position?.x == 50 && moving.position?.y == 25)
        let timed = try Self.line(#"{\move(0,0,100,0,500,1000)}Hi"#, at: 0.25)
        #expect(timed.position?.x == 0)
        #expect(ASSTags.faded(0, by: 127.5) == 128)
        #expect(ASSTags.faded(255, by: 50) == 255)
    }

    @Test func karaokeSyllablesTakeTheirTurns() throws {
        let line = try Self.line(#"{\k50}ka{\kf100}ra{\ko20}o{\i1}ke"#, at: 1)
        let karaoke = line.segments.compactMap(\.karaoke)
        #expect(line.segments.map(\.text) == ["ka", "ra", "o", "ke"])
        #expect(karaoke.map(\.kind) == [.instant, .sweep, .outline, .outline])
        #expect(karaoke.map(\.start) == [0, 0.5, 1.5, 1.5])
        #expect(karaoke.map(\.duration) == [0.5, 1, 0.2, 0.2])
        // the last two stretches are one syllable
        #expect(karaoke[2].syllable == karaoke[3].syllable)
    }

    @Test func breaksAsTheLineSays() throws {
        #expect(try Self.line(#"one\Ntwo"#, at: 1).segments.first?.text == "one\ntwo")
        #expect(try Self.line(#"one\ntwo"#, at: 1).segments.first?.text == "one two")
        #expect(try Self.line(#"{\q2}one\ntwo"#, at: 1).segments.first?.text == "one\ntwo")
        #expect(try Self.line(#"a\hb"#, at: 1).segments.first?.text == "a\u{00A0}b")
        // a comment in braces, and a brace never closed
        #expect(try Self.line(#"{a note}shown { not a tag"#, at: 1).segments.first?.text == "shown { not a tag")
    }

    @Test func legacyAlignmentAndDrawingMode() throws {
        #expect(try Self.line(#"{\a6}x"#, at: 1).alignment == 8)
        let drawing = try Self.line(#"{\p1}m 0 0 l 10 0 10 10{\p0}x"#, at: 1)
        #expect(drawing.segments.map(\.isDrawing) == [true, false])
        let clip = try Self.line(#"{\iclip(2,m 0 0 l 10 0 10 10)}x"#, at: 1)
        #expect(clip.clip == .drawing(scale: 2, commands: "m 0 0 l 10 0 10 10") && clip.inverseClip)
    }

    @Test func readsTagsAsVSFilterDoes() {
        #expect(ASSTags.number("30") == 30)
        #expect(ASSTags.number("-12.5px") == -12.5)
        #expect(ASSTags.number("+2") == 2)
        #expect(ASSTags.number("x") == nil)
        // \fscx before \fs, \fade before \fad, \iclip before \i, \kf before \k
        let tags = ASSTags.tags(#"\fscx120\fs20\fade(255,0,255,0,1,2,3)\fad(1,2)\kf10\k5\K3"#[...])
        #expect(tags.count == 7)
        if case .scaleX(let value) = tags[0] { #expect(value == 1.2) } else { Issue.record("not \\fscx") }
        if case .fontSize(let value) = tags[1] { #expect(value == 20) } else { Issue.record("not \\fs") }
        if case .fadeComplex = tags[2] {} else { Issue.record("not \\fade") }
        if case .fade = tags[3] {} else { Issue.record("not \\fad") }
        if case .karaoke(let kind, let value) = tags[4] { #expect(kind == .sweep && value == 10) } else { Issue.record("not \\kf") }
        if case .karaoke(let kind, _) = tags[6] { #expect(kind == .sweep) } else { Issue.record("not \\K") }
        // a font name with spaces runs to the next tag
        let font = ASSTags.tags(#"\fnArial Black\i1"#[...])
        if case .fontName(let name) = font.first { #expect(name == "Arial Black") } else { Issue.record("not \\fn") }
        #expect(font.count == 2)
        // \t holding tags with parentheses of their own
        let transform = ASSTags.tags(#"\t(0,500,\clip(0,0,10,10)\fs40)\bord2"#[...])
        #expect(transform.count == 2)
        if case .transform(let start, let end, _, let inner) = transform.first {
            #expect(start == 0 && end == 500 && inner.count == 2)
        } else { Issue.record("not \\t") }
    }

    // MARK: Wrapping

    @Test func wrapsAsTheScriptSays() {
        // words 20 wide with a 10-wide space after each, the last without
        func words(_ count: Int) -> [(width: Double, trailing: Double)] {
            (0..<count).map { $0 == count - 1 ? (20, 0) : (30, 10) }
        }
        // at the end of the line (1): as many as fit, then the rest
        #expect(ASSWrapping.rows(words(4), width: 100, style: 1) == [0..<3, 3..<4])
        // evened out (0): two and two; the top row wider when it can't be even
        #expect(ASSWrapping.rows(words(4), width: 100, style: 0) == [0..<2, 2..<4])
        #expect(ASSWrapping.rows(words(5), width: 100, style: 0) == [0..<3, 3..<5])
        // evened out, the bottom row wider (3)
        #expect(ASSWrapping.rows(words(5), width: 100, style: 3) == [0..<2, 2..<5])
        // no wrapping (2), and a line that fits
        #expect(ASSWrapping.rows(words(5), width: 100, style: 2) == [0..<5])
        #expect(ASSWrapping.rows(words(3), width: 100, style: 0) == [0..<3])
        // a word wider than the line gets a row of its own
        #expect(ASSWrapping.rows([(30, 10), (300, 10), (20, 0)], width: 100, style: 1) == [0..<1, 1..<2, 2..<3])
    }

    // MARK: The rest of the format

    @Test func readsLegacyEffects() {
        #expect(ASSScript.effect("Banner;10;1;20") == .banner(delay: 10, leftToRight: true, fade: 20))
        #expect(ASSScript.effect("Banner;0") == .banner(delay: 1, leftToRight: false, fade: 0))
        #expect(ASSScript.effect("Scroll up;100;300;5;10") == .scroll(up: true, top: 100, bottom: 300, delay: 5, fade: 10))
        #expect(ASSScript.effect("Scroll down;300;100;5") == .scroll(up: false, top: 100, bottom: 300, delay: 5, fade: 0))
        #expect(ASSScript.effect("Karaoke") == nil)
        #expect(ASSScript.effect("") == nil)
        #expect(ASSScript.effect("Scroll up;1") == nil)
    }

    @Test func aBannerRunsOnOneRowUnlessPlaced() throws {
        let script = try #require(ASSScript(Self.script))
        var event = Self.event("one\\ntwo three")
        event.effect = "Banner;10"
        let banner = ASSTags.line(event, in: script, at: 1)
        #expect(banner.effect == .banner(delay: 10, leftToRight: false, fade: 0) && banner.wrapStyle == 2)
        #expect(banner.isAnimated)
        event.text = #"{\pos(10,10)}placed"#
        #expect(ASSTags.line(event, in: script, at: 1).effect == nil)
    }

    @Test func readsTheScriptsOtherHeaders() throws {
        let text = """
        [Script Info]
        PlayResX: 640
        PlayResY: 360
        Kerning: yes
        YCbCr Matrix: TV.601
        Collisions: Reverse
        Timer: 200.0000

        [V4++ Styles]
        Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginT, MarginB, Encoding
        Style: Default,Arial,20,&H00FFFFFF,&H000000FF,&H00000000,&H00000000,0,0,0,0,100,100,0,0,1,2,1,2,10,10,15,40,1

        [Events]
        Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginT, MarginB, Effect, Text
        Dialogue: 0,0:00:02.00,0:00:04.00,Default,,0,0,0,0,,Hello
        Dialogue: 0,0:00:02.00,0:00:04.00,Default,,0,0,0,55,,Lifted
        """
        let script = try #require(ASSScript(text))
        #expect(script.kerning && script.reverseCollisions)
        #expect(script.colorMatrix == .bt601)
        // the timer at 200%: the script runs twice as fast
        #expect(script.events.first?.start == 1 && script.events.first?.end == 2)
        let plain = ASSTags.line(script.events[0], in: script, at: 1.5)
        #expect(plain.marginTop == 15 && plain.marginBottom == 40)
        #expect(ASSTags.line(script.events[1], in: script, at: 1.5).marginBottom == 55)
        #expect(ASSScript.matrix("None") == nil && ASSScript.matrix("PC.709") == .bt709)
    }

    @Test func correctsColoursChosenAgainstAnotherMatrix() {
        let gray = ASSScript.Color(red: 120, green: 120, blue: 120, alpha: 7)
        #expect(ASSScript.corrected(gray, from: .bt601, to: .bt709) == gray)
        #expect(ASSScript.corrected(.white, from: .bt601, to: .bt709) == .white)
        let red = ASSScript.corrected(ASSScript.Color(red: 255, green: 0, blue: 0), from: .bt601, to: .bt709)
        #expect(red.red == 255 && red.green > 15 && red.green < 40 && red.blue < 5)
        let teal = ASSScript.Color(red: 40, green: 160, blue: 150)
        #expect(ASSScript.corrected(ASSScript.corrected(teal, from: .bt601, to: .bt709), from: .bt709, to: .bt601).green >= 158)
    }

    @Test func picturesBlendInTheirOwnColours() throws {
        // a 2×2 opaque red picture, half see-through, its bottom-right pixel clipped away
        var layer = ASSMask.Layer(image: [UInt8](repeating: 0, count: 16).enumerated().map { $0.offset % 4 == 0 || $0.offset % 4 == 3 ? 255 : 0 },
                                  x: 0, y: 0, width: 2, height: 2, alpha: 128)
        layer.mask.pixels[3] = 0
        let image = try #require(ASSMask.compose([layer]))
        #expect(abs(Int(image.pixels[0]) - 127) <= 1 && image.pixels[1] == 0 && abs(Int(image.pixels[3]) - 127) <= 1)
        #expect(image.pixels[12 + 3] == 0)
    }

    @Test func fadesTowardsABandsEdges() {
        var mask = Self.square(size: 20)
        mask.fade(across: true, from: 0, to: 20, ramp: 5)
        #expect(mask[0, 0] < 40 && mask[10, 0] == 255 && mask[19, 0] < 40)
        var cut = Self.square(size: 20)
        cut.fade(across: false, from: 5, to: 15, ramp: 0)
        #expect(cut[0, 2] == 0 && cut[0, 10] == 255 && cut[0, 17] == 0)
    }

    @Test func breaksCJKAsKinsokuAllows() {
        func breaks(_ text: String) -> [Int] {
            let units = Array(text.utf16)
            return units.indices.filter { ASSWrapping.breaks(after: $0, in: units) }
        }
        // between ideographs, not before 。 or after 「
        #expect(breaks("日本語") == [0, 1])
        #expect(breaks("日本。") == [0])
        #expect(breaks("「日本」") == [1])
        // Latin breaks only after spaces; a zero-width space is a break too
        #expect(breaks("one two") == [3])
        #expect(breaks("one\u{200B}two") == [3])
        // never inside a surrogate pair
        #expect(breaks("𠀋𠀋").allSatisfy { $0 % 2 == 1 })
    }

    // MARK: Drawings

    @Test func drawsShapes() throws {
        let square = ASSDrawing.elements("m 0 0 l 100 0 100 100 0 100")
        #expect(square == [.move(.init(x: 0, y: 0)), .line(.init(x: 100, y: 0)), .line(.init(x: 100, y: 100)),
                           .line(.init(x: 0, y: 100)), .close])
        let bounds = try #require(ASSDrawing.bounds(square))
        #expect(bounds.minX == 0 && bounds.maxX == 100 && bounds.maxY == 100)
        // \p2 halves them
        #expect(ASSDrawing.bounds(ASSDrawing.elements("m 0 0 l 100 0 100 100", scale: 2))?.maxX == 50)
        // curves, two shapes, numbers stuck to commands
        let curve = ASSDrawing.elements("m0 0b10 0 20 10 20 20m 50 50 l 60 60")
        #expect(curve.contains(.cubic(.init(x: 10, y: 0), .init(x: 20, y: 10), .init(x: 20, y: 20))))
        #expect(curve.filter { if case .move = $0 { true } else { false } }.count == 2)
        // a B-spline becomes curves
        let spline = ASSDrawing.elements("m 0 0 s 100 0 100 100 0 100 c")
        #expect(spline.contains { if case .cubic = $0 { true } else { false } })
    }

    // MARK: Masks

    static func square(size: Int, at x: Int = 0, _ y: Int = 0) -> ASSMask {
        ASSMask(x: x, y: y, width: size, height: size, pixels: [UInt8](repeating: 255, count: size * size))
    }

    @Test func softensEdges() {
        let mask = Self.square(size: 10)
        let be = mask.edgeBlurred(times: 2)
        #expect(be.width == 14 && be.x == -2)
        #expect(be[7, 7] == 255) // the middle stays solid
        #expect(be[0, 7] > 0 && be[0, 7] < 64) // the edge spreads out
        let blurred = mask.gaussianBlurred(sigma: 2)
        #expect(blurred.width > 10)
        let total = blurred.pixels.reduce(0) { $0 + Int($1) }
        #expect(abs(total - 100 * 255) < 100 * 255 / 20) // as much ink, spread out
        #expect(ASSMask.boxRadii(sigma: 2).allSatisfy { $0 >= 1 })
        // wider across than down
        let wide = mask.gaussianBlurred(sigmaX: 4, sigmaY: 0)
        #expect(wide.height == 10 && wide.width > 20 && wide[wide.width / 2, 0] > 200)
    }

    @Test func subtractsClipsAndTrims() throws {
        var outline = Self.square(size: 10)
        outline.hollow(by: Self.square(size: 6, at: 2, 2))
        #expect(outline[5, 5] == 0 && outline[0, 0] == 255)
        // an anti-aliased edge keeps what's over half the fill (no seam), as VSFilter's does
        var edge = ASSMask(x: 0, y: 0, width: 2, height: 1, pixels: [255, 100])
        edge.hollow(by: ASSMask(x: 0, y: 0, width: 2, height: 1, pixels: [128, 200]))
        #expect(edge[0, 0] == 191 && edge[1, 0] == 0)
        var clipped = Self.square(size: 10)
        clipped.clip(x0: 0, y0: 0, x1: 4.5, y1: 10, inverse: false)
        #expect(clipped[2, 2] == 255 && clipped[4, 2] == 128 && clipped[6, 2] == 0)
        var outside = Self.square(size: 10)
        outside.clip(x0: 0, y0: 0, x1: 5, y1: 10, inverse: true)
        #expect(outside[2, 2] == 0 && outside[7, 2] == 255)
        var shaped = Self.square(size: 10)
        shaped.clip(by: Self.square(size: 4, at: 3, 3), inverse: false)
        #expect(shaped[4, 4] == 255 && shaped[1, 1] == 0)
        let trimmed = try #require(shaped.trimmed())
        #expect(trimmed.x == 3 && trimmed.width == 4)
        #expect(ASSMask(x: 0, y: 0, width: 3, height: 3).trimmed() == nil)
    }

    @Test func blendsLayersInTheirColours() throws {
        let red = ASSMask.Layer(mask: Self.square(size: 4), color: ASSScript.Color(red: 255, green: 0, blue: 0))
        let halfBlue = ASSMask.Layer(mask: Self.square(size: 2, at: 1, 1), color: ASSScript.Color(red: 0, green: 0, blue: 255, alpha: 128))
        let image = try #require(ASSMask.compose([red, halfBlue]))
        #expect(image.width == 4 && image.height == 4)
        #expect(Array(image.pixels[0..<4]) == [255, 0, 0, 255])
        let middle = (1 * 4 + 1) * 4
        #expect(image.pixels[middle + 3] == 255)
        #expect(abs(Int(image.pixels[middle + 2]) - 127) <= 1 && abs(Int(image.pixels[middle]) - 128) <= 1)
        // nothing visible: nothing
        #expect(ASSMask.compose([ASSMask.Layer(mask: Self.square(size: 2), color: ASSScript.Color(red: 0, green: 0, blue: 0, alpha: 255))]) == nil)
    }

    // MARK: Collisions

    @Test func linesMakeRoomAndKeepTheirSpots() {
        var collisions = ASSCollisions()
        let first = ASSCollisions.Request(event: 1, layer: 0, rect: .init(x0: 100, y0: 300, x1: 500, y1: 330), direction: -1)
        let second = ASSCollisions.Request(event: 2, layer: 0, rect: .init(x0: 150, y0: 300, x1: 450, y1: 330), direction: -1)
        let otherLayer = ASSCollisions.Request(event: 3, layer: 1, rect: .init(x0: 150, y0: 300, x1: 450, y1: 330), direction: -1)
        var shifts = collisions.place([first])
        #expect(shifts[1] == 0)
        shifts = collisions.place([first, second, otherLayer])
        #expect(shifts[1] == 0 && shifts[2] == -30 && shifts[3] == 0)
        // the first goes; the second stays where it was
        shifts = collisions.place([second])
        #expect(shifts[2] == -30)
        // along the top, lines move down
        var top = ASSCollisions()
        _ = top.place([.init(event: 1, layer: 0, rect: .init(x0: 0, y0: 10, x1: 100, y1: 40), direction: 1)])
        let below = top.place([.init(event: 1, layer: 0, rect: .init(x0: 0, y0: 10, x1: 100, y1: 40), direction: 1),
                               .init(event: 2, layer: 0, rect: .init(x0: 0, y0: 10, x1: 100, y1: 40), direction: 1)])
        #expect(below[2] == 30)
    }
}
