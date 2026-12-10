import CoreGraphics
import CoreText
import Foundation

/// The fonts an ASS script names, found as VSFilter finds them: the script's own (`[Fonts]`)
/// first, then the phone's, by family, full or PostScript name, any case; the face nearest the
/// weight and slant asked for, made bolder or slanted when the family has no such face; a
/// stand-in of the same kind (sans, serif, monospace) for a font the phone doesn't have.
///
/// Sizes are VSFilter's: a style's font size is the font's full height (its Windows ascent
/// plus descent), not its em, so a line is as tall as on the typesetter's screen.
nonisolated final class ASSFontLibrary: @unchecked Sendable {
    /// A face, and its measures per unit of ASS font size.
    nonisolated struct Face: @unchecked Sendable {
        let descriptor: CTFontDescriptor
        let key: String
        /// Points of em per unit of ASS size.
        let emPerSize: CGFloat
        /// Above and below the baseline, per unit of ASS size (they add up to 1).
        let ascent: CGFloat, descent: CGFloat
        /// Underline and strikeout: where (above the baseline, negative below) and how thick,
        /// per unit of ASS size.
        let underlinePosition: CGFloat, underlineThickness: CGFloat
        let strikePosition: CGFloat, strikeThickness: CGFloat
        /// Bolder or slanted by hand: the family has no such face.
        let emboldened: Bool, slanted: Bool
    }

    private struct Request: Hashable {
        let name: String, weight: Int, italic: Bool
    }

    private struct SizedKey: Hashable {
        let face: String, size: Int
    }

    private var embedded: [String: [CTFontDescriptor]] = [:]
    private var faces: [Request: Face] = [:]
    private var sized: [SizedKey: CTFont] = [:]
    private let lock = NSLock()

    /// What stands in for a font the phone doesn't have.
    static let sansStandIn = "Arial", serifStandIn = "Times New Roman", monoStandIn = "Courier New"

    init(embedded fonts: [Data]) {
        for data in fonts {
            guard let found = CTFontManagerCreateFontDescriptorsFromData(data as CFData) as? [CTFontDescriptor] else { continue }
            for descriptor in found {
                for name in Self.names(of: descriptor) { embedded[name, default: []].append(descriptor) }
            }
        }
    }

    /// The face for `name` at `weight` (400 regular, 700 bold), upright or italic.
    func face(named name: String, weight: Int, italic: Bool) -> Face {
        let request = Request(name: name.trimmingCharacters(in: .whitespaces), weight: weight, italic: italic)
        lock.lock()
        defer { lock.unlock() }
        if let face = faces[request] { return face }
        let face = resolve(request)
        faces[request] = face
        return face
    }

    /// The face at `size` (points of em).
    func font(_ face: Face, size: CGFloat) -> CTFont {
        let key = SizedKey(face: face.key, size: Int((size * 64).rounded()))
        lock.lock()
        defer { lock.unlock() }
        if let font = sized[key] { return font }
        let font = CTFontCreateWithFontDescriptor(face.descriptor, CGFloat(key.size) / 64, nil)
        if sized.count > 256 { sized.removeAll() }
        sized[key] = font
        return font
    }

    private func resolve(_ request: Request) -> Face {
        var name = request.name
        // "@Font" asks for vertical text: the font itself, laid out across
        if name.hasPrefix("@") { name.removeFirst() }
        let lowered = name.lowercased()
        let candidates = embedded[lowered] ?? Self.installed(lowered) ?? Self.installed(Self.standIn(for: lowered).lowercased())
            ?? Self.installed(Self.sansStandIn.lowercased()) ?? []
        let chosen = Self.best(of: candidates, weight: request.weight, italic: request.italic)
            ?? CTFontDescriptorCreateWithAttributes([kCTFontFamilyNameAttribute: Self.sansStandIn] as CFDictionary)
        return Self.measure(chosen, weight: request.weight, italic: request.italic)
    }

    /// A font of the same kind as one the phone doesn't have.
    static func standIn(for name: String) -> String {
        let serifs = ["times", "georgia", "garamond", "palatino", "book antiqua", "cambria", "serif", "minion", "baskerville",
                      "caslon", "bodoni", "didot", "century", "constantia", "mincho", "song", "ming"]
        let monos = ["courier", "consolas", "mono", "menlo", "lucida console", "code"]
        if monos.contains(where: name.contains) { return monoStandIn }
        if serifs.contains(where: name.contains), !name.contains("sans") { return serifStandIn }
        return sansStandIn
    }

    // MARK: The phone's fonts

    private static let indexLock = NSLock()
    nonisolated(unsafe) private static var index: [String: [CTFontDescriptor]]?

    /// The phone's faces for a family, full or PostScript name (lowercased): a family's every
    /// face, a full or PostScript name's one face.
    private static func installed(_ lowered: String) -> [CTFontDescriptor]? {
        indexLock.lock()
        defer { indexLock.unlock() }
        if index == nil { index = buildIndex() }
        guard let found = index?[lowered], !found.isEmpty else { return nil }
        return found
    }

    private static func buildIndex() -> [String: [CTFontDescriptor]] {
        let collection = CTFontCollectionCreateFromAvailableFonts(nil)
        let all = (CTFontCollectionCreateMatchingFontDescriptors(collection) as? [CTFontDescriptor]) ?? []
        var families: [String: [CTFontDescriptor]] = [:]
        var single: [String: [CTFontDescriptor]] = [:]
        for descriptor in all {
            if let family = CTFontDescriptorCopyAttribute(descriptor, kCTFontFamilyNameAttribute) as? String {
                families[family.lowercased(), default: []].append(descriptor)
            }
            for key in [kCTFontDisplayNameAttribute, kCTFontNameAttribute] {
                if let name = CTFontDescriptorCopyAttribute(descriptor, key) as? String {
                    single[name.lowercased(), default: []].append(descriptor)
                }
            }
        }
        // a family name wins over a face's own name
        return single.merging(families) { _, family in family }
    }

    private static func names(of descriptor: CTFontDescriptor) -> [String] {
        [kCTFontFamilyNameAttribute, kCTFontDisplayNameAttribute, kCTFontNameAttribute].compactMap {
            (CTFontDescriptorCopyAttribute(descriptor, $0) as? String)?.lowercased()
        }
    }

    // MARK: Choosing and measuring

    /// CoreText's weights (−1…1) against CSS's (100…900).
    private static let weightScale: [(ct: CGFloat, css: CGFloat)] = [(-1, 100), (-0.8, 100), (-0.6, 200), (-0.4, 300), (0, 400),
                                                                      (0.23, 500), (0.3, 600), (0.4, 700), (0.56, 800), (0.62, 900),
                                                                      (1, 1000)]

    static func cssWeight(_ value: CGFloat) -> CGFloat {
        for (low, high) in zip(weightScale, weightScale.dropFirst()) where value <= high.ct {
            let span = high.ct - low.ct
            return span > 0 ? low.css + (high.css - low.css) * (value - low.ct) / span : high.css
        }
        return 1000
    }

    private static func traits(of descriptor: CTFontDescriptor) -> (weight: CGFloat, italic: Bool, width: CGFloat) {
        let traits = CTFontDescriptorCopyAttribute(descriptor, kCTFontTraitsAttribute) as? [String: Any] ?? [:]
        let weight = (traits[kCTFontWeightTrait as String] as? NSNumber).map { CGFloat(truncating: $0) } ?? 0
        let width = (traits[kCTFontWidthTrait as String] as? NSNumber).map { CGFloat(truncating: $0) } ?? 0
        let symbolic = (traits[kCTFontSymbolicTrait as String] as? NSNumber)?.uint32Value ?? 0
        let italic = symbolic & CTFontSymbolicTraits.traitItalic.rawValue != 0
        return (cssWeight(weight), italic, width)
    }

    /// The face nearest the slant asked for, then the weight, at normal width.
    private static func best(of candidates: [CTFontDescriptor], weight: Int, italic: Bool) -> CTFontDescriptor? {
        candidates.min { first, second in
            func score(_ descriptor: CTFontDescriptor) -> CGFloat {
                let traits = traits(of: descriptor)
                return (traits.italic == italic ? 0 : 10_000) + abs(traits.weight - CGFloat(weight)) + abs(traits.width) * 500
            }
            return score(first) < score(second)
        }
    }

    private static func measure(_ descriptor: CTFontDescriptor, weight: Int, italic: Bool) -> Face {
        let reference = CTFontCreateWithFontDescriptor(descriptor, 1000, nil)
        let unitsPerEm = CGFloat(max(CTFontGetUnitsPerEm(reference), 1))
        var winAscent = CTFontGetAscent(reference) / 1000 * unitsPerEm
        var winDescent = CTFontGetDescent(reference) / 1000 * unitsPerEm
        var strikePosition = CTFontGetXHeight(reference) / 1000 * unitsPerEm / 2
        var strikeThickness = CTFontGetUnderlineThickness(reference) / 1000 * unitsPerEm
        if let table = CTFontCopyTable(reference, CTFontTableTag(kCTFontTableOS2), []).map({ $0 as Data }), table.count >= 78 {
            func unsigned(_ offset: Int) -> CGFloat { CGFloat(UInt16(table[offset]) << 8 | UInt16(table[offset + 1])) }
            func signed(_ offset: Int) -> CGFloat { CGFloat(Int16(bitPattern: UInt16(table[offset]) << 8 | UInt16(table[offset + 1]))) }
            let ascent = unsigned(74), descent = unsigned(76)
            if ascent + descent > 0 {
                winAscent = ascent
                winDescent = descent
            }
            if signed(26) > 0 {
                strikeThickness = signed(26)
                strikePosition = signed(28)
            }
        }
        let height = max(winAscent + winDescent, 1)
        let traits = traits(of: descriptor)
        let underlinePosition = CTFontGetUnderlinePosition(reference) / 1000 * unitsPerEm
        let underlineThickness = CTFontGetUnderlineThickness(reference) / 1000 * unitsPerEm
        let key = (CTFontDescriptorCopyAttribute(descriptor, kCTFontNameAttribute) as? String ?? "?")
            + (CTFontDescriptorCopyAttribute(descriptor, kCTFontURLAttribute).map { "\($0)" } ?? "")
        return Face(descriptor: descriptor, key: key, emPerSize: unitsPerEm / height,
                    ascent: winAscent / height, descent: winDescent / height,
                    underlinePosition: underlinePosition / height, underlineThickness: max(underlineThickness, unitsPerEm / 20) / height,
                    strikePosition: strikePosition / height, strikeThickness: max(strikeThickness, unitsPerEm / 20) / height,
                    emboldened: CGFloat(weight) - traits.weight >= 150, slanted: italic && !traits.italic)
    }
}
