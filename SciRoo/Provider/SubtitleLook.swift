import Foundation

/// How a subtitle line is placed and drawn, as its file describes it: where on the picture (an
/// edge or corner, an exact spot for a sign, or a path it moves along), its font, size,
/// spacing, scale and angle, colours and see-through-ness, outline (or a box) and shadow, how
/// it fades in and out, and the parts in italics, bold, underlined or another colour. Sizes are
/// fractions of the picture (ASS gives them against its own canvas, `PlayResX`×`PlayResY`), so
/// a line is the same size on any screen. WebVTT lines carry their italics and placement; SRT
/// and unstyled lines take the standard look: white, outlined in black, along the bottom.
nonisolated struct SubtitleLook: Hashable, Sendable {
    nonisolated struct Color: Hashable, Sendable {
        var red: Double, green: Double, blue: Double, alpha: Double = 1
        static let white = Color(red: 1, green: 1, blue: 1)
        static let black = Color(red: 0, green: 0, blue: 0)
    }

    nonisolated struct Point: Hashable, Sendable {
        var x: Double, y: Double
    }

    /// A stretch of the line in its own style (`{\i1}…{\i0}`, `<i>…</i>`).
    nonisolated struct Span: Hashable, Sendable {
        var text: String
        var italic = false
        var bold = false
        var underline = false
        var strikeout = false
        var color: Color? = nil
    }

    /// A sign moving from one spot to another (ASS's `\move`), over part of its time (seconds
    /// from its start; both zero: all of it).
    nonisolated struct Move: Hashable, Sendable {
        var from: Point, to: Point
        var begin = 0.0, finish = 0.0
    }

    /// How see-through the line is over its time (ASS's `\fad` and `\fade`): opacity `first`
    /// until `t1`, to `middle` by `t2`, held until `t3`, to `last` by `t4` (seconds from its
    /// start).
    nonisolated struct Fade: Hashable, Sendable {
        var first = 0.0, middle = 1.0, last = 0.0
        var t1 = 0.0, t2 = 0.0, t3 = 0.0, t4 = 0.0
    }

    /// The numpad: 1–3 along the bottom, 4–6 across the middle, 7–9 along the top (left, centre,
    /// right); 2 is bottom centre.
    var alignment = 2
    /// An exact spot (0–1 of the picture's width and height) the line's anchor sits on (ASS's
    /// `\pos`): signs over the thing they translate.
    var position: Point? = nil
    /// How far across the picture (0–1) the line's anchor is, its height left to its margin (a
    /// WebVTT cue's `position`): it still stacks with other lines and keeps clear of controls.
    var across: Double? = nil
    var move: Move? = nil
    var fade: Fade? = nil
    /// The font's size, a fraction of the picture's height; nil for the standard size.
    var size: Double? = nil
    var font: String? = nil
    var color: Color = .white
    var outlineColor: Color = .black
    /// Outline and shadow thickness, fractions of the picture's height; nil for the standard.
    var outline: Double? = nil
    var shadow: Double? = nil
    var shadowColor: Color = Color(red: 0, green: 0, blue: 0, alpha: 0.6)
    /// An opaque box in the outline colour behind the line instead of an outline (ASS's
    /// `BorderStyle: 3`).
    var boxed = false
    /// Edges softened (`\blur`, `\be`), a fraction of the picture's height.
    var blur = 0.0
    var bold = false
    var italic = false
    var underline = false
    var strikeout = false
    /// Stretch across and up (`ScaleX`/`ScaleY`, `\fscx`/`\fscy`): 1 is as drawn.
    var scaleX = 1.0, scaleY = 1.0
    /// Turned anticlockwise, in degrees (`Angle`, `\frz`).
    var rotation = 0.0
    /// Extra space between letters, a fraction of the picture's height (`Spacing`, `\fsp`).
    var spacing = 0.0
    /// Distance from the top or bottom edge, a fraction of the picture's height.
    var margin: Double? = nil
    /// Distances from the left and right edges, fractions of the picture's width.
    var marginLeft: Double? = nil
    var marginRight: Double? = nil
    /// Higher layers are drawn over lower ones.
    var layer = 0
    /// One of a crowd of signs whose places a conversion lost: they share one small block along
    /// the top (see `SubtitleTidying`).
    var isCrowded = false
    /// The line's parts when they differ in style; nil when it's all one.
    var spans: [Span]? = nil

    static let standard = SubtitleLook()

    /// 0, 0.5 or 1 across: where the line's anchor is along its width.
    var horizontalAnchor: Double { [0, 0.5, 1][(alignment - 1) % 3] }
    /// 0 (top), 0.5 or 1 (bottom): where the line's anchor is along its height.
    var verticalAnchor: Double { alignment >= 7 ? 0 : alignment >= 4 ? 0.5 : 1 }

    /// It changes while it's up (it fades or moves): drawn afresh as it plays.
    var isAnimated: Bool { fade != nil || move != nil }

    /// Where the line is `elapsed` seconds after it came up (a moving sign along its path).
    func position(after elapsed: Double, of duration: Double) -> Point? {
        guard let move else { return position }
        let (begin, finish) = move.begin == 0 && move.finish == 0 ? (0, duration) : (move.begin, move.finish)
        let progress = finish > begin ? min(max((elapsed - begin) / (finish - begin), 0), 1) : (elapsed >= finish ? 1 : 0)
        return Point(x: move.from.x + (move.to.x - move.from.x) * progress,
                     y: move.from.y + (move.to.y - move.from.y) * progress)
    }

    /// How opaque the line is `elapsed` seconds after it came up (1 unless it fades).
    func opacity(after elapsed: Double) -> Double {
        guard let fade else { return 1 }
        func between(_ a: Double, _ b: Double, from t0: Double, to t1: Double) -> Double {
            t1 > t0 ? a + (b - a) * min(max((elapsed - t0) / (t1 - t0), 0), 1) : b
        }
        if elapsed < fade.t1 { return fade.first }
        if elapsed < fade.t2 { return between(fade.first, fade.middle, from: fade.t1, to: fade.t2) }
        if elapsed < fade.t3 { return fade.middle }
        if elapsed < fade.t4 { return between(fade.middle, fade.last, from: fade.t3, to: fade.t4) }
        return fade.last
    }
}

