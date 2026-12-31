import Foundation

/// Puts right what's lost when ASS subtitles are converted to WebVTT or SRT. Typeset signs (a
/// game's status window, a letter, a phone's screen) are many ASS lines at once, each with its
/// own spot, some of them vector drawings, some the same words again on another layer. The
/// conversion keeps the words and drops the spots, so all of it lands on the dialogue's: a pile
/// of lines over the whole picture, the drawings' commands ("m 0 0 l 75 0 75 6 0 6") among them.
///
/// So: drawings go, a line repeated over itself shows once, and where more lines are up than
/// fit, the signs share one small block along the top while the dialogue keeps its place.
nonisolated enum SubtitleTidying {
    static func tidied(_ cues: [WebVTT.Cue]) -> [WebVTT.Cue] {
        crowdsSorted(merged(cues.sorted { $0.start < $1.start }))
    }

    // MARK: Drawings

    /// A drawing: "m x y", then lines and curves, each with its points. No one says this.
    private static let drawing: NSRegularExpression? = {
        let number = #"-?\d+(?:\.\d+)?"#
        return try? NSRegularExpression(pattern: #"m(?:\s+"# + number + #"){2}(?:\s+"# + number + #")*(?:\s+(?:[mnlbsp](?:\s+"#
            + number + #")+|c(?![\p{L}'’])))+"#)
    }()

    /// The text without any vector drawing in it (its `\p1` tag lost, so its commands read as
    /// words). Words run on to a drawing ("0 6Title") are kept.
    static func withoutDrawings(_ text: String) -> String {
        guard mayHoldDrawing(text), let drawing else { return text }
        let whole = NSRange(text.startIndex..., in: text)
        guard drawing.firstMatch(in: text, range: whole) != nil else {
            // a lone "m 0 0": a drawing cut short
            let words = text.split(whereSeparator: \.isWhitespace)
            let isStub = words.count >= 3 && words[0] == "m" && words.dropFirst().allSatisfy { Double($0) != nil }
            return isStub ? "" : text
        }
        return drawing.stringByReplacingMatches(in: text, range: whole, withTemplate: "")
    }

    /// An "m" with a number after it: worth a closer look (almost no line is).
    private static func mayHoldDrawing(_ text: String) -> Bool {
        var afterM = false, spaced = false
        for byte in text.utf8 {
            switch byte {
            case UInt8(ascii: "m"): (afterM, spaced) = (true, false)
            case UInt8(ascii: " "), UInt8(ascii: "\n"), UInt8(ascii: "\t"): spaced = afterM
            case UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "-"):
                if afterM, spaced { return true }
                afterM = false
            default: afterM = false
            }
        }
        return false
    }

    // MARK: Repeats

    /// The same words in the same place, over each other (a sign's glow and its letters, on a
    /// layer each) or one right after the other (a moving sign, a line for each frame): one line,
    /// up for as long as any of them.
    private static func merged(_ cues: [WebVTT.Cue]) -> [WebVTT.Cue] {
        nonisolated struct Key: Hashable {
            let text: String, alignment: Int, position: SubtitleLook.Point?, across: Double?, margin: Double?
        }
        var kept: [WebVTT.Cue] = []
        kept.reserveCapacity(cues.count)
        var latest: [Key: Int] = [:]
        for cue in cues {
            let words = cue.text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            let key = Key(text: words, alignment: cue.look.alignment, position: cue.look.position,
                          across: cue.look.across, margin: cue.look.margin)
            if let index = latest[key], cue.start <= kept[index].end + 0.05 {
                if cue.end > kept[index].end {
                    kept[index] = WebVTT.Cue(start: kept[index].start, end: cue.end, text: kept[index].text, look: kept[index].look)
                }
            } else {
                latest[key] = kept.count
                kept.append(cue)
            }
        }
        return kept
    }

    // MARK: Crowds

    /// Lines handing over to each other may overlap by this much without counting as up together.
    private static let handover = 0.1

    /// Marks the signs of each crowd (see `SubtitleLook.isCrowded`): more lines up at once than
    /// the bottom of the picture has room for. A line keeps its mark for as long as it's up, so
    /// nothing changes place halfway through.
    private static func crowdsSorted(_ cues: [WebVTT.Cue]) -> [WebVTT.Cue] {
        // the most company each line has while it's up
        var isInCrowd = [Bool](repeating: false, count: cues.count)
        var isInScraps = [Bool](repeating: false, count: cues.count)
        var isPanelSign = [Bool](repeating: false, count: cues.count)
        // (lines the file puts in the same place: a sign that kept a spot of its own stays there)
        nonisolated struct Place: Hashable { let alignment: Int, across: Double?, margin: Double? }
        var company: [Place: [Int]] = [:]
        for (index, cue) in cues.enumerated() where cue.look.position == nil {
            let place = Place(alignment: cue.look.alignment, across: cue.look.across, margin: cue.look.margin)
            let up = company[place, default: []].filter { cues[$0].end - handover > cue.start } + [index]
            company[place] = up
            // a whole panel in one line (a skill list, a letter): a sign, whoever it's up with
            if isPanel(cue.text) { isPanelSign[index] = true }
            guard up.count >= 3 else { continue }
            let rows = up.reduce(0) { $0 + rowCount(cues[$1].text) }
            if up.count >= 4 || rows > 4 { for other in up { isInCrowd[other] = true } }
            // a word typeset letter by letter, or a song syllable by syllable: scraps of a line
            let scraps = up.filter { isScrap(cues[$0].text) }
            if scraps.count >= 4 { for other in scraps { isInScraps[other] = true } }
        }
        // labels that come and go together ("Currency", "Gold", "Silver"): one window's signs,
        // though there are only two or three of them
        nonisolated struct Window: Hashable { let place: Place, start: Double, end: Double }
        var windows: [Window: [Int]] = [:]
        for (index, cue) in cues.enumerated() where cue.look.position == nil && isLabel(cue) {
            let place = Place(alignment: cue.look.alignment, across: cue.look.across, margin: cue.look.margin)
            windows[Window(place: place, start: cue.start, end: cue.end), default: []].append(index)
        }
        for labels in windows.values where labels.count >= 2 { for index in labels { isInCrowd[index] = true } }
        guard isInCrowd.contains(true) || isPanelSign.contains(true) else { return cues }

        // who shares whose times: a window's signs come and go together, speech keeps its own
        nonisolated struct Moment: Hashable { let tenths: Int }
        func moment(_ time: Double) -> Moment { Moment(tenths: Int((time * 10).rounded())) }
        var starting: [Moment: Int] = [:], ending: [Moment: Int] = [:]
        for index in cues.indices where isInCrowd[index] {
            starting[moment(cues[index].start), default: 0] += 1
            ending[moment(cues[index].end), default: 0] += 1
        }

        // the likeliest speech first, two at once at the most; the rest are signs
        let likely = cues.indices.filter { isInCrowd[$0] && !isInScraps[$0] && !isPanelSign[$0] }.compactMap { index -> (index: Int, score: Int)? in
            let cue = cues[index]
            let shared = [starting[moment(cue.start), default: 0], ending[moment(cue.end), default: 0]].filter { $0 > 1 }.count
            let score = speechScore(cue) + [1, -1, -2][shared]
            return score >= 2 ? (index, score) : nil
        }.sorted { ($1.score, $0.index) < ($0.score, $1.index) }
        var speech: [Int] = []
        for candidate in likely {
            let cue = cues[candidate.index]
            let others = speech.filter { cues[$0].start < cue.end - handover && cues[$0].end - handover > cue.start }
            let rows = others.reduce(rowCount(cue.text)) { $0 + rowCount(cues[$1].text) }
            if others.isEmpty || (others.count == 1 && candidate.score >= 3 && rows <= 4) { speech.append(candidate.index) }
        }

        let spoken = Set(speech)
        return cues.enumerated().compactMap { index, cue in
            if isInScraps[index] { return nil }
            guard isInCrowd[index] || isPanelSign[index], !spoken.contains(index) else { return cue }
            var cue = cue
            cue.look.isCrowded = true
            return cue
        }
    }

    /// The rows a line takes along the bottom of the picture.
    private static func rowCount(_ text: String) -> Int {
        text.split(separator: "\n").reduce(0) { $0 + 1 + $1.count / 48 }
    }

    /// More rows than anyone's line has: speech is one or two, three at a stretch.
    private static func isPanel(_ text: String) -> Bool { text.split(separator: "\n").count >= 5 }

    /// A word or a few that no one's saying.
    private static func isLabel(_ cue: WebVTT.Cue) -> Bool {
        cue.text.count <= 32 && cue.text.split(whereSeparator: \.isWhitespace).count <= 4 && speechScore(cue) <= 1 && !cue.text.contains("♪")
    }

    private static func isScrap(_ text: String) -> Bool {
        text.count <= 3 && !text.contains(where: \.isWhitespace)
    }

    /// How much a line in a crowd reads like someone talking.
    private static func speechScore(_ cue: WebVTT.Cue) -> Int {
        let text = cue.text.trimmingCharacters(in: .whitespacesAndNewlines)
        var score = 0
        let closing: Set<Character> = ["\"", "”", "’", "'", ")", "]", "♪", "»"]
        if let last = text.reversed().first(where: { !closing.contains($0) }), ".?!…,—–-~".contains(last) { score += 2 }
        if let last = text.reversed().first(where: { !closing.contains($0) }), "?!".contains(last) { score += 1 }
        let words = text.lowercased().replacingOccurrences(of: "’", with: "'").split { !$0.isLetter && $0 != "'" }
        if words.count >= 3 { score += 1 }
        // "I", "you", "don't": people talk like that, and windows and notices hardly ever do
        if words.contains(where: { spoken.contains(String($0)) || $0.hasSuffix("n't") || $0.hasSuffix("'re") || $0.hasSuffix("'ve")
            || $0.hasSuffix("'ll") || $0.hasSuffix("'m") }) { score += 1 }
        if let first = text.first, bullets.contains(first) { score -= 3 }
        if text.split(separator: "\n").count >= 3 { score -= 2 } // a notice; speech is a row or two
        if cue.end - cue.start > 8 || cue.end - cue.start < 0.4 { score -= 2 }
        let digits = text.filter(\.isNumber).count
        if digits * 3 >= text.count { score -= 2 }
        return score
    }

    private static let spoken: Set<String> = ["i", "me", "my", "you", "your", "we", "us", "our", "gotta", "gonna", "wanna", "hey", "oh", "huh"]
    private static let bullets: Set<Character> = ["*", "※", "•", "■", "□", "◆", "◇", "●", "・"]

    // MARK: Showing

    /// The lines up now, a crowd's signs gathered into one: "Class · Runesmith · Rank · Mythic".
    static func gathered(_ cues: [WebVTT.Cue]) -> [WebVTT.Cue] {
        let signs = cues.filter(\.look.isCrowded)
        guard let first = signs.first else { return cues }
        var look = SubtitleLook.standard
        look.isCrowded = true
        look.alignment = 8
        let block = WebVTT.Cue(start: signs.map(\.start).min() ?? first.start, end: signs.map(\.end).max() ?? first.end,
                               text: blockText(signs), look: look)
        return [block] + cues.filter { !$0.look.isCrowded }
    }

    /// Three or four lines of the block: past it, the windows that have been up longest give way.
    static let blockLimit = 270

    /// Each window (the signs that came up together) on a row of its own, its signs in order.
    private static func blockText(_ signs: [WebVTT.Cue]) -> String {
        var seen = Set<String>()
        var windows: [(start: Double, items: [String])] = []
        for sign in signs {
            var parts = items(of: sign.text)
            guard !parts.isEmpty, seen.insert(parts.joined(separator: "\n")).inserted else { continue }
            guard let last = windows.indices.last, abs(windows[last].start - sign.start) < 0.05 else {
                windows.append((sign.start, parts))
                continue
            }
            // the rest of a sentence typeset on several lines
            if parts[0].first?.isLowercase == true, let sentence = windows[last].items.popLast() {
                parts[0] = sentence + " " + parts[0]
            }
            windows[last].items += parts
        }

        // the newest windows that fit, whole; the newest one alone as far as it fits
        var kept: [[String]] = []
        var room = blockLimit
        for window in windows.reversed() {
            var items = window.items
            if kept.isEmpty { while items.count > 1, length(items) > room { items.removeLast() } }
            guard kept.isEmpty || length(items) <= room else { break }
            kept.insert(items, at: 0)
            room -= length(items)
        }

        var text = ""
        for (index, items) in kept.enumerated() {
            // signs that came up one by one run on; windows of several start a row
            if index > 0 { text += items.count > 1 || kept[index - 1].count > 1 ? "\n" : " · " }
            // a short sign stays in one piece when the block wraps
            text += items.map { $0.count <= 24 ? $0.replacingOccurrences(of: " ", with: "\u{00A0}") : $0 }.joined(separator: " · ")
        }
        return text
    }

    /// What one sign says, thing by thing: a panel's rows and columns, a list's points; a
    /// sentence over several rows is one thing.
    private static func items(of text: String) -> [String] {
        let rows = text.split(separator: "\n")
        var items: [String] = []
        for row in rows {
            // columns are held apart by a run of spaces
            let columns = row.replacingOccurrences(of: "\t", with: "   ").replacingOccurrences(of: "\u{00A0}", with: " ").components(separatedBy: "   ")
            for (index, column) in columns.enumerated() {
                let words = column.split(separator: " ").joined(separator: " ")
                let isPoint = words.first.map(bullets.contains) ?? false
                let part = String(words.drop { bullets.contains($0) || $0 == " " })
                guard !part.isEmpty else { continue }
                let goesOn = part.first?.isLowercase == true
                let isApart = isPoint || (!goesOn && (index > 0 || rows.count >= 4 || items.last?.last.map { $0.isNumber || "])%".contains($0) } == true))
                if !isApart, let sentence = items.popLast() { items.append(sentence + " " + part) } else { items.append(part) }
            }
        }
        return items
    }

    private static func length(_ items: [String]) -> Int { items.reduce(0) { $0 + $1.count + 3 } }
}
