import CoreGraphics
import CoreText
import Foundation

/// An ASS line's stretches set as type: shaped by CoreText (ligatures, kerning, right-to-left
/// text, fallback fonts for characters a font lacks), stretched and spaced as each stretch
/// says, wrapped as ASS wraps (evenly with the top line wider, at the end of the line, not at
/// all, or evenly with the bottom line wider), and turned into outlines: each run of glyphs
/// (and each drawing) as one path, in canvas units, x from the run's start and y down from its
/// line's baseline.
nonisolated enum ASSTypesetter {
    /// One run of a stretch's glyphs, or a drawing, on a row.
    nonisolated struct Piece: @unchecked Sendable {
        /// Which of the line's stretches it's in.
        let segment: Int
        /// Where it starts along its row.
        var x: CGFloat
        let width: CGFloat
        /// Its outline (underline and strikeout included).
        let path: CGPath
        /// A stroke this wide makes it bold (the family has no bold face); 0: none.
        let embolden: CGFloat
        /// Its stretch's height above and below the baseline.
        let ascent: CGFloat, descent: CGFloat
        /// Glyphs with no outline (colour emoji), drawn as the pictures they are.
        var colorGlyphs: [ColorGlyph] = []
        /// Right-to-left text (a karaoke sweep crosses it from the right).
        var rightToLeft = false
    }

    /// A glyph with no outline to draw (a colour emoji): where its origin is in its run's
    /// space, and how it's stretched.
    nonisolated struct ColorGlyph: @unchecked Sendable {
        let font: CTFont
        let glyph: CGGlyph
        let position: CGPoint
        let scaleX: CGFloat, scaleY: CGFloat
    }

    nonisolated struct Row: Sendable {
        var pieces: [Piece]
        var width: CGFloat
        var ascent: CGFloat, descent: CGFloat
        var height: CGFloat { ascent + descent }
    }

    nonisolated struct Block: Sendable {
        var rows: [Row]
        var width: CGFloat
        var height: CGFloat
    }

    private static let segmentKey = NSAttributedString.Key("SciRooASSSegment")
    private static let fontKey = NSAttributedString.Key(kCTFontAttributeName as String)
    private static let ligatureKey = NSAttributedString.Key(kCTLigatureAttributeName as String)
    private static let kernKey = NSAttributedString.Key(kCTKernAttributeName as String)
    /// In an `@` font, characters from here on stand upright (turned against the line), as
    /// VSFilter's vertical fonts set them.
    static let verticalFrom: unichar = 0x02F1
    /// VSFilter's slant for an italic made by hand.
    static let slant: CGFloat = 0.2126

    /// The line's stretches set in rows no wider than `wrapWidth` (as `wrapStyle` wraps),
    /// letters stretched across by `stretch` beyond what they ask, kerned only if `kerning`.
    static func layout(_ segments: [ASSTags.Segment], fonts: ASSFontLibrary, wrapWidth: CGFloat, wrapStyle: Int,
                       stretch: CGFloat = 1, kerning: Bool = false) -> Block {
        var rows: [Row] = []
        for paragraph in paragraphs(segments) {
            rows += setParagraph(paragraph.items, fallback: paragraph.fallback, segments: segments, fonts: fonts,
                                 wrapWidth: wrapWidth, wrapStyle: wrapStyle, stretch: stretch, kerning: kerning)
        }
        // trailing empty rows (a line ending in \N) still take their height, as in VSFilter
        let width = rows.map(\.width).max() ?? 0
        let height = rows.reduce(0) { $0 + $1.height }
        return Block(rows: rows, width: width, height: height)
    }

    // MARK: Paragraphs

    private struct Item {
        let segment: Int
        /// Text, or nil for a drawing.
        let text: String?
    }

    /// The line split at its hard breaks: each paragraph's stretches (and the stretch an empty
    /// one takes its height from).
    private static func paragraphs(_ segments: [ASSTags.Segment]) -> [(items: [Item], fallback: Int)] {
        var paragraphs: [(items: [Item], fallback: Int)] = []
        var current: [Item] = []
        var last = 0
        for (index, segment) in segments.enumerated() {
            last = index
            if segment.isDrawing {
                current.append(Item(segment: index, text: nil))
                continue
            }
            let parts = segment.text.split(separator: "\n", omittingEmptySubsequences: false)
            for (number, part) in parts.enumerated() {
                if number > 0 {
                    paragraphs.append((current, index))
                    current = []
                }
                if !part.isEmpty { current.append(Item(segment: index, text: String(part))) }
            }
        }
        paragraphs.append((current, last))
        return paragraphs
    }

    private struct Metrics {
        let face: ASSFontLibrary.Face
        let font: CTFont
        let scaleX: CGFloat, scaleY: CGFloat
        /// A drawing's scale across: its coordinates are the canvas's, not stretched as letters are.
        let drawingScaleX: CGFloat
        let spacing: CGFloat
        let size: CGFloat
        let underline: Bool, strikeOut: Bool
        /// An `@` font: CJK characters stand upright against the line.
        let vertical: Bool
        /// A drawing's `\pbo`.
        let baselineOffset: CGFloat
        var ascent: CGFloat { face.ascent * size * scaleY }
        var descent: CGFloat { face.descent * size * scaleY }
    }

    private static func metrics(_ style: ASSTags.RunStyle, fonts: ASSFontLibrary, stretch: CGFloat) -> Metrics {
        let face = fonts.face(named: style.fontName, weight: style.weight, italic: style.italic)
        let size = CGFloat(max(style.fontSize, 0.1))
        let vertical = style.fontName.trimmingCharacters(in: .whitespaces).hasPrefix("@")
        var font = fonts.font(face, size: size * face.emPerSize)
        if vertical {
            // the font's vertical alternates (its 'vert' feature), as vertical fonts are shaped
            let feature: [String: Any] = [kCTFontOpenTypeFeatureTag as String: "vert", kCTFontOpenTypeFeatureValue as String: 1]
            let descriptor = CTFontDescriptorCreateWithAttributes([kCTFontFeatureSettingsAttribute as String: [feature]] as CFDictionary)
            font = CTFontCreateCopyWithAttributes(font, 0, nil, descriptor)
        }
        return Metrics(face: face, font: font,
                       scaleX: CGFloat(style.scaleX) * stretch, scaleY: CGFloat(style.scaleY),
                       drawingScaleX: CGFloat(style.scaleX),
                       // canvas units, widened with the letters (`\fscx`), as VSFilter spaces them
                       spacing: CGFloat(style.spacing * style.scaleX), size: size, underline: style.underline, strikeOut: style.strikeOut,
                       vertical: vertical,
                       baselineOffset: CGFloat(style.baselineOffset))
    }

    // MARK: Setting a paragraph

    private static func setParagraph(_ items: [Item], fallback: Int, segments: [ASSTags.Segment], fonts: ASSFontLibrary,
                                     wrapWidth: CGFloat, wrapStyle: Int, stretch: CGFloat, kerning: Bool) -> [Row] {
        var metricsCache: [Int: Metrics] = [:]
        func metricsFor(_ segment: Int) -> Metrics {
            if let found = metricsCache[segment] { return found }
            let found = metrics(segments[segment].style, fonts: fonts, stretch: stretch)
            metricsCache[segment] = found
            return found
        }
        guard !items.isEmpty else {
            let metrics = metricsFor(fallback)
            return [Row(pieces: [], width: 0, ascent: metrics.ascent, descent: metrics.descent)]
        }

        // the paragraph as one string (a drawing as one placeholder character)
        let string = NSMutableAttributedString()
        var ranges: [NSRange] = []
        var drawings: [Int: (elements: [ASSDrawing.Element], bounds: CGRect)] = [:]
        for (index, item) in items.enumerated() {
            let start = string.length
            if let text = item.text {
                let metrics = metricsFor(item.segment)
                var attributes: [NSAttributedString.Key: Any] = [fontKey: metrics.font, segmentKey: NSNumber(value: item.segment)]
                if metrics.spacing != 0 { attributes[ligatureKey] = NSNumber(value: 0) }
                // VSFilter doesn't kern unless the script asks
                if !kerning { attributes[kernKey] = NSNumber(value: 0) }
                string.append(NSAttributedString(string: text, attributes: attributes))
            } else {
                string.append(NSAttributedString(string: "\u{FFFC}", attributes: [segmentKey: NSNumber(value: item.segment)]))
                let style = segments[item.segment].style
                let elements = ASSDrawing.elements(segments[item.segment].text, scale: style.drawingScale)
                let box = ASSDrawing.bounds(elements).map { CGRect(x: $0.minX, y: $0.minY, width: $0.maxX - $0.minX, height: $0.maxY - $0.minY) } ?? .zero
                drawings[index] = (elements, box)
            }
            ranges.append(NSRange(location: start, length: string.length - start))
        }

        // each character's share of the width, from the whole paragraph shaped at once
        let length = string.length
        let characters = (string.string as NSString)
        var advances = [CGFloat](repeating: 0, count: length)
        let measured = CTLineCreateWithAttributedString(string as CFAttributedString)
        for run in (CTLineGetGlyphRuns(measured) as? [CTRun]) ?? [] {
            let attributes = CTRunGetAttributes(run) as NSDictionary
            guard let segment = (attributes[segmentKey.rawValue] as? NSNumber)?.intValue, !segments[segment].isDrawing else { continue }
            let metrics = metricsFor(segment)
            let count = CTRunGetGlyphCount(run)
            guard count > 0 else { continue }
            var glyphAdvances = [CGSize](repeating: .zero, count: count)
            var indices = [CFIndex](repeating: 0, count: count)
            CTRunGetAdvances(run, CFRange(location: 0, length: 0), &glyphAdvances)
            CTRunGetStringIndices(run, CFRange(location: 0, length: 0), &indices)
            let runFont = attributes[fontKey.rawValue].map { $0 as! CTFont } ?? metrics.font
            var glyphs = [CGGlyph](repeating: 0, count: count)
            CTRunGetGlyphs(run, CFRange(location: 0, length: 0), &glyphs)
            for glyph in 0..<count where indices[glyph] < length {
                var width = glyphAdvances[glyph].width
                if metrics.vertical, characters.character(at: indices[glyph]) >= verticalFrom {
                    width = verticalAdvance(runFont, glyphs[glyph])
                }
                advances[indices[glyph]] += width * metrics.scaleX + metrics.spacing
            }
        }
        for (index, drawing) in drawings {
            let metrics = metricsFor(items[index].segment)
            advances[ranges[index].location] = drawing.bounds.width * metrics.drawingScaleX
        }

        // where it may break (see ASSWrapping)
        let units = Array(string.string.utf16)
        func unit(_ index: Int) -> unichar { units[index] }
        func breaksAfter(_ index: Int) -> Bool { ASSWrapping.breaks(after: index, in: units) }
        var chunks: [(start: Int, end: Int, width: CGFloat, trailing: CGFloat)] = []
        var start = 0
        for index in 0..<length where breaksAfter(index) || index == length - 1 {
            let end = index + 1
            let width = advances[start..<end].reduce(0, +)
            var trailing: CGFloat = 0
            var probe = end - 1
            while probe >= start, unit(probe) == 0x20 || unit(probe) == 0x3000 {
                trailing += advances[probe]
                probe -= 1
            }
            chunks.append((start, end, width, trailing))
            start = end
        }
        guard !chunks.isEmpty else { return [] }

        let lines = ASSWrapping.rows(chunks.map { (width: Double($0.width), trailing: Double($0.trailing)) }, width: Double(wrapWidth), style: wrapStyle)
        var rows: [Row] = []
        for line in lines {
            var from = chunks[line.lowerBound].start
            var to = chunks[line.upperBound - 1].end
            // spaces at a row's ends go (where it broke, and around the line, as VSFilter trims them)
            while to > from, unit(to - 1) == 0x20 { to -= 1 }
            while from < to, unit(from) == 0x20 { from += 1 }
            rows.append(setRow(NSRange(location: from, length: to - from), string: string, items: items, ranges: ranges,
                               drawings: drawings, metricsFor: metricsFor, fallback: fallback))
        }
        return rows
    }

    /// A glyph's advance down a vertical line.
    private static func verticalAdvance(_ font: CTFont, _ glyph: CGGlyph) -> CGFloat {
        var glyph = glyph
        let advance = abs(CTFontGetAdvancesForGlyphs(font, .vertical, &glyph, nil, 1))
        return advance > 0 ? CGFloat(advance) : CTFontGetAscent(font) + CTFontGetDescent(font)
    }

    // MARK: Setting a row

    private static func setRow(_ range: NSRange, string: NSAttributedString, items: [Item], ranges: [NSRange],
                               drawings: [Int: (elements: [ASSDrawing.Element], bounds: CGRect)],
                               metricsFor: (Int) -> Metrics, fallback: Int) -> Row {
        var pieces: [Piece] = []
        var pen: CGFloat = 0
        var ascent: CGFloat = 0, descent: CGFloat = 0
        var group: NSRange?

        func setGroup() {
            guard let range = group, range.length > 0 else { group = nil; return }
            group = nil
            let substring = string.attributedSubstring(from: range)
            let text = substring.string as NSString
            let line = CTLineCreateWithAttributedString(substring as CFAttributedString)
            // runs left to right as they show (right-to-left text included)
            let runs = ((CTLineGetGlyphRuns(line) as? [CTRun]) ?? []).map { run -> (run: CTRun, left: CGFloat) in
                let count = CTRunGetGlyphCount(run)
                var positions = [CGPoint](repeating: .zero, count: max(count, 1))
                if count > 0 { CTRunGetPositions(run, CFRange(location: 0, length: 0), &positions) }
                return (run, positions.map(\.x).min() ?? 0)
            }.sorted { $0.left < $1.left }.map(\.run)
            for run in runs {
                let attributes = CTRunGetAttributes(run) as NSDictionary
                guard let segment = (attributes[segmentKey.rawValue] as? NSNumber)?.intValue else { continue }
                let metrics = metricsFor(segment)
                let runFont = attributes[fontKey.rawValue].map { $0 as! CTFont } ?? metrics.font
                guard let piece = Self.piece(run, font: runFont, segment: segment, metrics: metrics, text: text, at: pen) else { continue }
                pieces.append(piece)
                pen += piece.width
                ascent = max(ascent, piece.ascent)
                descent = max(descent, piece.descent)
            }
        }

        for (index, item) in items.enumerated() {
            let overlap = NSIntersectionRange(ranges[index], range)
            guard overlap.length > 0 else { continue }
            if item.text != nil {
                if let current = group {
                    group = NSRange(location: current.location, length: NSMaxRange(overlap) - current.location)
                } else {
                    group = overlap
                }
            } else if let drawing = drawings[index] {
                setGroup()
                let metrics = metricsFor(item.segment)
                let piece = drawingPiece(drawing.elements, bounds: drawing.bounds, segment: item.segment, metrics: metrics, at: pen)
                pieces.append(piece)
                pen += piece.width
                ascent = max(ascent, piece.ascent)
                descent = max(descent, piece.descent)
            }
        }
        setGroup()
        if pieces.isEmpty {
            let metrics = metricsFor(fallback)
            return Row(pieces: [], width: 0, ascent: metrics.ascent, descent: metrics.descent)
        }
        return Row(pieces: pieces, width: pen, ascent: ascent, descent: descent)
    }

    /// One run's glyphs as one outline (plus its underline and strikeout): CJK characters in
    /// an `@` font turned to stand upright against the line, glyphs with no outline (colour
    /// emoji) kept as pictures.
    private static func piece(_ run: CTRun, font: CTFont, segment: Int, metrics: Metrics, text: NSString, at pen: CGFloat) -> Piece? {
        let count = CTRunGetGlyphCount(run)
        guard count > 0 else { return nil }
        var glyphs = [CGGlyph](repeating: 0, count: count)
        var positions = [CGPoint](repeating: .zero, count: count)
        var advances = [CGSize](repeating: .zero, count: count)
        var indices = [CFIndex](repeating: 0, count: count)
        CTRunGetGlyphs(run, CFRange(location: 0, length: 0), &glyphs)
        CTRunGetPositions(run, CFRange(location: 0, length: 0), &positions)
        CTRunGetAdvances(run, CFRange(location: 0, length: 0), &advances)
        CTRunGetStringIndices(run, CFRange(location: 0, length: 0), &indices)
        func upright(_ index: Int) -> Bool {
            metrics.vertical && indices[index] < text.length && text.character(at: indices[index]) >= verticalFrom
        }
        let path = CGMutablePath()
        var colorGlyphs: [ColorGlyph] = []
        let hasColorGlyphs = CTFontGetSymbolicTraits(font).contains(.traitColorGlyphs)
        let shear = metrics.face.slanted ? slant * metrics.scaleX : 0
        // where each glyph's origin goes along the run: CoreText's positions (marks, right-to-left
        // order and all), or, in a vertical font, one after another by their advances down the line
        var offsets = [CGPoint](repeating: .zero, count: count)
        var width: CGFloat = 0
        if metrics.vertical {
            for index in 0..<count {
                offsets[index] = CGPoint(x: width, y: -positions[index].y * metrics.scaleY)
                let advance = upright(index) ? verticalAdvance(font, glyphs[index]) : advances[index].width
                width += advance * metrics.scaleX + metrics.spacing
            }
        } else {
            // glyphs by where they show (a right-to-left run keeps them in reading order)
            let origin = positions.map(\.x).min() ?? 0
            var rank = [Int](repeating: 0, count: count)
            for (place, index) in (0..<count).sorted(by: { positions[$0].x < positions[$1].x }).enumerated() { rank[index] = place }
            for index in 0..<count {
                offsets[index] = CGPoint(x: (positions[index].x - origin) * metrics.scaleX + CGFloat(rank[index]) * metrics.spacing,
                                         y: -positions[index].y * metrics.scaleY)
            }
            width = advances.reduce(0) { $0 + $1.width } * metrics.scaleX + CGFloat(count) * metrics.spacing
        }
        for index in 0..<count {
            var transform = CGAffineTransform(a: metrics.scaleX, b: 0, c: shear, d: -metrics.scaleY,
                                              tx: offsets[index].x, ty: offsets[index].y)
            if upright(index) {
                // turned a quarter anticlockwise and moved along by its vertical advance (as
                // VSFilter's vertical fonts are), so a line turned \frz270 stands upright
                let turn = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: verticalAdvance(font, glyphs[index]), ty: 0)
                transform = turn.concatenating(transform)
            }
            if let glyph = CTFontCreatePathForGlyph(font, glyphs[index], &transform) {
                path.addPath(glyph)
            } else if hasColorGlyphs {
                colorGlyphs.append(ColorGlyph(font: font, glyph: glyphs[index], position: offsets[index],
                                              scaleX: metrics.scaleX, scaleY: metrics.scaleY))
            }
        }
        let style = metrics.face
        let unit = metrics.size * metrics.scaleY
        // underline and strikeout as part of the outline (as VSFilter draws them)
        let decorations = decorationRects(width: width, unit: unit, face: style)
        if metrics.underline { path.addRect(decorations.underline) }
        if metrics.strikeOut { path.addRect(decorations.strike) }
        let embolden = style.emboldened ? metrics.size * style.emPerSize * metrics.scaleY / 32 : 0
        return Piece(segment: segment, x: pen, width: width, path: path, embolden: embolden,
                     ascent: metrics.ascent, descent: metrics.descent, colorGlyphs: colorGlyphs,
                     rightToLeft: CTRunGetStatus(run).contains(.rightToLeft))
    }

    private static func decorationRects(width: CGFloat, unit: CGFloat, face: ASSFontLibrary.Face) -> (underline: CGRect, strike: CGRect) {
        let underlineThickness = face.underlineThickness * unit
        let underline = CGRect(x: 0, y: -face.underlinePosition * unit - underlineThickness / 2, width: width, height: underlineThickness)
        let strikeThickness = face.strikeThickness * unit
        let strike = CGRect(x: 0, y: -face.strikePosition * unit, width: width, height: strikeThickness)
        return (underline, strike)
    }

    /// A drawing as a glyph: its own coordinates from the pen, its box's height above the
    /// baseline (less `\pbo`), as wide as its box.
    private static func drawingPiece(_ elements: [ASSDrawing.Element], bounds: CGRect, segment: Int, metrics: Metrics,
                                     at pen: CGFloat) -> Piece {
        let scaleX = metrics.drawingScaleX, scaleY = metrics.scaleY
        let lift = (bounds.maxY - bounds.minY)
        let offset = metrics.baselineOffset
        func point(_ point: ASSDrawing.Point) -> CGPoint {
            CGPoint(x: CGFloat(point.x) * scaleX, y: (CGFloat(point.y) - lift + offset) * scaleY)
        }
        let path = CGMutablePath()
        var open = false
        for element in elements {
            switch element {
            case .move(let target):
                if open { path.closeSubpath() }
                path.move(to: point(target))
                open = true
            case .line(let target):
                path.addLine(to: point(target))
            case .cubic(let c1, let c2, let end):
                path.addCurve(to: point(end), control1: point(c1), control2: point(c2))
            case .close:
                if open { path.closeSubpath() }
                open = false
            }
        }
        return Piece(segment: segment, x: pen, width: bounds.width * scaleX, path: path, embolden: 0,
                     ascent: max(lift - offset, 0) * scaleY, descent: max(offset, 0) * scaleY)
    }
}
