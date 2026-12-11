import Foundation

/// An ASS (Advanced SubStation Alpha) script, as SciRoo's own renderer reads it: its canvas
/// (`PlayResX`×`PlayResY`, what every size and spot is given against), how lines wrap, whether
/// outlines and shadows scale with the canvas, its styles, its events (the lines, each with its
/// text and override tags as written; `ASSTags` reads those) and the fonts it carries.
///
/// Sections and fields are read as the file's own `Format:` lines name them, so SSA (v4)
/// scripts and ones with fields in another order read the same.
nonisolated struct ASSScript: Sendable {
    /// A colour as ASS writes it (`&HAABBGGRR`): red, green, blue, and how see-through it is
    /// (`alpha`: 0 opaque, 255 invisible).
    nonisolated struct Color: Hashable, Sendable {
        var red: UInt8, green: UInt8, blue: UInt8
        var alpha: UInt8 = 0

        static let white = Color(red: 255, green: 255, blue: 255)
        static let black = Color(red: 0, green: 0, blue: 0)

        init(red: UInt8, green: UInt8, blue: UInt8, alpha: UInt8 = 0) {
            self.red = red
            self.green = green
            self.blue = blue
            self.alpha = alpha
        }

        /// From ASS's packed form: 0xAABBGGRR.
        init(packed value: UInt32) {
            red = UInt8(value & 0xFF)
            green = UInt8((value >> 8) & 0xFF)
            blue = UInt8((value >> 16) & 0xFF)
            alpha = UInt8((value >> 24) & 0xFF)
        }

        /// A style's colour: `&HAABBGGRR`, `&HBBGGRR&`, or a decimal number (as SSA writes them).
        static func parse(_ raw: some StringProtocol) -> Color? {
            let text = raw.trimmingCharacters(in: .whitespaces)
            guard !text.isEmpty else { return nil }
            if text.first == "&" || text.first == "H" || text.first == "h" {
                return ASSScript.hexNumber(text).map { Color(packed: $0) }
            }
            if let value = Int64(text) { return Color(packed: UInt32(truncatingIfNeeded: value)) }
            return ASSScript.hexNumber(text).map { Color(packed: $0) }
        }
    }

    nonisolated struct Style: Sendable {
        var name = "Default"
        var fontName = "Arial"
        var fontSize = 18.0
        var primary = Color.white
        /// Karaoke's colour before a syllable is sung.
        var secondary = Color(red: 255, green: 0, blue: 0)
        var outline = Color.black
        /// The shadow's colour (and an opaque box's shadow).
        var back = Color.black
        /// A font weight: 400 regular, 700 bold (ASS's -1/1 for bold, or a weight).
        var weight = 400
        var italic = false
        var underline = false
        var strikeOut = false
        /// Stretch across and up, 1 being as drawn.
        var scaleX = 1.0, scaleY = 1.0
        /// Extra space after each letter, on the canvas.
        var spacing = 0.0
        /// Turned anticlockwise, in degrees.
        var angle = 0.0
        /// 1: an outline and shadow; 3 (and 4): an opaque box behind the line, in the outline
        /// colour.
        var borderStyle = 1
        var outlineWidth = 2.0
        var shadowDepth = 2.0
        /// The numpad: 1–3 along the bottom, 4–6 the middle, 7–9 the top.
        var alignment = 2
        var marginL = 20.0, marginR = 20.0, marginV = 20.0
        /// SSA v4++'s separate top and bottom margins, where the style gives them.
        var marginT: Double? = nil, marginB: Double? = nil
    }

    /// A line's legacy effect (the event's Effect field): a banner scrolling across, or text
    /// scrolling up or down within a band.
    nonisolated enum Effect: Hashable, Sendable {
        /// Across the screen, `delay` milliseconds a canvas pixel (right to left, or left to
        /// right), fading out over `fade` canvas pixels at the edges.
        case banner(delay: Double, leftToRight: Bool, fade: Double)
        /// Up (or down) through the band from `top` to `bottom`, `delay` milliseconds a canvas
        /// pixel, fading out over `fade` canvas pixels at its edges.
        case scroll(up: Bool, top: Double, bottom: Double, delay: Double, fade: Double)
    }

    /// The YUV matrix a script's colours were chosen against (`YCbCr Matrix`).
    nonisolated enum Matrix: Hashable, Sendable {
        case bt601, bt709, fcc, smpte240m

        /// The luma weights for red and blue.
        var weights: (red: Double, blue: Double) {
            switch self {
            case .bt601: (0.299, 0.114)
            case .bt709: (0.2126, 0.0722)
            case .fcc: (0.30, 0.11)
            case .smpte240m: (0.212, 0.087)
            }
        }
    }

    nonisolated struct Event: Sendable {
        /// Its place in the file: lines on the same layer are drawn in this order.
        var index: Int
        var layer = 0
        /// When it's up, in seconds.
        var start: Double, end: Double
        var style: String
        var name = ""
        /// Its own margins, where it sets them (nil: its style's).
        var marginL: Double? = nil, marginR: Double? = nil, marginV: Double? = nil
        /// SSA v4++'s separate top and bottom margins, where the line gives them.
        var marginT: Double? = nil, marginB: Double? = nil
        var effect = ""
        /// Its text, override tags (`{\pos(320,40)}`) and all.
        var text: String
    }

    var playResX = 384.0, playResY = 288.0
    /// The size VSFilter would have drawn at, when the script says (it sets the pixel aspect).
    var layoutResX: Double? = nil, layoutResY: Double? = nil
    /// 0: wrap evenly, the top line wider; 1: wrap at the end of the line; 2: no wrapping (only
    /// `\N` and `\n` break); 3: like 0, the bottom line wider.
    var wrapStyle = 0
    /// Outlines and shadows scale with the canvas (yes), or are in the video's own pixels (no).
    var scaledBorderAndShadow = false
    /// Colliding lines stack downwards rather than up.
    var reverseCollisions = false
    /// Kerning between letters (VSFilter doesn't kern, so it's off unless the script asks).
    var kerning = false
    /// The matrix the script's colours were chosen against: on video of another, they're
    /// corrected to look as the typesetter saw them (nil: as written).
    var colorMatrix: Matrix? = nil
    /// SSA's timer speed, a percentage: the script's times run at this speed.
    var timer = 100.0
    var styles: [Style] = []
    var events: [Event] = []
    /// Font files the script carries (`[Fonts]`).
    var fonts: [Data] = []

    /// The style a line names: its exact name, a leading `*` aside (the last of that name, as
    /// VSFilter picks), else one of any case, else `Default`, else the first.
    func style(named raw: String) -> Style {
        var name = raw.trimmingCharacters(in: .whitespaces)
        while name.hasPrefix("*") { name.removeFirst() }
        if let exact = styles.last(where: { $0.name == name }) { return exact }
        let lowered = name.lowercased()
        if let loose = styles.last(where: { $0.name.lowercased() == lowered }) { return loose }
        return styles.first(where: { $0.name.lowercased() == "default" }) ?? styles.first ?? Style()
    }

    /// The style `\r` names, if the script has it.
    func styleIfAny(named raw: String) -> Style? {
        var name = raw.trimmingCharacters(in: .whitespaces)
        while name.hasPrefix("*") { name.removeFirst() }
        let lowered = name.lowercased()
        return styles.last(where: { $0.name == name }) ?? styles.last(where: { $0.name.lowercased() == lowered })
    }

    /// Reads a script: nil if it isn't one (no `[Events]` or `[Script Info]` section).
    init?(_ text: String) {
        var section = ""
        var styleFormat: [String] = []
        var eventFormat = ["layer", "start", "end", "style", "name", "marginl", "marginr", "marginv", "effect", "text"]
        var legacyStyles = false
        var sawSection = false
        var playX: Double?, playY: Double?
        var fontLines: [Substring] = []
        var fontFiles: [[Substring]] = []

        for raw in text.split(omittingEmptySubsequences: true, whereSeparator: \.isNewline) {
            var line = raw.drop(while: { $0 == "\u{FEFF}" || $0 == " " || $0 == "\t" })
            while let last = line.last, last == " " || last == "\t" { line = line.dropLast() }
            guard !line.isEmpty else { continue }
            if line.first == "[" {
                if section == "[fonts]", !fontLines.isEmpty { fontFiles.append(fontLines); fontLines = [] }
                section = line.lowercased()
                sawSection = sawSection || section == "[events]" || section == "[script info]"
                legacyStyles = section == "[v4 styles]"
                continue
            }
            if section == "[fonts]" {
                if line.lowercased().hasPrefix("fontname:") {
                    if !fontLines.isEmpty { fontFiles.append(fontLines) }
                    fontLines = []
                } else {
                    fontLines.append(line)
                }
                continue
            }
            if line.first == ";" { continue }
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            switch section {
            case "[script info]":
                switch key {
                case "playresx": playX = Self.size(value)
                case "playresy": playY = Self.size(value)
                case "layoutresx": layoutResX = Self.size(value)
                case "layoutresy": layoutResY = Self.size(value)
                case "wrapstyle": wrapStyle = min(max(Int(value) ?? 0, 0), 3)
                case "scaledborderandshadow": scaledBorderAndShadow = value.lowercased().hasPrefix("yes") || value == "1"
                case "collisions": reverseCollisions = value.lowercased().hasPrefix("reverse")
                case "kerning": kerning = value.lowercased().hasPrefix("yes") || value == "1"
                case "ycbcr matrix": colorMatrix = Self.matrix(value)
                case "timer": if let speed = Double(value), speed.isFinite, speed > 0 { timer = speed }
                default: break
                }
            case "[v4+ styles]", "[v4 styles]", "[v4++ styles]":
                if key == "format" {
                    styleFormat = Self.fields(value)
                } else if key == "style" {
                    let format = styleFormat.isEmpty ? Self.defaultStyleFormat : styleFormat
                    let values = value.split(separator: ",", omittingEmptySubsequences: false)
                    if let style = Self.style(Dictionary(zip(format, values.map { $0.trimmingCharacters(in: .whitespaces) }),
                                                         uniquingKeysWith: { first, _ in first }),
                                              legacy: legacyStyles) {
                        styles.append(style)
                    }
                }
            case "[events]":
                if key == "format" {
                    let named = Self.fields(value)
                    if named.last == "text" { eventFormat = named }
                } else if key == "dialogue" {
                    let values = value.split(separator: ",", maxSplits: eventFormat.count - 1, omittingEmptySubsequences: false)
                    guard values.count == eventFormat.count else { continue }
                    let fields = Dictionary(zip(eventFormat, values), uniquingKeysWith: { first, _ in first })
                    if let event = Self.event(fields, index: events.count) { events.append(event) }
                }
            default: break
            }
        }
        if section == "[fonts]", !fontLines.isEmpty { fontFiles.append(fontLines) }
        guard sawSection else { return nil }

        // the canvas: ASS's defaults when unsaid (as VSFilter fills them in)
        switch (playX, playY) {
        case let (x?, y?): (playResX, playResY) = (x, y)
        case let (x?, nil): (playResX, playResY) = (x, x == 1280 ? 1024 : x * 3 / 4)
        case let (nil, y?): (playResX, playResY) = (y == 1024 ? 1280 : y * 4 / 3, y)
        case (nil, nil): (playResX, playResY) = (384, 288)
        }
        fonts = fontFiles.compactMap { Self.uudecode($0) }
        // SSA's timer: a script written to run at another speed
        if timer != 100 {
            for index in events.indices {
                events[index].start *= 100 / timer
                events[index].end *= 100 / timer
            }
        }
    }

    static let defaultStyleFormat = ["name", "fontname", "fontsize", "primarycolour", "secondarycolour", "outlinecolour",
                                     "backcolour", "bold", "italic", "underline", "strikeout", "scalex", "scaley", "spacing",
                                     "angle", "borderstyle", "outline", "shadow", "alignment", "marginl", "marginr", "marginv",
                                     "encoding"]

    /// A canvas size: positive and sane, else nil.
    private static func size(_ value: String) -> Double? {
        guard let number = Double(value), number.isFinite, number > 0, number < 100_000 else { return nil }
        return number
    }

    /// A style's number: finite and within reason, else nil.
    private static func number(_ value: String?) -> Double? {
        guard let value, let number = Double(value), number.isFinite else { return nil }
        return min(max(number, -1e6), 1e6)
    }

    private static func fields(_ value: String) -> [String] {
        value.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
    }

    private static func style(_ fields: [String: String], legacy: Bool) -> Style? {
        guard let name = fields["name"] else { return nil }
        var style = Style()
        style.name = name
        if let font = fields["fontname"], !font.isEmpty { style.fontName = font }
        if let size = number(fields["fontsize"]), size > 0 { style.fontSize = size }
        if let color = fields["primarycolour"].flatMap(Color.parse) { style.primary = color }
        if let color = fields["secondarycolour"].flatMap(Color.parse) { style.secondary = color }
        if let color = (fields["outlinecolour"] ?? fields["tertiarycolour"]).flatMap(Color.parse) { style.outline = color }
        if let color = fields["backcolour"].flatMap(Color.parse) { style.back = color }
        if legacy, let alpha = Int(fields["alphalevel"] ?? ""), alpha > 0 {
            // SSA's one see-through level, for the secondary, outline and back colours
            let level = UInt8(clamping: alpha)
            style.secondary.alpha = level
            style.outline.alpha = level
            style.back.alpha = level
        }
        if let bold = Int(fields["bold"] ?? "") { style.weight = weight(bold) }
        style.italic = flag(fields["italic"])
        style.underline = flag(fields["underline"])
        style.strikeOut = flag(fields["strikeout"])
        if let scale = number(fields["scalex"]), scale >= 0 { style.scaleX = scale / 100 }
        if let scale = number(fields["scaley"]), scale >= 0 { style.scaleY = scale / 100 }
        if let spacing = number(fields["spacing"]) { style.spacing = spacing }
        if let angle = number(fields["angle"]) { style.angle = angle }
        if let border = Int(fields["borderstyle"] ?? "") { style.borderStyle = border }
        if let outline = number(fields["outline"]) { style.outlineWidth = max(outline, 0) }
        if let shadow = number(fields["shadow"]) { style.shadowDepth = max(shadow, 0) }
        if let alignment = Int(fields["alignment"] ?? "") {
            style.alignment = legacy ? numpad(fromLegacy: alignment) : (1...9).contains(alignment) ? alignment : 2
        }
        if let margin = number(fields["marginl"]) { style.marginL = margin }
        if let margin = number(fields["marginr"]) { style.marginR = margin }
        if let margin = number(fields["marginv"]) { style.marginV = margin }
        style.marginT = number(fields["margint"])
        style.marginB = number(fields["marginb"])
        return style
    }

    private static func event(_ fields: [String: Substring], index: Int) -> Event? {
        guard let start = time(fields["start"]), let end = time(fields["end"]), end > start, let text = fields["text"] else { return nil }
        func margin(_ key: String) -> Double? {
            guard let value = Double(fields[key]?.trimmingCharacters(in: .whitespaces) ?? ""), value.isFinite, value > 0 else { return nil }
            return min(value, 1e6)
        }
        // SSA's "Marked=N" in place of a layer
        let rawLayer = fields["layer"] ?? fields["marked"] ?? "0"
        let layer = Int(rawLayer.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "Marked=", with: "")) ?? 0
        return Event(index: index, layer: layer, start: start, end: end,
                     style: fields["style"].map { $0.trimmingCharacters(in: .whitespaces) } ?? "Default",
                     name: fields["name"].map(String.init) ?? "",
                     marginL: margin("marginl"), marginR: margin("marginr"), marginV: margin("marginv"),
                     marginT: margin("margint"), marginB: margin("marginb"),
                     effect: fields["effect"].map(String.init) ?? "", text: String(text))
    }

    /// `TV.601`, `PC.709` and the like (nil: `None`, or one it doesn't know).
    static func matrix(_ raw: String) -> Matrix? {
        let value = raw.uppercased()
        if value.contains("601") { return .bt601 }
        if value.contains("709") { return .bt709 }
        if value.contains("FCC") { return .fcc }
        if value.contains("240M") { return .smpte240m }
        return nil
    }

    /// A colour chosen against one matrix, as it shows on video decoded with another: to YUV
    /// with the first, back with the second (as VSFilter showed it, and as players correct for).
    static func corrected(_ color: Color, from: Matrix, to: Matrix) -> Color {
        guard from != to else { return color }
        let (kr, kb) = from.weights, (kr2, kb2) = to.weights
        let r = Double(color.red), g = Double(color.green), b = Double(color.blue)
        let y = kr * r + (1 - kr - kb) * g + kb * b
        let cb = (b - y) / (2 * (1 - kb)), cr = (r - y) / (2 * (1 - kr))
        let r2 = y + 2 * (1 - kr2) * cr
        let b2 = y + 2 * (1 - kb2) * cb
        let g2 = (y - kr2 * r2 - kb2 * b2) / (1 - kr2 - kb2)
        func byte(_ value: Double) -> UInt8 { UInt8(clamping: Int(value.rounded())) }
        return Color(red: byte(r2), green: byte(g2), blue: byte(b2), alpha: color.alpha)
    }

    /// An event's Effect field: `Banner;delay[;lefttoright[;fadeawaywidth]]` or
    /// `Scroll up;y1;y2;delay[;fadeawayheight]` (and `Scroll down`); nil for anything else.
    static func effect(_ raw: String) -> Effect? {
        let parts = raw.split(separator: ";", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        guard let name = parts.first?.lowercased() else { return nil }
        let numbers = parts.dropFirst().map { Double($0).flatMap { $0.isFinite ? $0 : nil } ?? 0 }
        func at(_ index: Int) -> Double { index < numbers.count ? numbers[index] : 0 }
        switch name {
        case "banner":
            guard !numbers.isEmpty else { return nil }
            return .banner(delay: max(at(0), 1), leftToRight: at(1) != 0, fade: max(at(2), 0))
        case "scroll up", "scroll down":
            guard numbers.count >= 3 else { return nil }
            let low = min(at(0), at(1)), high = max(at(0), at(1))
            return .scroll(up: name == "scroll up", top: low, bottom: high, delay: max(at(2), 1), fade: max(at(3), 0))
        default:
            return nil
        }
    }

    /// ASS's bold field: -1 or 1 bold, 0 regular, anything else a weight.
    static func weight(_ value: Int) -> Int {
        switch value {
        case -1, 1: 700
        case 0: 400
        default: min(max(value, 100), 1000)
        }
    }

    private static func flag(_ value: String?) -> Bool { (Int(value ?? "") ?? 0) != 0 }

    /// SSA's alignment (1–3 bottom, 5–7 top, 9–11 middle) on the numpad.
    static func numpad(fromLegacy value: Int) -> Int {
        switch value {
        case 5...7: value + 2
        case 9...11: value - 5
        case 1...3: value
        default: 2
        }
    }

    /// `0:01:02.34`: hours, minutes, seconds (and hundredths), in seconds.
    static func time(_ raw: Substring?) -> Double? {
        guard let raw else { return nil }
        let parts = raw.trimmingCharacters(in: .whitespaces).split(separator: ":")
        guard parts.count == 3, let hours = Double(parts[0]), let minutes = Double(parts[1]), let seconds = Double(parts[2]) else { return nil }
        let time = hours * 3600 + minutes * 60 + seconds
        return time.isFinite ? time : nil
    }

    /// A hexadecimal number as ASS writes one (`&H00FFFF&`, `H80`, `&HFF`): its leading `&`
    /// and `H` aside, the hex digits up to the first that isn't one (VSFilter reads them so).
    static func hexNumber(_ raw: some StringProtocol) -> UInt32? {
        var digits = Substring(raw).drop(while: { $0 == "&" || $0 == "H" || $0 == "h" || $0 == " " })
        if let end = digits.firstIndex(where: { !$0.isHexDigit }) { digits = digits[..<end] }
        guard !digits.isEmpty else { return nil }
        // the last eight digits (a longer run overflows in VSFilter the same way)
        return UInt32(digits.suffix(8), radix: 16)
    }

    /// A font file from `[Fonts]`: ASS's uuencoding (each character six bits, offset by 33;
    /// four to three bytes, a last group of two or three characters one or two bytes).
    static func uudecode(_ lines: [Substring]) -> Data? {
        var values: [UInt8] = []
        for line in lines {
            for scalar in line.unicodeScalars where scalar.value >= 33 && scalar.value < 33 + 64 {
                values.append(UInt8(scalar.value - 33))
            }
        }
        guard values.count >= 2 else { return nil }
        var bytes: [UInt8] = []
        bytes.reserveCapacity(values.count * 3 / 4)
        var index = 0
        while index + 4 <= values.count {
            let value = UInt32(values[index]) << 18 | UInt32(values[index + 1]) << 12 | UInt32(values[index + 2]) << 6 | UInt32(values[index + 3])
            bytes.append(UInt8((value >> 16) & 0xFF))
            bytes.append(UInt8((value >> 8) & 0xFF))
            bytes.append(UInt8(value & 0xFF))
            index += 4
        }
        let rest = values.count - index
        if rest == 2 {
            let value = UInt32(values[index]) << 18 | UInt32(values[index + 1]) << 12
            bytes.append(UInt8((value >> 16) & 0xFF))
        } else if rest == 3 {
            let value = UInt32(values[index]) << 18 | UInt32(values[index + 1]) << 12 | UInt32(values[index + 2]) << 6
            bytes.append(UInt8((value >> 16) & 0xFF))
            bytes.append(UInt8((value >> 8) & 0xFF))
        }
        return Data(bytes)
    }
}
