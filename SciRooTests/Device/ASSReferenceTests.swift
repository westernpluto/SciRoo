import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import SciRoo

/// SciRoo's ASS renderer against libass, the renderer the sites' players use (miruro.to's
/// draws subtitles with it): the scripts in Reference/scripts — dialogue, signs, motion,
/// karaoke, drawings and clips, wrapping, effects, layout, boxes — drawn by both at the same
/// moments, on the same grey 1280×720 frame, in the same font files (so this compares drawing,
/// not which fonts a machine has). libass's frames were made once by `scripts/ass_references.py`.
///
/// Each frame is scored on how much of each one's ink the other has within two pixels (where
/// things are, and their shapes) and on how far apart their colours are where there's ink.
/// With a snapshot folder (the end-to-end run), each comparison is saved side by side:
/// libass, SciRoo, and where they differ.
@Suite("ASS renderer against libass")
struct ASSReferenceTests {
    static let width = 1280, height = 720
    static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appending(path: "Reference")

    struct Entry: Decodable {
        let script: String
        let times: [Double]
    }

    struct Score: CustomStringConvertible {
        let name: String
        /// Of each one's ink, how much the other has within two pixels (the smaller of the two).
        let coverage: Double
        /// Exact overlap of their ink.
        let overlap: Double
        /// How far apart their colours are where either has ink (0–255).
        let colorDifference: Double

        var description: String {
            String(format: "%@: coverage %.3f, overlap %.3f, colour difference %.1f", name, coverage, overlap, colorDifference)
        }
    }

