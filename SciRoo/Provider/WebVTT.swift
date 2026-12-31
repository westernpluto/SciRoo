import Foundation

/// WebVTT parser for the external subtitle tracks the embed player lists.
/// AVPlayer can't attach a side-loaded .vtt to an HLS stream, so the player draws cues itself.
nonisolated enum WebVTT {
    nonisolated struct Cue: Hashable, Sendable {
        let start: Double
        let end: Double
        let text: String
        /// How it's placed and drawn: an ASS line's style; the standard look for WebVTT and SRT.
        var look: SubtitleLook = .standard
    }

    /// One pass over the lines: a cue is its timing line and the text lines after it, up to a
    /// blank line; lines before the timing (cue ids, headers) are skipped.
    static func parse(_ source: String) -> [Cue] {
        var cues: [Cue] = []
        var timing: (start: Double, end: Double)?
        var placement = SubtitleLook.standard
        var skipping = false // a block whose timing line didn't parse
        var text: [String] = []

        func finish() {
            if let timing, !text.isEmpty, let cue = cue(text, start: timing.start, end: timing.end, look: placement) {
                cues.append(cue)
            }
            timing = nil
            placement = .standard
            skipping = false
            text.removeAll(keepingCapacity: true)
        }

        for line in lines(of: source) {
            if line.isEmpty {
                finish()
            } else if skipping {
                continue
            } else if timing == nil {
                guard line.contains("-->") else { continue }
                if let parsed = timingRange(line) {
                    timing = parsed
                    placement = settings(line)
                } else {
                    skipping = true
                }
            } else if line.contains("-->"), let next = timingRange(line) {
                // the blank line between two cues is missing: the next one starts here (the
                // number over an SRT cue's times isn't something said)
                if text.count > 1, let number = text.last, number.allSatisfy(\.isNumber) { text.removeLast() }
                finish()
                timing = next
                placement = settings(line)
            } else {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if !trimmed.isEmpty { text.append(trimmed) }
            }
        }
        finish()
        return SubtitleTidying.tidied(cues)
    }

    /// A cue's lines, their markup kept: italics, bold and underline (`<i>`, `<b>`, `<u>`),
    /// WebVTT's colours (`<c.yellow>`) and SRT's (`<font color="#ffff00">`); voices, classes and timestamps dropped; entities decoded.
    /// ASS override tags left in by a conversion (`{\an8}`, `{\i1}…{\i0}`, `{\c&H00FFFF&}`)
    /// are applied the way a player of SRT applies them, never shown: the line's place, its
    /// italics, bold, underline, strikeout and colour; the rest (`\pos`, `\fs`…, which need the
    /// original script's canvas) are dropped, and so are vector drawings, tagged (`\p1`) or not.
    static func cue(_ lines: [String], start: Double, end: Double, look base: SubtitleLook) -> Cue? {
        var spans: [SubtitleLook.Span] = []
        var italic = 0, bold = 0, underline = 0
        var colors: [SubtitleLook.Color?] = []
        // set by override tags: on or off whatever the markup says, until reset
        var tagItalic: Bool?, tagBold: Bool?, tagUnderline: Bool?, tagStrikeout = false
        var tagColor: SubtitleLook.Color?
        var alignment: Int?
        var drawing = false
        var buffer = ""

        func flush() {
            guard !drawing else {
                buffer = ""
                return
            }
            guard !buffer.isEmpty else { return }
            spans.append(SubtitleLook.Span(text: buffer.htmlDecoded, italic: tagItalic ?? (italic > 0), bold: tagBold ?? (bold > 0),
                                           underline: tagUnderline ?? (underline > 0), strikeout: tagStrikeout,
                                           color: tagColor ?? colors.last ?? nil))
            buffer = ""
        }

        /// One override tag, without its backslash.
        func override(_ tag: String) {
            func flag(_ name: String) -> Bool? {
                guard tag.hasPrefix(name) else { return nil }
                let value = tag.dropFirst(name.count)
                guard value.allSatisfy(\.isNumber) else { return nil }
                return (Int(value) ?? 0) != 0
            }
            if tag.hasPrefix("an"), let value = Int(tag.dropFirst(2)), (1...9).contains(value) {
                if alignment == nil { alignment = value } // the first one counts, as in ASS
            } else if tag.hasPrefix("a"), !tag.hasPrefix("alpha"), let value = Int(tag.dropFirst(1)) {
                if alignment == nil { alignment = ASS.numpad(fromLegacy: value) }
            } else if let on = flag("i") {
                tagItalic = on
            } else if tag.hasPrefix("b"), let value = Int(tag.dropFirst(1)) {
                tagBold = value == 1 || value >= 600
            } else if let on = flag("u") {
                tagUnderline = on
            } else if let on = flag("s") {
                tagStrikeout = on
            } else if tag == "c" || tag == "1c" {
                tagColor = nil
            } else if tag.hasPrefix("1c") || (tag.hasPrefix("c") && !tag.hasPrefix("clip")),
                      var color = ASS.color(String(tag.drop(while: { $0 != "&" && $0 != "H" }))) {
                color.alpha = 1
                tagColor = color
            } else if tag.hasPrefix("p"), let scale = Int(tag.dropFirst(1)) {
                drawing = scale > 0
            } else if tag == "r" {
                (tagItalic, tagBold, tagUnderline, tagStrikeout, tagColor) = (nil, nil, nil, false, nil)
            }
        }

        let lines = SubtitleTidying.withoutDrawings(lines.joined(separator: "\n")).split(separator: "\n")
        for (index, line) in lines.enumerated() {
            if index > 0 { buffer += "\n" }
            var rest = line
            while let open = rest.firstIndex(where: { $0 == "<" || $0 == "{" }) {
                buffer += rest[..<open]
                let isBlock = rest[open] == "{"
                guard let close = rest[open...].firstIndex(of: isBlock ? "}" : ">") else {
                    buffer += rest[open...]
                    rest = ""
                    break
                }
                let inside = rest[rest.index(after: open)..<close]
                if isBlock {
                    let block = inside.trimmingCharacters(in: .whitespaces)
                    guard block.isEmpty || block.hasPrefix("\\") else {
                        // braces around words are the words' own
                        buffer += rest[open...close]
                        rest = rest[rest.index(after: close)...]
                        continue
                    }
                    flush()
                    for tag in block.split(separator: "\\") {
                        override(tag.trimmingCharacters(in: .whitespaces))
                    }
                    rest = rest[rest.index(after: close)...]
                    continue
                }
                let tag = inside.trimmingCharacters(in: .whitespaces)
                rest = rest[rest.index(after: close)...]
                let closing = tag.hasPrefix("/")
                let name = (closing ? tag.dropFirst() : Substring(tag)).prefix { $0.isLetter }.lowercased()
                guard ["i", "b", "u", "c", "font"].contains(name) else { continue } // <v Speaker>, <00:01.000>, <ruby>…
                flush()
                let change = closing ? -1 : 1
                switch name {
                case "i": italic = max(0, italic + change)
                case "b": bold = max(0, bold + change)
                case "u": underline = max(0, underline + change)
                default:
                    if closing {
                        if !colors.isEmpty { colors.removeLast() }
                    } else if name == "font" {
                        colors.append(fontColor(tag))
                    } else {
                        colors.append(tag.split(separator: ".").dropFirst().lazy.compactMap { namedColors[String($0)] }.first)
                    }
                }
            }
            buffer += rest
        }
        flush()

        // ASS's line breaks, where a conversion left them
        spans = spans.map { span in
            var span = span
            span.text = span.text.replacingOccurrences(of: "\\N", with: "\n").replacingOccurrences(of: "\\n", with: "\n")
                .replacingOccurrences(of: "\\h", with: "\u{00A0}")
            return span
        }
        let text = spans.map(\.text).joined().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        var look = base
        if let alignment, alignment != look.alignment {
            // its own place: a WebVTT position for another corner doesn't apply
            look.alignment = alignment
            look.across = nil
            look.margin = nil
        }
        let first = spans[0]
        if spans.allSatisfy({ $0.italic == first.italic && $0.bold == first.bold && $0.underline == first.underline
                && $0.strikeout == first.strikeout && $0.color == first.color }) {
            look.italic = first.italic
            look.bold = first.bold
            look.underline = first.underline
            look.strikeout = first.strikeout
            if let color = first.color { look.color = color }
        } else {
            look.spans = ASS.trimmed(spans)
        }
        return Cue(start: start, end: end, text: text, look: look)
    }

    /// WebVTT's colour classes.
    static let namedColors: [String: SubtitleLook.Color] = [
        "white": .white, "black": .black,
        "red": .init(red: 1, green: 0, blue: 0), "lime": .init(red: 0, green: 1, blue: 0),
        "blue": .init(red: 0, green: 0, blue: 1), "yellow": .init(red: 1, green: 1, blue: 0),
        "cyan": .init(red: 0, green: 1, blue: 1), "magenta": .init(red: 1, green: 0, blue: 1),
    ]

    /// The colour of SRT's `<font color="#ffff00">` (or a colour by name).
    private static func fontColor(_ tag: String) -> SubtitleLook.Color? {
        guard let key = tag.range(of: "color", options: .caseInsensitive) else { return nil }
        let value = tag[key.upperBound...].drop { " =\"'".contains($0) }.prefix { !" \"'>".contains($0) }.lowercased()
        if let named = namedColors[value] { return named }
        let hex = value.drop { $0 == "#" }
        guard hex.count == 6, let rgb = UInt32(hex, radix: 16) else { return nil }
        return .init(red: Double(rgb >> 16 & 0xFF) / 255, green: Double(rgb >> 8 & 0xFF) / 255, blue: Double(rgb & 0xFF) / 255)
    }

    /// A cue's settings after its timing (`line:10%`, `line:0`, `position:20%`, `align:start`):
    /// where it goes. A line number counts from the top (0 the first line) or, negative, from
    /// the bottom (-1 the last); a percentage is how far down the picture its box starts.
    static func settings(_ timingLine: String) -> SubtitleLook {
        var look = SubtitleLook.standard
        guard let arrow = timingLine.range(of: "-->") else { return look }
        let after = timingLine[arrow.upperBound...].split(separator: " ", omittingEmptySubsequences: true).dropFirst()
        var values: [String: String] = [:]
        for setting in after {
            let parts = setting.split(separator: ":", maxSplits: 1)
            if parts.count == 2 { values[parts[0].lowercased()] = String(parts[1]) }
        }
        guard !values.isEmpty else { return look }
        var column = 1 // centre
        switch values["align"]?.lowercased() {
        case "start", "left": column = 0
        case "end", "right": column = 2
        default: break
        }
        var row = 0 // bottom
        let lineHeight = 0.065
        let lineParts = values["line"]?.split(separator: ",") ?? []
        if let line = lineParts.first {
            if line.hasSuffix("%"), let percent = Double(line.dropLast()) {
                let fraction = min(max(percent / 100, 0), 1)
                if fraction < 0.5 {
                    row = 2
                    look.margin = fraction
                } else {
                    // the line's top is there, unless the cue says its bottom is (`line:90%,end`)
                    look.margin = max(0, 1 - fraction - (lineParts.last == "end" ? 0 : lineHeight))
                }
            } else if let number = Int(line) {
                if number >= 0 {
                    row = 2
                    look.margin = Double(number) * lineHeight
                } else {
                    look.margin = Double(-number - 1) * lineHeight + 0.05
                }
            }
        }
        look.alignment = row * 3 + column + 1
        if let position = values["position"]?.split(separator: ",").first, position.hasSuffix("%"),
           let percent = Double(position.dropLast()) {
            // the box's anchor across, at that spot; down where its line puts it. Half way across
            // and centred is where a line goes anyway
            if percent != 50 || column != 1 { look.across = min(max(percent / 100, 0), 1) }
        }
        return look
    }

    /// The lines, with `\r\n`, `\r` and `\n` all ending one, and any byte-order mark dropped.
    private static func lines(of source: String) -> [String] {
        var lines: [String] = []
        var current: [UInt8] = []
        var previousWasCR = false
        let bom: [UInt8] = [0xEF, 0xBB, 0xBF]
        let bytes = Array(source.utf8)
        var index = 0
        while index < bytes.count {
            let byte = bytes[index]
            if byte == 0xEF, index + 2 < bytes.count, bytes[(index)...(index + 2)].elementsEqual(bom) {
                index += 3
                continue
            }
            if byte == 0x0A {
                if !previousWasCR { lines.append(String(decoding: current, as: UTF8.self)); current.removeAll(keepingCapacity: true) }
                previousWasCR = false
            } else if byte == 0x0D {
                lines.append(String(decoding: current, as: UTF8.self))
                current.removeAll(keepingCapacity: true)
                previousWasCR = true
            } else {
                current.append(byte)
                previousWasCR = false
            }
            index += 1
        }
        if !current.isEmpty { lines.append(String(decoding: current, as: UTF8.self)) }
        return lines
    }

    /// `00:01:02.500 --> 00:01:04.000 align:start` → (62.5, 64); nil unless it runs forwards.
    private static func timingRange(_ line: String) -> (start: Double, end: Double)? {
        let parts = line.components(separatedBy: "-->")
        guard parts.count == 2,
              let start = timestamp(parts[0]),
              let end = timestamp(String(parts[1].drop(while: \.isWhitespace).prefix(while: { $0 != " " }))),
              end > start
        else { return nil }
        return (start, end)
    }

    /// `hh:mm:ss.ttt` or `mm:ss.ttt` (a comma is accepted as the decimal separator, as in SRT).
    static func timestamp(_ raw: String) -> Double? {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        let parts = trimmed.split(separator: ":")
        guard (2...3).contains(parts.count) else { return nil }
        var seconds = 0.0
        for part in parts {
            let value = part.contains(",") ? Double(part.replacingOccurrences(of: ",", with: ".")) : Double(part)
            guard let value else { return nil }
            seconds = seconds * 60 + value
        }
        return seconds
    }

    /// Every cue visible at `time` (cues are sorted by start), drawn in order: by layer, then
    /// by start; a crowd's signs as one (see `SubtitleTidying`).
    static func active(at time: Double, in cues: [Cue]) -> [Cue] {
        var low = 0, high = cues.count
        while low < high {
            let mid = (low + high) / 2
            if cues[mid].start <= time { low = mid + 1 } else { high = mid }
        }
        var active: [Cue] = []
        var index = low - 1
        // a sign can stay up a while, but not minutes: stop looking well before that
        while index >= 0, time - cues[index].start < 120 {
            if cues[index].end > time { active.append(cues[index]) }
            index -= 1
        }
        return SubtitleTidying.gathered(active.reversed().sorted { ($0.look.layer, $0.start) < ($1.look.layer, $1.start) })
    }

    /// Text of every cue visible at `time` (cues are sorted by start).
    static func text(at time: Double, in cues: [Cue]) -> String? {
        // Binary search for the first cue starting after `time`, then look back.
        var low = 0, high = cues.count
        while low < high {
            let mid = (low + high) / 2
            if cues[mid].start <= time { low = mid + 1 } else { high = mid }
        }
        var active: [String] = []
        var index = low - 1
        // Cues rarely last longer than ~10 s; stop scanning once we're well past that.
        while index >= 0, time - cues[index].start < 30 {
            if cues[index].end > time { active.append(cues[index].text) }
            index -= 1
        }
        return active.isEmpty ? nil : active.reversed().joined(separator: "\n")
    }

    @concurrent
    static func load(_ url: URL, referer: String?) async throws -> [Cue] {
        // a downloaded episode's subtitles are a file next to it
        if url.isFileURL { return parse(try String(contentsOf: url, encoding: .utf8)) }
        let (body, status, _) = try await SafariHTTPClient.shared.fetch(url, referer: referer, accept: "text/vtt,*/*;q=0.8")
        guard (200..<300).contains(status) else { throw ProviderError.http(status) }
        return parse(body)
    }
}