/// ASS/SSA: the canvas, the styles, and each `Dialogue:` line with its override tags.
nonisolated enum ASS {
    typealias Canvas = (width: Double, height: Double)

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
        let canvas: Canvas = (playX, playY)
        let legacy = !rawStyles.isEmpty && !styleFieldsHaveV4Plus(styleFields)
        let styles = rawStyles.mapValues { look(from: $0, canvas: canvas, legacyAlignment: legacy) }

        var cues: [WebVTT.Cue] = []
        for dialogue in dialogues {
            guard let start = time(dialogue["start"]), let end = time(dialogue["end"]), end > start,
                  let text = dialogue["text"]
            else { continue }
            var base = styles[(dialogue["style"] ?? "").lowercased().replacingOccurrences(of: "*", with: "")]
                ?? styles["default"] ?? .standard
            base.layer = Int(dialogue["layer"]?.trimmingCharacters(in: .whitespaces) ?? "") ?? 0
            // a line's own margins, where given, over its style's
            func margin(_ key: String) -> Double? {
                Double(dialogue[key]?.trimmingCharacters(in: .whitespaces) ?? "").flatMap { $0 > 0 ? $0 : nil }
            }
            if let value = margin("marginv") { base.margin = value / playY }
            if let value = margin("marginl") { base.marginLeft = value / playX }
            if let value = margin("marginr") { base.marginRight = value / playX }
            guard let cue = cue(text, start: start, end: end, base: base, canvas: canvas) else { continue }
            cues.append(cue)
        }
        return cues.sorted { $0.start < $1.start }
    }

    /// One line's text, its override tags (`{\an8}`, `{\pos(320,40)}`, `{\fad(200,300)}`,
    /// `{\i1}`, `{\c&H00FFFF&}`…) applied: nil for a vector drawing (`\p1`), or nothing left
    /// to show.
    static func cue(_ raw: String, start: Double, end: Double, base: SubtitleLook, canvas: Canvas) -> WebVTT.Cue? {
        var look = base
        var spans: [SubtitleLook.Span] = []
        var current = SubtitleLook.Span(text: "", italic: base.italic, bold: base.bold,
                                        underline: base.underline, strikeout: base.strikeout, color: nil)
        var drawing = false
        var rest = Substring(raw)
        let duration = end - start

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
                    apply(tag, to: &look, span: &current, drawing: &drawing, base: base, canvas: canvas, duration: duration)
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
        if spans.allSatisfy({ $0.italic == first.italic && $0.bold == first.bold && $0.underline == first.underline
                && $0.strikeout == first.strikeout && $0.color == first.color }) {
            look.italic = first.italic
            look.bold = first.bold
            look.underline = first.underline
            look.strikeout = first.strikeout
            if let color = first.color { look.color = color }
            look.spans = nil
        } else {
            look.spans = trimmed(spans)
        }
        return WebVTT.Cue(start: start, end: end, text: text, look: look)
    }

    /// One override tag (without its backslash).
    private static func apply(_ tag: String, to look: inout SubtitleLook, span: inout SubtitleLook.Span,
                              drawing: inout Bool, base: SubtitleLook, canvas: Canvas, duration: Double) {
        func number(after prefix: String) -> Double? { Double(tag.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)) }
        func arguments(after prefix: String) -> [Double] {
            guard let close = tag.firstIndex(of: ")") else { return [] }
            return tag[tag.index(tag.startIndex, offsetBy: prefix.count)..<close].split(separator: ",").compactMap {
                Double($0.trimmingCharacters(in: .whitespaces))
            }
        }
        func point(_ x: Double, _ y: Double) -> SubtitleLook.Point { .init(x: x / canvas.width, y: y / canvas.height) }

        if tag.hasPrefix("an"), let value = number(after: "an"), (1...9).contains(Int(value)) {
            look.alignment = Int(value)
        } else if tag.hasPrefix("a"), !tag.hasPrefix("alpha"), let value = number(after: "a") {
            look.alignment = numpad(fromLegacy: Int(value))
        } else if tag.hasPrefix("pos(") {
            let values = arguments(after: "pos(")
            if values.count == 2 { look.position = point(values[0], values[1]) }
        } else if tag.hasPrefix("move(") {
            // a sign that slides: from one spot to another, over the given part of its time
            let values = arguments(after: "move(")
            if values.count >= 4 {
                let from = point(values[0], values[1]), to = point(values[2], values[3])
                look.position = from
                look.move = .init(from: from, to: to,
                                  begin: values.count >= 6 ? values[4] / 1000 : 0, finish: values.count >= 6 ? values[5] / 1000 : 0)
            }
        } else if tag.hasPrefix("fade(") {
            let values = arguments(after: "fade(")
            if values.count == 7 {
                look.fade = .init(first: 1 - values[0] / 255, middle: 1 - values[1] / 255, last: 1 - values[2] / 255,
                                  t1: values[3] / 1000, t2: values[4] / 1000, t3: values[5] / 1000, t4: values[6] / 1000)
            }
        } else if tag.hasPrefix("fad(") {
            let values = arguments(after: "fad(")
            if values.count == 2 {
                look.fade = .init(first: 0, middle: 1, last: 0, t1: 0, t2: values[0] / 1000,
                                  t3: max(duration - values[1] / 1000, values[0] / 1000), t4: duration)
            }
        } else if tag.hasPrefix("p"), let value = number(after: "p") {
            drawing = value > 0
        } else if tag == "i1" || tag == "i0" || tag == "i" {
            span.italic = tag == "i1"
        } else if tag == "u1" || tag == "u0" || tag == "u" {
            span.underline = tag == "u1"
        } else if tag == "s1" || tag == "s0" || tag == "s" {
            span.strikeout = tag == "s1"
        } else if tag.hasPrefix("blur"), let value = number(after: "blur") {
            look.blur = value / canvas.height
        } else if tag.hasPrefix("be"), let value = number(after: "be") {
            look.blur = value / canvas.height
        } else if tag.hasPrefix("bord"), let value = number(after: "bord") {
            look.outline = value / canvas.height
        } else if tag.hasPrefix("b"), let value = number(after: "b") {
            span.bold = value == 1 || value >= 600
        } else if tag.hasPrefix("alpha"), let alpha = self.alpha(String(tag.dropFirst(5))) {
            look.color.alpha = alpha
            look.outlineColor.alpha = alpha
            look.shadowColor.alpha = alpha
        } else if tag.hasPrefix("1a"), let alpha = self.alpha(String(tag.dropFirst(2))) {
            look.color.alpha = alpha
        } else if tag.hasPrefix("3a"), let alpha = self.alpha(String(tag.dropFirst(2))) {
            look.outlineColor.alpha = alpha
        } else if tag.hasPrefix("4a"), let alpha = self.alpha(String(tag.dropFirst(2))) {
            look.shadowColor.alpha = alpha
        } else if tag.hasPrefix("1c") || (tag.hasPrefix("c") && !tag.hasPrefix("clip")) {
            if var color = color(String(tag.drop(while: { $0 != "&" && $0 != "H" }))) {
                color.alpha = look.color.alpha // \c sets the colour, not how see-through it is
                span.color = color
            }
        } else if tag.hasPrefix("3c"), var color = color(String(tag.dropFirst(2))) {
            color.alpha = look.outlineColor.alpha
            look.outlineColor = color
        } else if tag.hasPrefix("4c"), var color = color(String(tag.dropFirst(2))) {
            color.alpha = look.shadowColor.alpha
            look.shadowColor = color
        } else if tag.hasPrefix("fscx"), let value = number(after: "fscx") {
            look.scaleX = value / 100
        } else if tag.hasPrefix("fscy"), let value = number(after: "fscy") {
            look.scaleY = value / 100
        } else if tag.hasPrefix("fsp"), let value = number(after: "fsp") {
            look.spacing = value / canvas.height
        } else if tag.hasPrefix("fs"), let value = number(after: "fs"), value > 0 {
            look.size = value / canvas.height
        } else if tag.hasPrefix("frz"), let value = number(after: "frz") {
            look.rotation = value
        } else if tag.hasPrefix("fr"), !tag.hasPrefix("frx"), !tag.hasPrefix("fry"), let value = number(after: "fr") {
            look.rotation = value
        } else if tag.hasPrefix("shad"), let value = number(after: "shad") {
            look.shadow = value / canvas.height
        } else if tag.hasPrefix("fn") {
            let name = tag.dropFirst(2).trimmingCharacters(in: .whitespaces)
            if !name.isEmpty { look.font = name }
        } else if tag == "r" {
            span = SubtitleLook.Span(text: span.text, italic: base.italic, bold: base.bold,
                                     underline: base.underline, strikeout: base.strikeout, color: nil)
        }
    }

    /// A style line → its look (sizes against the canvas).
    static func look(from style: [String: String], canvas: Canvas, legacyAlignment: Bool) -> SubtitleLook {
        var look = SubtitleLook()
        look.font = style["fontname"].flatMap { $0.isEmpty ? nil : $0 }
        if let size = Double(style["fontsize"] ?? ""), size > 0 { look.size = size / canvas.height }
        if let color = color(style["primarycolour"] ?? "") { look.color = color }
        if let color = color(style["outlinecolour"] ?? "") { look.outlineColor = color }
        if let color = color(style["backcolour"] ?? "") { look.shadowColor = color }
        func flag(_ key: String) -> Bool { ["-1", "1"].contains(style[key] ?? "") }
        look.bold = flag("bold")
        look.italic = flag("italic")
        look.underline = flag("underline")
        look.strikeout = flag("strikeout")
        if let outline = Double(style["outline"] ?? "") { look.outline = outline / canvas.height }
        if let shadow = Double(style["shadow"] ?? "") { look.shadow = shadow / canvas.height }
        look.boxed = style["borderstyle"] == "3"
        if let scale = Double(style["scalex"] ?? ""), scale > 0 { look.scaleX = scale / 100 }
        if let scale = Double(style["scaley"] ?? ""), scale > 0 { look.scaleY = scale / 100 }
        if let spacing = Double(style["spacing"] ?? "") { look.spacing = spacing / canvas.height }
        if let angle = Double(style["angle"] ?? "") { look.rotation = angle }
        if let margin = Double(style["marginv"] ?? ""), margin > 0 { look.margin = margin / canvas.height }
        if let margin = Double(style["marginl"] ?? ""), margin > 0 { look.marginLeft = margin / canvas.width }
        if let margin = Double(style["marginr"] ?? ""), margin > 0 { look.marginRight = margin / canvas.width }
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

    /// `&H80&`: how see-through (00 opaque, FF invisible), as an opacity.
    static func alpha(_ raw: String) -> Double? {
        let hex = raw.uppercased().replacingOccurrences(of: "&", with: "").replacingOccurrences(of: "H", with: "")
            .trimmingCharacters(in: .whitespaces)
        guard !hex.isEmpty, hex.count <= 2, let value = UInt8(hex, radix: 16) else { return nil }
        return 1 - Double(value) / 255
    }

    /// The file with every line `seconds` later (or sooner).
    static func shifted(_ body: String, by seconds: Double) -> String {
        var startField = 1, endField = 2, inEvents = false
        func written(_ time: Double) -> String {
            let hundredths = Int((max(time, 0) * 100).rounded())
            return String(format: "%d:%02d:%02d.%02d", hundredths / 360_000, hundredths / 6000 % 60, hundredths / 100 % 60, hundredths % 100)
        }
        return body.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map { line -> String in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("[") { inEvents = trimmed.lowercased() == "[events]" }
            if inEvents, trimmed.lowercased().hasPrefix("format:") {
                let names = trimmed.dropFirst(7).split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
                startField = names.firstIndex(of: "start") ?? 1
                endField = names.firstIndex(of: "end") ?? 2
            }
            guard trimmed.hasPrefix("Dialogue:") else { return String(line) }
            var fields = trimmed.dropFirst(9).split(separator: ",", maxSplits: max(startField, endField) + 1, omittingEmptySubsequences: false).map(String.init)
            for field in [startField, endField] where fields.indices.contains(field) {
                if let time = time(fields[field]) { fields[field] = written(time + seconds) }
            }
            return "Dialogue:" + fields.joined(separator: ",")
        }.joined(separator: "\n")
    }

    /// `0:01:02.34` (hours, minutes, seconds and hundredths).
    static func time(_ raw: String?) -> Double? {
        guard let parts = raw?.trimmingCharacters(in: .whitespaces).split(separator: ":"), parts.count == 3,
              let hours = Double(parts[0]), let minutes = Double(parts[1]), let seconds = Double(parts[2])
        else { return nil }
        return hours * 3600 + minutes * 60 + seconds
    }

    /// The spans with the line's leading and trailing space gone.
    static func trimmed(_ spans: [SubtitleLook.Span]) -> [SubtitleLook.Span] {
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
