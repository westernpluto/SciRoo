import Foundation

/// How a subtitle line is placed and drawn, as ASS describes it: where on the picture (an edge
/// or corner, or an exact spot for a sign), its font, size, colours, outline and shadow, and
/// the parts in italics or another colour. Sizes are fractions of the picture's height (ASS
/// gives them against its own canvas, `PlayResY`), so a line is the same size on any screen.
/// WebVTT and SRT lines take the standard look: white, outlined in black, along the bottom.
nonisolated struct SubtitleLook: Hashable, Sendable {
    nonisolated struct Color: Hashable, Sendable {
        var red: Double, green: Double, blue: Double, alpha: Double = 1
        static let white = Color(red: 1, green: 1, blue: 1)
        static let black = Color(red: 0, green: 0, blue: 0)
    }

    nonisolated struct Point: Hashable, Sendable {
        var x: Double, y: Double
    }

    /// A stretch of the line in its own style (`{\i1}…{\i0}`).
    nonisolated struct Span: Hashable, Sendable {
        var text: String
        var italic = false
        var bold = false
        var color: Color? = nil
    }

    /// The numpad: 1–3 along the bottom, 4–6 across the middle, 7–9 along the top (left, centre,
    /// right); 2 is bottom centre.
    var alignment = 2
    /// An exact spot (0–1 of the picture's width and height) the line's anchor sits on (ASS's
    /// `\pos`): signs over the thing they translate.
    var position: Point? = nil
    /// The font's size, a fraction of the picture's height; nil for the standard size.
    var size: Double? = nil
    var font: String? = nil
    var color: Color = .white
    var outlineColor: Color = .black
    /// Outline and shadow thickness, fractions of the picture's height; nil for the standard.
    var outline: Double? = nil
    var shadow: Double? = nil
    var shadowColor: Color = Color(red: 0, green: 0, blue: 0, alpha: 0.6)
    var bold = false
    var italic = false
    /// Distance from the top or bottom edge, a fraction of the picture's height.
    var margin: Double? = nil
    /// Higher layers are drawn over lower ones.
    var layer = 0
    /// The line's parts when they differ in style; nil when it's all one.
    var spans: [Span]? = nil

    static let standard = SubtitleLook()

    /// 0, 0.5 or 1 across: where the line's anchor is along its width.
    var horizontalAnchor: Double { [0, 0.5, 1][(alignment - 1) % 3] }
    /// 0 (top), 0.5 or 1 (bottom): where the line's anchor is along its height.
    var verticalAnchor: Double { alignment >= 7 ? 0 : alignment >= 4 ? 0.5 : 1 }
}

