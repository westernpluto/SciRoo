import Foundation

/// An ASS line's override tags (`{\pos(320,40)\fad(200,0)\c&H00FFFF&}`), read and then played
/// out at a moment: what each stretch of the line is drawn with then (font, size, weight,
/// stretch, spacing, turns and slants, the four colours and how see-through each is, outline,
/// shadow, softened edges, karaoke) and what holds for the whole line (where it's anchored and
/// where it's moving, its turning point, how faded it is, its clip, how it wraps).
///
/// The tags as VSFilter takes them: a tag that sets something with nothing after it
/// sets it back to the line's style; `\pos`, `\move`, `\org`, `\fad`/`\fade` and `\an` count
/// the first time they appear, `\clip` the last; `\t` eases what it holds from what's set at
/// that point to its values over its time; `\r` starts over from a style.
nonisolated enum ASSTags {
    nonisolated enum KaraokeKind: Hashable, Sendable {
        /// `\k`: the syllable turns from the secondary colour to the primary as it starts.
        case instant
        /// `\kf` (`\K`): the primary colour sweeps across it, left to right, over its time.
        case sweep
        /// `\ko`: like `\k`, and its outline shows only once it starts.
        case outline
    }

    nonisolated enum Tag: Sendable {
        case weight(Int?)
        case italic(Bool?), underline(Bool?), strikeOut(Bool?)
        case border(Double?), borderX(Double?), borderY(Double?)
        case shadow(Double?), shadowX(Double?), shadowY(Double?)
        case edgeBlur(Double?), blur(Double?)
        case fontName(String?)
        case fontSize(Double?), fontSizeStep(Double)
        case scaleX(Double?), scaleY(Double?)
        case spacing(Double?)
        case rotateX(Double?), rotateY(Double?), rotateZ(Double?)
        case shearX(Double?), shearY(Double?)
        /// Colour 1–4 (primary, secondary, outline, back), as BGR; nil: the style's.
        case color(Int, UInt32?)
        /// See-through-ness of colour 1–4, or all four (0); nil: the style's.
        case alpha(Int, UInt8?)
        case alignment(Int)
        case karaoke(KaraokeKind, Double)
        case karaokeTime(Double)
        case wrap(Int?)
        case reset(String?)
        case position(Double, Double)
        case move(Double, Double, Double, Double, Double?, Double?)
        case origin(Double, Double)
        case fade(Double, Double)
        case fadeComplex(Double, Double, Double, Double, Double, Double, Double)
        case clipRect(Double, Double, Double, Double, inverse: Bool)
        case clipDrawing(scale: Int, commands: String, inverse: Bool)
        case drawing(Int)
        case baselineOffset(Double)
        case transform(start: Double?, end: Double?, accel: Double, tags: [Tag])
    }

    /// A line as written: tag blocks, text, and line breaks (`\N` always; `\n` only when the
    /// line doesn't wrap by itself).
    nonisolated enum Item: Sendable {
        case tags([Tag])
        case text(String)
        case hardBreak
        case softBreak
    }

    /// Everything one stretch of a line is drawn with.
    nonisolated struct RunStyle: Hashable, Sendable {
        var fontName: String
        var fontSize: Double
        var weight: Int
        var italic: Bool, underline: Bool, strikeOut: Bool
        var scaleX: Double, scaleY: Double
        var spacing: Double
        var rotateX = 0.0, rotateY = 0.0, rotateZ: Double
        var shearX = 0.0, shearY = 0.0
        var primary: ASSScript.Color, secondary: ASSScript.Color, outline: ASSScript.Color, back: ASSScript.Color
        var borderX: Double, borderY: Double
        var shadowX: Double, shadowY: Double
        var edgeBlur = 0.0, blur = 0.0
        /// Drawing mode (`\p`): 0 for text, else the drawing's coordinates are halved n−1 times.
        var drawingScale = 0
        var baselineOffset = 0.0
        var borderStyle: Int

        init(_ style: ASSScript.Style) {
            fontName = style.fontName
            fontSize = style.fontSize
            weight = style.weight
            italic = style.italic
            underline = style.underline
            strikeOut = style.strikeOut
            scaleX = style.scaleX
            scaleY = style.scaleY
            spacing = style.spacing
            rotateZ = style.angle
            primary = style.primary
            secondary = style.secondary
            outline = style.outline
            back = style.back
            borderX = style.outlineWidth
            borderY = style.outlineWidth
            shadowX = style.shadowDepth
            shadowY = style.shadowDepth
            borderStyle = style.borderStyle
        }

        /// Turned or slanted (drawn through the 3D transform).
        var isTransformed: Bool {
            rotateX != 0 || rotateY != 0 || rotateZ != 0 || shearX != 0 || shearY != 0
        }
    }

    nonisolated struct Karaoke: Hashable, Sendable {
        var kind: KaraokeKind
        /// When the syllable starts and how long it lasts, in seconds from the line's start.
        var start: Double, duration: Double
        /// Which syllable (a syllable's stretches sweep as one).
        var syllable: Int
    }

    /// A stretch of the line in one style: text (`\n` where it breaks) or a drawing's commands.
    nonisolated struct Segment: Hashable, Sendable {
        var text: String
        var style: RunStyle
        var karaoke: Karaoke? = nil
        var isDrawing: Bool { style.drawingScale > 0 }
    }

    nonisolated enum Clip: Hashable, Sendable {
        case rect(x1: Double, y1: Double, x2: Double, y2: Double)
        case drawing(scale: Int, commands: String)
    }

    /// A line at one moment.
    nonisolated struct Line: Sendable {
        var segments: [Segment]
        var alignment: Int
        /// Where its anchor is on the canvas, if it's placed (`\pos`, or where `\move` has it now).
        var position: (x: Double, y: Double)?
        /// The point it turns about (`\org`); nil: its anchor.
        var origin: (x: Double, y: Double)?
        /// How faded it is: 0 not at all, 255 gone.
        var fade: Double
        var clip: Clip?
        var inverseClip = false
        var wrapStyle: Int
        /// It changes while it's up (`\t`, `\move`, fades, karaoke): drawn afresh each frame.
        var isAnimated: Bool
        /// Placed exactly (`\pos`, `\move`): it doesn't wrap around other lines or move for them.
        var isPositioned: Bool { position != nil }
        /// Its margins (its own, else its style's).
        var marginL: Double, marginR: Double, marginV: Double
        /// Its distance from the top and from the bottom (SSA v4++ gives them apart; else both
        /// are its vertical margin).
        var marginTop: Double, marginBottom: Double
        /// A banner or scroll (the Effect field), unless it's placed exactly.
        var effect: ASSScript.Effect? = nil
    }

    // MARK: Reading

    /// A line's text → its tag blocks, text and breaks. Text in braces that isn't a tag is a
    /// comment; a brace that's never closed is text.
    static func items(_ text: String) -> [Item] {
        var items: [Item] = []
        var buffer = ""
        func flush() {
            if !buffer.isEmpty { items.append(.text(buffer)); buffer = "" }
        }
        var index = text.startIndex
        while index < text.endIndex {
            let character = text[index]
            if character == "{", let close = text[index...].firstIndex(of: "}") {
                flush()
                let tags = Self.tags(text[text.index(after: index)..<close])
                if !tags.isEmpty { items.append(.tags(tags)) }
                index = text.index(after: close)
                continue
            }
            if character == "\\", text.index(after: index) < text.endIndex {
                let next = text[text.index(after: index)]
                switch next {
                case "N":
                    flush()
                    items.append(.hardBreak)
                    index = text.index(index, offsetBy: 2)
                    continue
                case "n":
                    flush()
                    items.append(.softBreak)
                    index = text.index(index, offsetBy: 2)
                    continue
                case "h":
                    buffer.append("\u{00A0}")
                    index = text.index(index, offsetBy: 2)
                    continue
                default: break
                }
            }
            buffer.append(character)
            index = text.index(after: index)
        }
        flush()
        return items
    }

    /// Tag names, longest first where one starts another.
    private static let names = ["xbord", "ybord", "xshad", "yshad", "fscx", "fscy", "fsp", "fs", "fn", "fax", "fay",
                                "frx", "fry", "frz", "fr", "fade", "fad", "fe", "blur", "bord", "be", "b", "iclip", "i",
                                "clip", "1c", "2c", "3c", "4c", "1a", "2a", "3a", "4a", "alpha", "an", "a", "c",
                                "kf", "ko", "kt", "k", "K", "move", "org", "pbo", "pos", "p", "q", "r", "shad", "s", "t", "u"]

    /// One tag block's tags (what's between the braces).
    static func tags(_ block: Substring) -> [Tag] {
        var tags: [Tag] = []
        for raw in split(block) {
            guard let name = names.first(where: { raw.hasPrefix($0) }) else { continue }
            let rest = raw.dropFirst(name.count)
            if let tag = tag(name, rest) { tags.append(tag) }
        }
        return tags
    }

    /// A block's tags as written, each without its backslash: a tag runs to the next backslash,
    /// or for one with parentheses to its closing one (`\t(…)` holds tags of its own).
    private static func split(_ block: Substring) -> [Substring] {
        var tags: [Substring] = []
        var index = block.startIndex
        while let slash = block[index...].firstIndex(of: "\\") {
            let start = block.index(after: slash)
            var cursor = start
            // the name and anything up to a parenthesis or the next tag
            while cursor < block.endIndex, block[cursor] != "\\", block[cursor] != "(" {
                cursor = block.index(after: cursor)
            }
            if cursor < block.endIndex, block[cursor] == "(" {
                let isTransform = block[start..<cursor].trimmingCharacters(in: .whitespaces) == "t"
                var depth = 0
                var end = cursor
                scan: while end < block.endIndex {
                    switch block[end] {
                    case "(": depth += 1
                    case ")":
                        depth -= 1
                        if depth == 0 { end = block.index(after: end); break scan }
                    case "\\" where !isTransform:
                        break scan
                    default: break
                    }
                    end = block.index(after: end)
                }
                cursor = end
            }
            tags.append(block[start..<cursor])
            index = cursor
            if index >= block.endIndex { break }
        }
        return tags
    }

    /// A parenthesised tag's arguments: split at commas outside nested parentheses.
    private static func arguments(_ rest: Substring) -> [Substring]? {
        let trimmed = rest.drop(while: { $0 == " " })
        guard trimmed.first == "(" else { return nil }
        var body = trimmed.dropFirst()
        if let close = lastClosing(body) { body = body[..<close] }
        var parts: [Substring] = []
        var depth = 0
        var start = body.startIndex
        var index = body.startIndex
        while index < body.endIndex {
            switch body[index] {
            case "(": depth += 1
            case ")": depth -= 1
            case "," where depth == 0:
                parts.append(body[start..<index])
                start = body.index(after: index)
            default: break
            }
            index = body.index(after: index)
        }
        parts.append(body[start..<body.endIndex])
        return parts.map { $0.trimmingCharacters(in: .whitespaces)[...] }
    }

    /// The parenthesis closing the opening one (the last, nested ones aside).
    private static func lastClosing(_ body: Substring) -> Substring.Index? {
        var depth = 0
        var index = body.startIndex
        while index < body.endIndex {
            switch body[index] {
            case "(": depth += 1
            case ")":
                if depth == 0 { return index }
                depth -= 1
            default: break
            }
            index = body.index(after: index)
        }
        return nil
    }

    /// The number a tag's value starts with (`30`, `-12.5`, `+2`): nil if there's none.
    static func number(_ raw: some StringProtocol) -> Double? {
        var text = Substring(raw).drop(while: { $0 == " " || $0 == "(" })
        var end = text.startIndex
        var sawDigit = false, sawDot = false
        if end < text.endIndex, text[end] == "-" || text[end] == "+" { end = text.index(after: end) }
        while end < text.endIndex {
            let character = text[end]
            if character.isASCII, character.isNumber {
                sawDigit = true
            } else if character == ".", !sawDot {
                sawDot = true
            } else if (character == "e" || character == "E"), sawDigit {
                // an exponent, if digits follow
                let after = text.index(after: end)
                var probe = after
                if probe < text.endIndex, text[probe] == "-" || text[probe] == "+" { probe = text.index(after: probe) }
                guard probe < text.endIndex, text[probe].isASCII, text[probe].isNumber else { break }
                end = probe
                while end < text.endIndex, text[end].isASCII, text[end].isNumber { end = text.index(after: end) }
                break
            } else {
                break
            }
            end = text.index(after: end)
        }
        guard sawDigit else { return nil }
        text = text[..<end]
        // nothing absurd reaches the renderer (a pixel count from 1e400 would overflow)
        guard let value = Double(text), value.isFinite else { return nil }
        return min(max(value, -1e7), 1e7)
    }

    private static func tag(_ name: String, _ rest: Substring) -> Tag? {
        let value = rest.trimmingCharacters(in: .whitespaces)
        let number = Self.number(value)
        switch name {
        case "b": return .weight(number.map { ASSScript.weight(Int($0)) })
        case "i": return .italic(number.map { $0 != 0 })
        case "u": return .underline(number.map { $0 != 0 })
        case "s": return .strikeOut(number.map { $0 != 0 })
        case "bord": return .border(number.map { max($0, 0) })
        case "xbord": return .borderX(number.map { max($0, 0) })
        case "ybord": return .borderY(number.map { max($0, 0) })
        case "shad": return .shadow(number.map { max($0, 0) })
        case "xshad": return .shadowX(number)
        case "yshad": return .shadowY(number)
        case "be": return .edgeBlur(number.map { max($0, 0) })
        case "blur": return .blur(number.map { max($0, 0) })
        case "fn": return .fontName(value.isEmpty || value == "0" ? nil : value)
        case "fs":
            if let first = value.first, first == "+" || first == "-", let step = number { return .fontSizeStep(step) }
            return .fontSize(number.flatMap { $0 > 0 ? $0 : nil })
        case "fscx": return .scaleX(number.map { max($0, 0) / 100 })
        case "fscy": return .scaleY(number.map { max($0, 0) / 100 })
        case "fsp": return .spacing(number)
        case "frx": return .rotateX(number)
        case "fry": return .rotateY(number)
        case "frz", "fr": return .rotateZ(number)
        case "fax": return .shearX(number)
        case "fay": return .shearY(number)
        case "fe": return nil
        case "c", "1c", "2c", "3c", "4c":
            let which = name == "c" ? 1 : Int(String(name.first!))!
            return .color(which, value.isEmpty ? nil : ASSScript.hexNumber(value).map { $0 & 0xFFFFFF })
        case "alpha", "1a", "2a", "3a", "4a":
            let which = name == "alpha" ? 0 : Int(String(name.first!))!
            return .alpha(which, value.isEmpty ? nil : ASSScript.hexNumber(value).map { UInt8($0 & 0xFF) })
        case "an":
            guard let number, (1...9).contains(Int(number)) else { return nil }
            return .alignment(Int(number))
        case "a":
            guard let number, [1, 2, 3, 5, 6, 7, 9, 10, 11].contains(Int(number)) else { return nil }
            return .alignment(ASSScript.numpad(fromLegacy: Int(number)))
        case "k": return .karaoke(.instant, number ?? 0)
        case "K", "kf": return .karaoke(.sweep, number ?? 0)
        case "ko": return .karaoke(.outline, number ?? 0)
        case "kt": return .karaokeTime(number ?? 0)
        case "q": return .wrap(number.map { min(max(Int($0), 0), 3) })
        case "r": return .reset(value.isEmpty ? nil : value)
        case "p": return .drawing(max(Int(number ?? 0), 0))
        case "pbo": return .baselineOffset(number ?? 0)
        case "pos", "org":
            guard let args = arguments(rest), args.count >= 2, let x = Self.number(args[0]), let y = Self.number(args[1]) else { return nil }
            return name == "pos" ? .position(x, y) : .origin(x, y)
        case "move":
            guard let args = arguments(rest), args.count >= 4 else { return nil }
            let values = args.map { Self.number($0) }
            guard let x1 = values[0], let y1 = values[1], let x2 = values[2], let y2 = values[3] else { return nil }
            if args.count >= 6, let t1 = values[4], let t2 = values[5] { return .move(x1, y1, x2, y2, t1, t2) }
            return .move(x1, y1, x2, y2, nil, nil)
        case "fad":
            guard let args = arguments(rest), args.count >= 2, let fadeIn = Self.number(args[0]), let fadeOut = Self.number(args[1]) else { return nil }
            return .fade(fadeIn, fadeOut)
        case "fade":
            guard let args = arguments(rest) else { return nil }
            let values = args.compactMap { Self.number($0) }
            if values.count == 7 {
                return .fadeComplex(values[0], values[1], values[2], values[3], values[4], values[5], values[6])
            }
            if values.count == 2 { return .fade(values[0], values[1]) }
            return nil
        case "clip", "iclip":
            guard let args = arguments(rest) else { return nil }
            let inverse = name == "iclip"
            if args.count == 4 {
                let values = args.map { Self.number($0) }
                guard let x1 = values[0], let y1 = values[1], let x2 = values[2], let y2 = values[3] else { return nil }
                return .clipRect(x1, y1, x2, y2, inverse: inverse)
            }
            if args.count == 1 { return .clipDrawing(scale: 1, commands: String(args[0]), inverse: inverse) }
            if args.count == 2, let scale = Self.number(args[0]) {
                return .clipDrawing(scale: max(Int(scale), 1), commands: String(args[1]), inverse: inverse)
            }
            return nil
        case "t":
            guard let args = arguments(rest), let tagsAt = args.firstIndex(where: { $0.hasPrefix("\\") }) else { return nil }
            let numbers = args[..<tagsAt].compactMap { Self.number($0) }
            let inner = Self.tags(args[tagsAt...].joined(separator: ",")[...])
            switch numbers.count {
            case 0: return .transform(start: nil, end: nil, accel: 1, tags: inner)
            case 1: return .transform(start: nil, end: nil, accel: numbers[0], tags: inner)
            case 2: return .transform(start: numbers[0], end: numbers[1], accel: 1, tags: inner)
            default: return .transform(start: numbers[0], end: numbers[1], accel: numbers[2], tags: inner)
            }
        default: return nil
        }
    }

    // MARK: Playing out

    /// The line `event` at `time` (seconds, on the video's clock): its stretches as they're
    /// drawn then, and what holds for all of it.
    static func line(_ event: ASSScript.Event, in script: ASSScript, at time: Double) -> Line {
        line(items(event.text), event: event, in: script, at: time)
    }

    static func line(_ items: [Item], event: ASSScript.Event, in script: ASSScript, at time: Double) -> Line {
        let style = script.style(named: event.style)
        let duration = (event.end - event.start) * 1000
        let now = (time - event.start) * 1000

        var run = RunStyle(style)
        // what a tag with no value goes back to: the line's style, or the one `\r` named
        var base = run
        var segments: [Segment] = []
        var alignment: Int?
        var position: (x: Double, y: Double)?
        var origin: (x: Double, y: Double)?
        var fade: Double?
        var clip: Clip?
        var inverseClip = false
        var wrap: Int?
        var animated = false
        var karaoke: Karaoke?
        var karaokeCursor = 0.0, syllables = 0
        var placed = false
        var clipRect = (x1: 0.0, y1: 0.0, x2: script.playResX, y2: script.playResY)

        // how far along a \t is, eased
        func progress(_ start: Double?, _ end: Double?, _ accel: Double) -> Double {
            let t1 = start ?? 0
            let t2 = (end == nil || (start == 0 && end == 0)) ? duration : end!
            if now <= t1 { return 0 }
            if now >= t2 || t2 <= t1 { return 1 }
            return pow((now - t1) / (t2 - t1), accel > 0 ? accel : 1)
        }
        func mix(_ from: Double, _ to: Double, _ k: Double) -> Double { from + (to - from) * k }
        func mix(_ from: UInt8, _ to: UInt8, _ k: Double) -> UInt8 {
            UInt8(clamping: Int((Double(from) + (Double(to) - Double(from)) * k).rounded()))
        }
        func mix(_ from: ASSScript.Color, bgr: UInt32, _ k: Double) -> ASSScript.Color {
            var color = from
            color.red = mix(from.red, UInt8(bgr & 0xFF), k)
            color.green = mix(from.green, UInt8((bgr >> 8) & 0xFF), k)
            color.blue = mix(from.blue, UInt8((bgr >> 16) & 0xFF), k)
            return color
        }

        func apply(_ tag: Tag, _ k: Double, inTransform: Bool) {
            switch tag {
            case .weight(let value): if !inTransform { run.weight = value ?? base.weight }
            case .italic(let value): if !inTransform { run.italic = value ?? base.italic }
            case .underline(let value): if !inTransform { run.underline = value ?? base.underline }
            case .strikeOut(let value): if !inTransform { run.strikeOut = value ?? base.strikeOut }
            case .border(let value):
                run.borderX = mix(run.borderX, value ?? base.borderX, k)
                run.borderY = mix(run.borderY, value ?? base.borderY, k)
            case .borderX(let value): run.borderX = mix(run.borderX, value ?? base.borderX, k)
            case .borderY(let value): run.borderY = mix(run.borderY, value ?? base.borderY, k)
            case .shadow(let value):
                run.shadowX = mix(run.shadowX, value ?? base.shadowX, k)
                run.shadowY = mix(run.shadowY, value ?? base.shadowY, k)
            case .shadowX(let value): run.shadowX = mix(run.shadowX, value ?? base.shadowX, k)
            case .shadowY(let value): run.shadowY = mix(run.shadowY, value ?? base.shadowY, k)
            case .edgeBlur(let value): run.edgeBlur = mix(run.edgeBlur, value ?? 0, k)
            case .blur(let value): run.blur = mix(run.blur, value ?? 0, k)
            case .fontName(let value): if !inTransform { run.fontName = value ?? base.fontName }
            case .fontSize(let value): run.fontSize = mix(run.fontSize, value ?? base.fontSize, k)
            case .fontSizeStep(let step):
                if !inTransform { run.fontSize = max(run.fontSize * (1 + step / 10), 1) }
            case .scaleX(let value): run.scaleX = mix(run.scaleX, value ?? base.scaleX, k)
            case .scaleY(let value): run.scaleY = mix(run.scaleY, value ?? base.scaleY, k)
            case .spacing(let value): run.spacing = mix(run.spacing, value ?? base.spacing, k)
            case .rotateX(let value): run.rotateX = mix(run.rotateX, value ?? 0, k)
            case .rotateY(let value): run.rotateY = mix(run.rotateY, value ?? 0, k)
            case .rotateZ(let value): run.rotateZ = mix(run.rotateZ, value ?? base.rotateZ, k)
            case .shearX(let value): run.shearX = mix(run.shearX, value ?? 0, k)
            case .shearY(let value): run.shearY = mix(run.shearY, value ?? 0, k)
            case .color(let which, let value):
                func target(_ color: ASSScript.Color) -> UInt32 {
                    UInt32(color.red) | UInt32(color.green) << 8 | UInt32(color.blue) << 16
                }
                switch which {
                case 1: run.primary = mix(run.primary, bgr: value ?? target(base.primary), k)
                case 2: run.secondary = mix(run.secondary, bgr: value ?? target(base.secondary), k)
                case 3: run.outline = mix(run.outline, bgr: value ?? target(base.outline), k)
                default: run.back = mix(run.back, bgr: value ?? target(base.back), k)
                }
            case .alpha(let which, let value):
                if which == 0 || which == 1 { run.primary.alpha = mix(run.primary.alpha, value ?? base.primary.alpha, k) }
                if which == 0 || which == 2 { run.secondary.alpha = mix(run.secondary.alpha, value ?? base.secondary.alpha, k) }
                if which == 0 || which == 3 { run.outline.alpha = mix(run.outline.alpha, value ?? base.outline.alpha, k) }
                if which == 0 || which == 4 { run.back.alpha = mix(run.back.alpha, value ?? base.back.alpha, k) }
            case .alignment(let value):
                if !inTransform, alignment == nil { alignment = value }
            case .karaoke(let kind, let centiseconds):
                guard !inTransform else { break }
                karaoke = Karaoke(kind: kind, start: karaokeCursor / 100, duration: max(centiseconds, 0) / 100, syllable: syllables)
                syllables += 1
                karaokeCursor += max(centiseconds, 0)
                animated = true
            case .karaokeTime(let centiseconds):
                if !inTransform { karaokeCursor = centiseconds }
            case .wrap(let value): if !inTransform { wrap = value ?? script.wrapStyle }
            case .reset(let name):
                guard !inTransform else { break }
                base = RunStyle(name.flatMap { script.styleIfAny(named: $0) } ?? style)
                run = base
            case .position(let x, let y):
                if !inTransform, !placed { position = (x, y); placed = true }
            case .move(let x1, let y1, let x2, let y2, let t1, let t2):
                guard !inTransform, !placed else { break }
                placed = true
                animated = true
                var start = t1 ?? 0, end = t2 ?? duration
                if (t1 == nil && t2 == nil) || (start == 0 && end == 0) { start = 0; end = duration }
                if end < start { swap(&start, &end) }
                let k = now <= start ? 0 : now >= end ? 1 : (end > start ? (now - start) / (end - start) : 1)
                position = (mix(x1, x2, k), mix(y1, y2, k))
            case .origin(let x, let y):
                if !inTransform, origin == nil { origin = (x, y) }
            case .fade(let fadeIn, let fadeOut):
                guard !inTransform, fade == nil else { break }
                animated = true
                fade = complexFade(255, 0, 255, 0, fadeIn, duration - fadeOut, duration, at: now)
            case .fadeComplex(let a1, let a2, let a3, let t1, let t2, let t3, let t4):
                guard !inTransform, fade == nil else { break }
                animated = true
                fade = complexFade(a1, a2, a3, t1, t2, t3, t4, at: now)
            case .clipRect(let x1, let y1, let x2, let y2, let inverse):
                clipRect = (mix(clipRect.x1, x1, k), mix(clipRect.y1, y1, k), mix(clipRect.x2, x2, k), mix(clipRect.y2, y2, k))
                clip = .rect(x1: min(clipRect.x1, clipRect.x2), y1: min(clipRect.y1, clipRect.y2),
                             x2: max(clipRect.x1, clipRect.x2), y2: max(clipRect.y1, clipRect.y2))
                if !inTransform { inverseClip = inverse }
            case .clipDrawing(let scale, let commands, let inverse):
                guard !inTransform else { break }
                clip = .drawing(scale: scale, commands: commands)
                inverseClip = inverse
            case .drawing(let scale): if !inTransform { run.drawingScale = scale }
            case .baselineOffset(let offset): if !inTransform { run.baselineOffset = offset }
            case .transform(let start, let end, let accel, let tags):
                guard !inTransform else { break }
                animated = true
                let k = progress(start, end, accel)
                for inner in tags { apply(inner, k, inTransform: true) }
            }
        }

        // \q and \n first: whether a soft break breaks depends on the line's wrapping
        for item in items {
            if case .tags(let tags) = item {
                for tag in tags { if case .wrap(let value) = tag { wrap = value ?? script.wrapStyle } }
            }
        }
        let effect = ASSScript.effect(event.effect)
        // a banner runs on one row
        var wrapStyle = wrap ?? script.wrapStyle
        if case .banner = effect { wrapStyle = 2 }

        func append(_ text: String) {
            if var last = segments.last, last.style == run, last.karaoke == karaoke {
                last.text += text
                segments[segments.count - 1] = last
            } else {
                segments.append(Segment(text: text, style: run, karaoke: karaoke))
            }
        }
        for item in items {
            switch item {
            case .tags(let tags): for tag in tags { apply(tag, 1, inTransform: false) }
            case .text(let text): append(text)
            case .hardBreak: append("\n")
            case .softBreak: append(wrapStyle == 2 ? "\n" : " ")
            }
        }
        // a drawing's line breaks mean nothing
        segments = segments.map { segment in
            guard segment.isDrawing else { return segment }
            var segment = segment
            segment.text = segment.text.replacingOccurrences(of: "\n", with: " ")
            return segment
        }

        return Line(segments: segments, alignment: alignment ?? style.alignment, position: position, origin: origin,
                    fade: fade ?? 0, clip: clip, inverseClip: inverseClip, wrapStyle: wrapStyle, isAnimated: animated || effect != nil,
                    marginL: event.marginL ?? style.marginL, marginR: event.marginR ?? style.marginR,
                    marginV: event.marginV ?? style.marginV,
                    marginTop: event.marginT ?? event.marginV ?? style.marginT ?? style.marginV,
                    marginBottom: event.marginB ?? event.marginV ?? style.marginB ?? style.marginV,
                    effect: position == nil ? effect : nil)
    }

    /// `\fade(a1,a2,a3,t1,t2,t3,t4)` at `now` (milliseconds from the line's start): `a1` until
    /// `t1`, to `a2` by `t2`, held until `t3`, to `a3` by `t4`.
    static func complexFade(_ a1: Double, _ a2: Double, _ a3: Double, _ t1: Double, _ t2: Double, _ t3: Double, _ t4: Double,
                            at now: Double) -> Double {
        func between(_ from: Double, _ to: Double, _ start: Double, _ end: Double) -> Double {
            end > start ? from + (to - from) * min(max((now - start) / (end - start), 0), 1) : to
        }
        let value: Double
        if now < t1 { value = a1 } else if now < t2 { value = between(a1, a2, t1, t2) } else if now < t3 { value = a2 } else if now < t4 {
            value = between(a2, a3, t3, t4)
        } else { value = a3 }
        return min(max(value, 0), 255)
    }

    /// A colour's see-through-ness with the line's fade over it.
    static func faded(_ alpha: UInt8, by fade: Double) -> UInt8 {
        guard fade > 0 else { return alpha }
        let value = Double(alpha) + (255 - Double(alpha)) * fade / 255
        return UInt8(clamping: Int(value.rounded()))
    }
}