    static func fonts() throws -> [Data] {
        let folder = root.appending(path: "fonts")
        return try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "ttf" }
            .map { try Data(contentsOf: $0) }
    }

    /// RGBA pixels of a frame: grey, with `image` drawn at `rect` (frame pixels from the top-left).
    static func pixels(drawing image: CGImage?, at rect: CGRect) -> [UInt8] {
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return }
            context.setFillColor(red: 128 / 255, green: 128 / 255, blue: 128 / 255, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            if let image {
                context.interpolationQuality = .none
                context.draw(image, in: CGRect(x: rect.minX, y: CGFloat(height) - rect.maxY, width: rect.width, height: rect.height))
            }
        }
        return pixels
    }

    static func score(_ name: String, reference: [UInt8], ours: [UInt8]) -> Score {
        func ink(_ pixels: [UInt8]) -> [Bool] {
            (0..<(width * height)).map { index in
                let at = index * 4
                return max(abs(Int(pixels[at]) - 128), abs(Int(pixels[at + 1]) - 128), abs(Int(pixels[at + 2]) - 128)) > 24
            }
        }
        let theirs = ink(reference), mine = ink(ours)
        func near(_ mask: [Bool], _ x: Int, _ y: Int) -> Bool {
            for dy in -2...2 {
                for dx in -2...2 {
                    let nx = x + dx, ny = y + dy
                    if nx >= 0, ny >= 0, nx < width, ny < height, mask[ny * width + nx] { return true }
                }
            }
            return false
        }
        var theirsCount = 0, theirsMatched = 0, mineCount = 0, mineMatched = 0, both = 0, either = 0
        var difference = 0
        for y in 0..<height {
            for x in 0..<width {
                let index = y * width + x
                let a = theirs[index], b = mine[index]
                if a { theirsCount += 1; if near(mine, x, y) { theirsMatched += 1 } }
                if b { mineCount += 1; if near(theirs, x, y) { mineMatched += 1 } }
                if a && b { both += 1 }
                if a || b {
                    either += 1
                    let at = index * 4
                    difference += (abs(Int(reference[at]) - Int(ours[at])) + abs(Int(reference[at + 1]) - Int(ours[at + 1]))
                        + abs(Int(reference[at + 2]) - Int(ours[at + 2]))) / 3
                }
            }
        }
        let coverage = min(theirsCount == 0 ? 1 : Double(theirsMatched) / Double(theirsCount),
                           mineCount == 0 ? 1 : Double(mineMatched) / Double(mineCount))
        return Score(name: name, coverage: coverage, overlap: either == 0 ? 1 : Double(both) / Double(either),
                     colorDifference: either == 0 ? 0 : Double(difference) / Double(either))
    }

    /// libass's frame, SciRoo's, and where they differ (red: only libass has ink there; blue:
    /// only SciRoo; grey: both), side by side.
    static func sideBySide(reference: [UInt8], ours: [UInt8]) -> CGImage? {
        let total = width * 3
        var pixels = [UInt8](repeating: 255, count: total * height * 4)
        func inked(_ source: [UInt8], _ at: Int) -> Bool {
            max(abs(Int(source[at]) - 128), abs(Int(source[at + 1]) - 128), abs(Int(source[at + 2]) - 128)) > 24
        }
        for y in 0..<height {
            for x in 0..<width {
                let from = (y * width + x) * 4
                let left = (y * total + x) * 4, middle = left + width * 4, right = middle + width * 4
                for channel in 0..<3 {
                    pixels[left + channel] = reference[from + channel]
                    pixels[middle + channel] = ours[from + channel]
                }
                let a = inked(reference, from), b = inked(ours, from)
                let (red, green, blue): (UInt8, UInt8, UInt8) = a && b ? (90, 90, 90) : a ? (230, 40, 40) : b ? (40, 90, 240) : (250, 250, 250)
                pixels[right] = red; pixels[right + 1] = green; pixels[right + 2] = blue
            }
        }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
        return CGImage(width: total, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: total * 4,
                       space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    @Test func drawsAsLibassDoes() throws {
        let entries = try JSONDecoder().decode([Entry].self, from: Data(contentsOf: Self.root.appending(path: "references.json")))
        let fonts = try Self.fonts()
        #expect(fonts.count >= 4)
        let snapshots = ProcessInfo.processInfo.environment["SCIROO_SNAPSHOT_DIR"].map { URL(fileURLWithPath: $0) }
        var scores: [Score] = []
        for entry in entries {
            let content = try String(contentsOf: Self.root.appending(path: "scripts/\(entry.script).ass"), encoding: .utf8)
            for time in entry.times {
                let name = "\(entry.script)-\(Int((time * 1000).rounded()))"
                // a fresh renderer each time: no state carried from frame to frame but what the file says
                let renderer = try #require(ASSRenderer(content: content, fonts: fonts))
                let frame = renderer.renderNow(at: time, frame: CGSize(width: Self.width, height: Self.height),
                                               storage: CGSize(width: Self.width, height: Self.height)).frame
                let ours = Self.pixels(drawing: frame?.image, at: frame?.rect ?? .zero)
                let source = try #require(CGImageSourceCreateWithURL(Self.root.appending(path: "libass/\(name).png") as CFURL, nil))
                let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
                let reference = Self.pixels(drawing: image, at: CGRect(x: 0, y: 0, width: Self.width, height: Self.height))
                let score = Self.score(name, reference: reference, ours: ours)
                scores.append(score)
                print("libass comparison · \(score)")
                if let snapshots, let picture = Self.sideBySide(reference: reference, ours: ours) {
                    let folder = snapshots.appending(path: "reference")
                    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    if let destination = CGImageDestinationCreateWithURL(folder.appending(path: "\(name).png") as CFURL,
                                                                         UTType.png.identifier as CFString, 1, nil) {
                        CGImageDestinationAddImage(destination, picture, nil)
                        CGImageDestinationFinalize(destination)
                    }
                }
            }
        }
        if let report = ProcessInfo.processInfo.environment["SCIROO_REPORT_DIR"] {
            let lines = scores.map(\.description).joined(separator: "\n")
            try? (lines + "\n").write(to: URL(fileURLWithPath: report).appending(path: "libass-comparison.txt"), atomically: true, encoding: .utf8)
        }
        // where everything is and what shape it has: nearly all ink matched within two pixels
        for score in scores {
            #expect(score.coverage >= 0.9, "\(score)")
            #expect(score.colorDifference <= 40, "\(score)")
        }
    }
}