/// ASS/SSA: the canvas, the styles, and each `Dialogue:` line with its override tags.
nonisolated enum ASS {
    static func parse(_ body: String) -> [WebVTT.Cue] {
        var section = ""
        var playX = 0.0, playY = 0.0
        var styleFields: [String] = []
        var eventFields = ["layer", "start", "end", "style", "name", "marginl", "marginr", "marginv", "effect", "text"]
        var rawStyles: [String: [String: String]] = [:]
        var dialogues: [[String: String]] = []

        for raw in body.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\u{FEFF}"))
            if line.hasPrefix("[") {
                section = line.lowercased()
                continue
            }
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            switch (section, key) {
            case ("[script info]", "playresx"): playX = Double(value) ?? 0
            case ("[script info]", "playresy"): playY = Double(value) ?? 0
            case (_, "format") where section.contains("styles"):
                styleFields = value.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
            case (_, "style") where section.contains("styles"):
                let values = value.split(separator: ",", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
                guard !styleFields.isEmpty, values.count >= styleFields.count else { continue }
                let fields = Dictionary(zip(styleFields, values), uniquingKeysWith: { first, _ in first })
                if let name = fields["name"] { rawStyles[name.lowercased()] = fields }
            case (_, "format") where section == "[events]":
                let named = value.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
                if named.last == "text" { eventFields = named }
            case (_, "dialogue"):
                let values = value.split(separator: ",", maxSplits: eventFields.count - 1, omittingEmptySubsequences: false)
                guard values.count == eventFields.count else { continue }
                dialogues.append(Dictionary(zip(eventFields, values.map(String.init)), uniquingKeysWith: { first, _ in first }))
            default: break
            }
        }

        // the canvas: what sizes and spots are given against (ASS's defaults when unsaid)
        if playX == 0 && playY == 0 { (playX, playY) = (384, 288) }
        if playY == 0 { playY = playX * 3 / 4 }
        if playX == 0 { playX = playY * 4 / 3 }
        let legacy = !rawStyles.isEmpty && !styleFieldsHaveV4Plus(styleFields)
        let styles = rawStyles.mapValues { look(from: $0, height: playY, legacyAlignment: legacy) }

        var cues: [WebVTT.Cue] = []
        for dialogue in dialogues {
            guard let start = time(dialogue["start"]), let end = time(dialogue["end"]), end > start,
                  let text = dialogue["text"]
            else { continue }
            var base = styles[(dialogue["style"] ?? "").lowercased().replacingOccurrences(of: "*", with: "")]
                ?? styles["default"] ?? .standard
            base.layer = Int(dialogue["layer"]?.trimmingCharacters(in: .whitespaces) ?? "") ?? 0
            if let margin = Double(dialogue["marginv"]?.trimmingCharacters(in: .whitespaces) ?? ""), margin > 0 {
                base.margin = margin / playY
            }
            guard let cue = cue(text, start: start, end: end, base: base, canvas: (playX, playY)) else { continue }
            cues.append(cue)
        }
        return cues.sorted { $0.start < $1.start }
    }

    /// One line's text, its override tags (`{\an8}`, `{\pos(320,40)}`, `{\i1}`, `{\c&H00FFFF&}`…)
    /// applied: nil for a vector drawing (`\p1`), or nothing left to show.
    static func cue(_ raw: String, start: Double, end: Double, base: SubtitleLook,
                    canvas: (width: Double, height: Double)) -> WebVTT.Cue? {
        var look = base
        var spans: [SubtitleLook.Span] = []
        var current = SubtitleLook.Span(text: "", italic: base.italic, bold: base.bold, color: nil)
        var drawing = false
        var rest = Substring(raw)

        func flush() {
            guard !current.text.isEmpty else { return }
            if !drawing { spans.append(current) }
            current.text = ""
        }

        while !rest.isEmpty {
            if rest.first == "{", let close = rest.firstIndex(of: "}") {
                flush()
                let block = rest[rest.index(after: rest.startIndex)..<close]
                for tag in block.split(separator: "\\").map({ $0.trimmingCharacters(in: .whitespaces) }) where !tag.isEmpty {
                    apply(tag, to: &look, span: &current, drawing: &drawing, base: base, canvas: canvas)
                }
                rest = rest[rest.index(after: close)...]
            } else {
                let next = rest.firstIndex(of: "{") ?? rest.endIndex
                current.text += String(rest[..<next])
                    .replacingOccurrences(of: "\\N", with: "\n").replacingOccurrences(of: "\\n", with: "\n")
                    .replacingOccurrences(of: "\\h", with: "\u{00A0}")
                rest = rest[next...]
            }
        }
        flush()
        let text = spans.map(\.text).joined().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        // all one style: the look says it; otherwise the spans do
        let first = spans[0]
        if spans.allSatisfy({ $0.italic == first.italic && $0.bold == first.bold && $0.color == first.color }) {
            look.italic = first.italic
            look.bold = first.bold
            if let color = first.color { look.color = color }
            look.spans = nil
        } else {
            look.spans = trimmed(spans)
        }
        return WebVTT.Cue(start: start, end: end, text: text, look: look)
    }

    private static func apply(_ tag: String, to look: inout SubtitleLook, span: inout SubtitleLook.Span,
                              drawing: inout Bool, base: SubtitleLook, canvas: (width: Double, height: Double)) {
        func number(after prefix: String) -> Double? { Double(tag.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)) }
        if tag.hasPrefix("an"), let value = number(after: "an"), (1...9).contains(Int(value)) {
            look.alignment = Int(value)
        } else if tag.hasPrefix("pos("), let close = tag.firstIndex(of: ")") {
            let numbers = tag[tag.index(tag.startIndex, offsetBy: 4)..<close].split(separator: ",").compactMap {
                Double($0.trimmingCharacters(in: .whitespaces))
            }
            if numbers.count == 2 { look.position = .init(x: numbers[0] / canvas.width, y: numbers[1] / canvas.height) }
        } else if tag.hasPrefix("move("), let close = tag.firstIndex(of: ")") {
            // a sign that slides: shown where it starts
            let numbers = tag[tag.index(tag.startIndex, offsetBy: 5)..<close].split(separator: ",").compactMap {
                Double($0.trimmingCharacters(in: .whitespaces))
            }
            if numbers.count >= 2 { look.position = .init(x: numbers[0] / canvas.width, y: numbers[1] / canvas.height) }
        } else if tag.hasPrefix("p"), let value = number(after: "p") {
            drawing = value > 0
        } else if tag == "i1" || tag == "i0" || tag == "i" {
            span.italic = tag == "i1"
        } else if tag.hasPrefix("b"), let value = number(after: "b") {
            span.bold = value == 1 || value >= 600
        } else if tag.hasPrefix("1c") || (tag.hasPrefix("c") && !tag.hasPrefix("clip")) {
            if let color = color(String(tag.drop(while: { $0 != "&" && $0 != "H" }))) { span.color = color }
        } else if tag.hasPrefix("3c"), let color = color(String(tag.dropFirst(2))) {
            look.outlineColor = color
        } else if tag.hasPrefix("4c"), let color = color(String(tag.dropFirst(2))) {
            look.shadowColor = color
        } else if tag.hasPrefix("fs"), !tag.hasPrefix("fsc"), !tag.hasPrefix("fsp"), let value = number(after: "fs"), value > 0 {
            look.size = value / canvas.height
        } else if tag.hasPrefix("bord"), let value = number(after: "bord") {
            look.outline = value / canvas.height
        } else if tag.hasPrefix("shad"), let value = number(after: "shad") {
            look.shadow = value / canvas.height
        } else if tag.hasPrefix("fn") {
            let name = tag.dropFirst(2).trimmingCharacters(in: .whitespaces)
            if !name.isEmpty { look.font = name }
        } else if tag == "r" {
            span = SubtitleLook.Span(text: span.text, italic: base.italic, bold: base.bold, color: nil)
        }
    }

    /// A style line → its look (sizes against the canvas height).
    static func look(from style: [String: String], height: Double, legacyAlignment: Bool) -> SubtitleLook {
        var look = SubtitleLook()
        look.font = style["fontname"].flatMap { $0.isEmpty ? nil : $0 }
        if let size = Double(style["fontsize"] ?? ""), size > 0 { look.size = size / height }
        if let color = color(style["primarycolour"] ?? "") { look.color = color }
        if let color = color(style["outlinecolour"] ?? "") { look.outlineColor = color }
        if let color = color(style["backcolour"] ?? "") { look.shadowColor = color }
        look.bold = ["-1", "1"].contains(style["bold"] ?? "")
        look.italic = ["-1", "1"].contains(style["italic"] ?? "")
        if let outline = Double(style["outline"] ?? "") { look.outline = outline / height }
        if let shadow = Double(style["shadow"] ?? "") { look.shadow = shadow / height }
        if let margin = Double(style["marginv"] ?? ""), margin > 0 { look.margin = margin / height }
        if let alignment = Int(style["alignment"] ?? "") {
            look.alignment = legacyAlignment ? numpad(fromLegacy: alignment) : min(max(alignment, 1), 9)
        }
        return look
    }

    /// SSA's alignment (1–3 bottom, 5–7 top, 9–11 middle) on the numpad.
    static func numpad(fromLegacy value: Int) -> Int {
        switch value {
        case 5...7: value + 2
        case 9...11: value - 5
        default: min(max(value, 1), 3)
        }
    }

    private static func styleFieldsHaveV4Plus(_ fields: [String]) -> Bool {
        fields.contains("outlinecolour") || fields.contains("underline") || fields.isEmpty
    }

    /// `&HAABBGGRR` or `&HBBGGRR&` (alpha 00 is opaque).
    static func color(_ raw: String) -> SubtitleLook.Color? {
        let hex = raw.uppercased().replacingOccurrences(of: "&", with: "").replacingOccurrences(of: "H", with: "")
            .trimmingCharacters(in: .whitespaces)
        guard !hex.isEmpty, hex.count <= 8, let value = UInt32(hex, radix: 16) else { return nil }
        let red = Double(value & 0xFF) / 255, green = Double((value >> 8) & 0xFF) / 255
        let blue = Double((value >> 16) & 0xFF) / 255, alpha = 1 - Double((value >> 24) & 0xFF) / 255
        return SubtitleLook.Color(red: red, green: green, blue: blue, alpha: alpha)
    }

    /// `0:01:02.34` (hours, minutes, seconds and hundredths).
    static func time(_ raw: String?) -> Double? {
        guard let parts = raw?.trimmingCharacters(in: .whitespaces).split(separator: ":"), parts.count == 3,
              let hours = Double(parts[0]), let minutes = Double(parts[1]), let seconds = Double(parts[2])
        else { return nil }
        return hours * 3600 + minutes * 60 + seconds
    }

    /// The spans with the line's leading and trailing space gone.
    private static func trimmed(_ spans: [SubtitleLook.Span]) -> [SubtitleLook.Span] {
        var spans = spans
        while let first = spans.first, first.text.allSatisfy(\.isWhitespace) { spans.removeFirst() }
        while let last = spans.last, last.text.allSatisfy(\.isWhitespace) { spans.removeLast() }
        if !spans.isEmpty {
            spans[0].text = String(spans[0].text.drop(while: \.isWhitespace))
            spans[spans.count - 1].text = String(spans[spans.count - 1].text.reversed().drop(while: \.isWhitespace).reversed())
        }
        return spans
    }
}
