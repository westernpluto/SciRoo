import CoreGraphics
import CoreText
import Foundation

/// ASS subtitles drawn by SciRoo's own renderer, as the file says: every line placed where
/// its typesetter put it (alignment and margins, `\pos`, `\move`, lines making room for each
/// other), in its fonts (the file's own, else the phone's), sizes, weights, stretches and
/// spacing, wrapped as the script wraps; turned in 3D about its origin (`\frx`, `\fry`,
/// `\frz`, `\org`) and slanted (`\fax`, `\fay`); filled, outlined (or boxed) and shadowed in
/// its four colours and see-through-ness, edges softened (`\be`, `\blur`); karaoke (`\k`,
/// `\kf`, `\ko`), fades, `\t` animation, clips (`\clip`, `\iclip`, boxes and drawn shapes) and
/// vector drawings (`\p`). `ASSScript` reads the file, `ASSTags` plays a line's tags out at a
/// moment, `ASSTypesetter` sets its type with CoreText, and this draws it with CoreGraphics
/// into coverage masks (`ASSMask`), blended into one image a frame.
///
/// It works on one serial queue. Each frame it says whether anything changed since the last;
/// a line that doesn't change while it's up (most dialogue: a fade only changes how see-
/// through it is) is drawn once and reused.
nonisolated final class ASSRenderer: @unchecked Sendable {
    /// One frame's subtitles: an image, and where it goes in the frame (in pixels).
    struct Frame: @unchecked Sendable {
        let image: CGImage
        let rect: CGRect
    }

    /// What the viewer asked for, applied to dialogue only (signs, placed on the picture, stay
    /// as made): a text size, and a lift off the bottom (a share of the height, 0 to 100),
    /// clear of controls over the picture.
    struct Options: Sendable, Equatable {
        var textScale = 1.0
        var lift = 0.0
    }

    /// A frame asked for: what's up (nil: nothing), and whether it differs from the last one.
    struct Result: Sendable {
        let frame: Frame?
        let changed: Bool
    }

    /// Where the picture is: the frame's size, the picture's rectangle in it (bigger than it
    /// when zoomed to fill), and the video's own size (pixels).
    private struct Mapping: Hashable {
        var frameWidth: Double, frameHeight: Double
        var pictureX: Double, pictureY: Double, pictureWidth: Double, pictureHeight: Double
        var storageWidth: Double, storageHeight: Double
    }

    private struct LayoutKey: Hashable {
        var segments: [ASSTags.Segment]
        var wrapWidth: Int
        var wrapStyle: Int
        var stretch: Double
    }

    /// Everything a line's drawing depends on but its fade.
    private struct RenderKey: Hashable {
        var layout: LayoutKey
        var alignment: Int
        var originX: Double, originY: Double
        var turnX: Double, turnY: Double
        var clip: ASSTags.Clip?
        var inverseClip: Bool
        var karaoke: [Int]
        /// Fading: outlines lose what's under their fill (see `rasterize`).
        var fading: Bool
        var mapping: Mapping
    }

    /// A mask in its colour (or a picture), before the line's fade.
    private typealias Layer = ASSMask.Layer

    private struct Placed {
        var event: ASSScript.Event
        var line: ASSTags.Line
        var block: ASSTypesetter.Block
        var layoutKey: LayoutKey
        var x: Double, y: Double
        var anchorX: Double, anchorY: Double
        var direction: Int
        /// How far its outline reaches past its box (canvas units): above its first row, below
        /// its last, and either side; what it takes up when lines make room for each other,
        /// and what BorderStyle 4's box covers.
        var reach: (top: Double, bottom: Double, side: Double)
        /// It makes room for other lines, and they for it.
        var collides: Bool
        /// A banner's or scroll's band (canvas units, across or down), fading over `ramp`.
        var band: (across: Bool, start: Double, end: Double, ramp: Double)?
    }

    private let queue = DispatchQueue(label: "dev.sciroo.ass", qos: .userInteractive)
    private let script: ASSScript
    private let items: [[ASSTags.Item]]
    private let fonts: ASSFontLibrary
    private var collisions = ASSCollisions()
    private var layouts: [Int: (key: LayoutKey, block: ASSTypesetter.Block)] = [:]
    private var rendered: [Int: (key: RenderKey, layers: [Layer])] = [:]
    private var lastSignature: [Int: (key: RenderKey, fade: Double)]?
    private var lastMapping: Mapping?
    private var lastOptions = Options()
    private var last: Frame?

    /// The font for a style whose own the phone doesn't have.
    static let standInFamily = ASSFontLibrary.sansStandIn
    /// The 3D camera's distance, as libass has it: 20000 in its units, 64ths of the video's
    /// own pixels (about 312 pixels away; measured against its frames).
    fileprivate static let cameraDistance = 20000.0 / 64

    /// Reads the file (nil if it isn't ASS, or has no lines), with `fonts` (font files) as if
    /// it carried them too.
    init?(content: String, fonts extra: [Data] = []) {
        guard let script = ASSScript(content), !script.events.isEmpty else { return nil }
        self.script = script
        items = script.events.map { ASSTags.items($0.text) }
        fonts = ASSFontLibrary(embedded: script.fonts + extra)
        // the styles' fonts found now (this runs off the main thread), not on the first frame
        for style in script.styles { _ = fonts.face(named: style.fontName, weight: style.weight, italic: style.italic) }
    }

    /// The subtitles `seconds` into the video, for a frame `frame` pixels big showing a video
    /// `storage` pixels big (its own size: what sizes and outlines scale against) at `picture`
    /// in it (nil: all of it; bigger than the frame when the video is zoomed to fill, so signs
    /// stay on what they translate and dialogue on screen), with `options`, on the renderer's
    /// queue; `completion` runs on the main queue.
    func render(at seconds: Double, frame: CGSize, picture: CGRect? = nil, storage: CGSize, options: Options = Options(),
                completion: @escaping @MainActor @Sendable (Result) -> Void) {
        queue.async { [self] in
            let result = draw(at: seconds, frame: frame, picture: picture, storage: storage, options: options)
            DispatchQueue.main.async { MainActor.assumeIsolated { completion(result) } }
        }
    }

    /// The same, at once (a snapshot, a test).
    func renderNow(at seconds: Double, frame: CGSize, picture: CGRect? = nil, storage: CGSize,
                   options: Options = Options()) -> Result {
        queue.sync { draw(at: seconds, frame: frame, picture: picture, storage: storage, options: options) }
    }

    // MARK: A frame

    private func draw(at seconds: Double, frame: CGSize, picture: CGRect?, storage: CGSize, options: Options) -> Result {
        let width = frame.width.rounded(), height = frame.height.rounded()
        guard width > 0, height > 0, seconds.isFinite else { return Result(frame: nil, changed: last != nil) }
        let shown = picture ?? CGRect(origin: .zero, size: CGSize(width: width, height: height))
        let mapping = Mapping(frameWidth: width, frameHeight: height,
                              pictureX: shown.minX, pictureY: shown.minY, pictureWidth: max(shown.width, 1), pictureHeight: max(shown.height, 1),
                              storageWidth: storage.width > 0 ? storage.width : shown.width,
                              storageHeight: storage.height > 0 ? storage.height : shown.height)
        let resized = mapping != lastMapping || options != lastOptions
        lastMapping = mapping
        lastOptions = options

        // the lines up now, layer by layer, in the file's order
        let active = script.events.indices.filter { script.events[$0].start <= seconds && seconds < script.events[$0].end }
            .sorted { (script.events[$0].layer, $0) < (script.events[$1].layer, $1) }
        var placed: [Int: Placed] = [:]
        var requests: [ASSCollisions.Request] = []
        for index in active {
            guard let line = place(index, at: seconds, mapping: mapping, options: options) else { continue }
            placed[index] = line
            if line.collides {
                // its box and its outline's reach, as VSFilter measures a line
                let rect = ASSCollisions.Rect(x0: line.x - line.reach.side, y0: line.y - line.reach.top,
                                              x1: line.x + Double(line.block.width) + line.reach.side,
                                              y1: line.y + Double(line.block.height) + line.reach.bottom)
                requests.append(ASSCollisions.Request(event: index, layer: line.event.layer, rect: rect, direction: line.direction))
            }
        }
        let shifts = collisions.place(requests)
        for (index, shift) in shifts where shift != 0 {
            placed[index]?.y += shift
            placed[index]?.anchorY += shift
        }

        var signature: [Int: (key: RenderKey, fade: Double)] = [:]
        var next: [Int: (key: RenderKey, layers: [Layer])] = [:]
        var ordered: [(layers: [Layer], fade: Double)] = []
        for index in active {
            guard let line = placed[index] else { continue }
            let key = renderKey(line, at: seconds, mapping: mapping)
            let layers: [Layer]
            if let cached = rendered[index], cached.key == key {
                layers = cached.layers
            } else {
                layers = rasterize(line, at: seconds, mapping: mapping)
            }
            next[index] = (key, layers)
            signature[index] = (key, line.line.fade)
            ordered.append((layers, line.line.fade))
        }
        rendered = next
        layouts = layouts.filter { placed[$0.key] != nil }

        let same = !resized && lastSignature.map { old in
            old.count == signature.count && signature.allSatisfy { index, entry in
                old[index].map { $0.key == entry.key && $0.fade == entry.fade } ?? false
            }
        } ?? false
        lastSignature = signature
        guard !same else { return Result(frame: last, changed: false) }

        // colours chosen against another YUV matrix than the video's, as the typesetter saw them
        let videoMatrix: ASSScript.Matrix = mapping.storageHeight > 576 ? .bt709 : .bt601
        let correction = script.colorMatrix.flatMap { $0 == videoMatrix ? nil : $0 }
        var layers: [ASSMask.Layer] = []
        for entry in ordered {
            for var layer in entry.layers {
                if layer.image == nil, let correction {
                    layer.color = ASSScript.corrected(layer.color, from: correction, to: videoMatrix)
                }
                layer.color.alpha = ASSTags.faded(layer.color.alpha, by: entry.fade)
                layers.append(layer)
            }
        }
        last = Self.image(ASSMask.compose(layers))
        return Result(frame: last, changed: true)
    }

    /// A line at this moment, set and placed (before lines make room for each other).
    private func place(_ index: Int, at seconds: Double, mapping: Mapping, options: Options) -> Placed? {
        let event = script.events[index]
        var line = ASSTags.line(items[index], event: event, in: script, at: seconds)
        guard line.segments.contains(where: { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else { return nil }
        let dialogue = !line.isPositioned
        if dialogue, options.textScale != 1 {
            for i in line.segments.indices {
                line.segments[i].style.fontSize *= options.textScale
                line.segments[i].style.borderX *= options.textScale
                line.segments[i].style.borderY *= options.textScale
                line.segments[i].style.shadowX *= options.textScale
                line.segments[i].style.shadowY *= options.textScale
            }
        }
        let scales = self.scales(mapping)
        let scaleX = scales.x, scaleY = scales.y
        // dialogue goes on the part of the picture that's on screen; placed lines on all of it
        let canvas = CGRect(x: 0, y: 0, width: script.playResX, height: script.playResY)
        var area = canvas
        if dialogue {
            let visible = CGRect(x: 0, y: 0, width: mapping.frameWidth, height: mapping.frameHeight)
                .intersection(CGRect(x: mapping.pictureX, y: mapping.pictureY, width: mapping.pictureWidth, height: mapping.pictureHeight))
            if !visible.isNull, visible.width > 0, visible.height > 0 {
                area = CGRect(x: (visible.minX - mapping.pictureX) / scaleX, y: (visible.minY - mapping.pictureY) / scaleY,
                              width: visible.width / scaleX, height: visible.height / scaleY)
            }
        }
        let wrapWidth = (dialogue ? area.width : canvas.width) - line.marginL - line.marginR
        // the script's own pixel aspect (LayoutResX/Y), where it gives one
        // letters keep their shape whatever the canvas's (as up, so across), unless the script
        // says it was made for a picture of another shape (LayoutResX/Y)
        let stretch = scales.stretch
        let layoutKey = LayoutKey(segments: line.segments, wrapWidth: Int((wrapWidth * 4).rounded()), wrapStyle: line.wrapStyle,
                                  stretch: stretch)
        let block: ASSTypesetter.Block
        if let cached = layouts[index], cached.key == layoutKey {
            block = cached.block
        } else {
            block = ASSTypesetter.layout(line.segments, fonts: fonts, wrapWidth: CGFloat(wrapWidth), wrapStyle: line.wrapStyle,
                                         stretch: CGFloat(stretch), kerning: script.kerning)
            layouts[index] = (layoutKey, block)
        }
        guard !block.rows.isEmpty else { return nil }

        let width = Double(block.width), height = Double(block.height)
        let column = (line.alignment - 1) % 3
        let row = line.alignment >= 7 ? 0 : line.alignment >= 4 ? 1 : 2 // top, middle, bottom
        var x: Double, y: Double
        var collides = dialogue
        var band: (across: Bool, start: Double, end: Double, ramp: Double)?
        if let position = line.position {
            x = position.x - [0, width / 2, width][column]
            y = position.y - [0, height / 2, height][row]
        } else {
            switch column {
            case 0: x = area.minX + line.marginL
            case 2: x = area.maxX - line.marginR - width
            default: x = area.minX + line.marginL + (area.width - line.marginL - line.marginR - width) / 2
            }
            switch row {
            case 0: y = area.minY + line.marginTop
            case 1: y = area.midY - height / 2
            default: y = area.maxY - line.marginBottom - height - options.lift / 100 * area.height
            }
            // the legacy effects: a banner across the screen, or text scrolling through a band
            let elapsed = (seconds - event.start) * 1000
            switch line.effect {
            case .banner(let delay, let leftToRight, let fade):
                let shift = elapsed / delay
                x = leftToRight ? shift - width : script.playResX - shift
                collides = false
                band = (true, 0, script.playResX, fade)
            case .scroll(let up, let top, let bottom, let delay, let fade):
                let (from, to) = bottom > top ? (top, bottom) : (0, script.playResY)
                let shift = elapsed / delay
                y = up ? to - shift : from + shift - height
                collides = false
                band = (false, from, to, fade)
            case nil:
                break
            }
        }
        // bottom lines make room upwards, the rest downwards (`Collisions: Reverse`: the other way)
        let direction = (row == 2 ? -1 : 1) * (script.reverseCollisions ? -1 : 1)
        // the outline's reach, in whole pixels as VSFilter rounds it: the first row's above,
        // the last row's below, the thickest either side
        func thickest(_ rows: ArraySlice<ASSTypesetter.Row>, _ thickness: (ASSTags.RunStyle) -> Double) -> Double {
            rows.flatMap(\.pieces).map { thickness(line.segments[$0.segment].style) }.max() ?? 0
        }
        func pixels(_ value: Double, _ scale: Double) -> Double { (min(max(value * scale, 0), 1000) + 0.5).rounded(.down) }
        let reach = (top: pixels(thickest(block.rows.prefix(1), \.borderY), scales.borderY) / scaleY,
                     bottom: pixels(thickest(block.rows.suffix(1), \.borderY), scales.borderY) / scaleY,
                     side: pixels(thickest(block.rows[...], \.borderX), scales.borderX) / scaleX)
        return Placed(event: event, line: line, block: block, layoutKey: layoutKey, x: x, y: y,
                      anchorX: x + [0, width / 2, width][column], anchorY: y + [0, height / 2, height][row],
                      direction: direction, reach: reach, collides: collides, band: band)
    }

    /// How the script's numbers become the picture's pixels, as VSFilter (and libass) scale them.
    private struct Scales {
        /// Canvas units → pixels (PlayResX/Y onto the picture).
        let x: Double, y: Double
        /// How much wider than tall a pixel of the script's own picture shows: 1, unless the
        /// script was made for a picture of another shape (LayoutResX/Y).
        let pixelAspect: Double
        /// Outlines and shadows → pixels: with the canvas (ScaledBorderAndShadow), or in the
        /// video's own pixels.
        let borderX: Double, borderY: Double
        /// The video's own pixels (or LayoutResX/Y's) → pixels: `\blur`, and the 3D camera's distance.
        let videoX: Double, videoY: Double
        /// Letters keep their shape whatever the canvas's: how much they're widened (canvas units).
        var stretch: Double { (y / x) * pixelAspect }
    }

    private func scales(_ mapping: Mapping) -> Scales {
        let x = mapping.pictureWidth / script.playResX, y = mapping.pictureHeight / script.playResY
        let layout: (width: Double, height: Double)
        if let layoutX = script.layoutResX, let layoutY = script.layoutResY {
            layout = (layoutX, layoutY)
        } else {
            layout = (max(mapping.storageWidth, 1), max(mapping.storageHeight, 1))
        }
        let pixelAspect = (mapping.pictureWidth / mapping.pictureHeight) / (layout.width / layout.height)
        let videoX = mapping.pictureWidth / layout.width, videoY = mapping.pictureHeight / layout.height
        let scaled = script.scaledBorderAndShadow
        return Scales(x: x, y: y, pixelAspect: pixelAspect, borderX: scaled ? x : videoX, borderY: scaled ? y : videoY,
                      videoX: videoX, videoY: videoY)
    }

    /// What a line's drawing depends on now: the same key, the same masks.
    private func renderKey(_ placed: Placed, at seconds: Double, mapping: Mapping) -> RenderKey {
        let now = seconds - placed.event.start
        let karaoke = placed.line.segments.map { segment -> Int in
            guard let karaoke = segment.karaoke else { return -1 }
            switch karaoke.kind {
            case .instant, .outline: return now >= karaoke.start ? 1 : 0
            case .sweep:
                guard karaoke.duration > 0 else { return now >= karaoke.start ? 1000 : 0 }
                return Int((min(max((now - karaoke.start) / karaoke.duration, 0), 1) * 1000).rounded())
            }
        }
        let origin = placed.line.origin ?? (placed.anchorX, placed.anchorY)
        return RenderKey(layout: placed.layoutKey, alignment: placed.line.alignment, originX: placed.x, originY: placed.y,
                         turnX: origin.x, turnY: origin.y, clip: placed.line.clip, inverseClip: placed.line.inverseClip,
                         karaoke: karaoke, fading: placed.line.fade > 0, mapping: mapping)
    }

    // MARK: Drawing a line

    private func rasterize(_ placed: Placed, at seconds: Double, mapping: Mapping) -> [Layer] {
        let line = placed.line, block = placed.block
        let now = seconds - placed.event.start
        let scales = self.scales(mapping)
        let scaleX = scales.x, scaleY = scales.y
        let edgeScale = mapping.pictureHeight / mapping.storageHeight
        let origin = line.origin ?? (placed.anchorX, placed.anchorY)
        let frameBounds = CGRect(x: 0, y: 0, width: mapping.frameWidth, height: mapping.frameHeight)

        var boxes: [Layer] = [], shadows: [Layer] = [], borders: [Layer] = [], fills: [Layer] = []
        // BorderStyle 4: one box behind the whole line (its outline's reach, and the shadow's
        // either way), in its back colour; never turned
        if let first = block.rows.lazy.flatMap(\.pieces).first, line.segments[first.segment].style.borderStyle == 4 {
            let style = line.segments[first.segment].style
            let grow = (x: (max(style.shadowX * scales.borderX, 0).rounded()) / scaleX,
                        y: (max(style.shadowY * scales.borderY, 0).rounded()) / scaleY)
            let rect = CGRect(x: placed.x - placed.reach.side - grow.x, y: placed.y - placed.reach.top - grow.y,
                              width: Double(block.width) + 2 * (placed.reach.side + grow.x),
                              height: Double(block.height) + placed.reach.top + placed.reach.bottom + 2 * grow.y)
            let pixels = CGRect(x: mapping.pictureX + rect.minX * scaleX, y: mapping.pictureY + rect.minY * scaleY,
                                width: rect.width * scaleX, height: rect.height * scaleY)
            if style.back.alpha < 255, let box = Self.raster(CGPath(rect: pixels, transform: nil), limit: frameBounds) {
                boxes.append(Layer(mask: box, color: style.back))
            }
        }
        var rowTop = placed.y
        for row in block.rows {
            let column = (line.alignment - 1) % 3
            let rowX = placed.x + [0, (Double(block.width) - Double(row.width)) / 2, Double(block.width) - Double(row.width)][column]
            let baseline = rowTop + Double(row.ascent)
            // each syllable's extent on this row (a sweep crosses it as one)
            var syllables: [Int: (start: CGFloat, end: CGFloat)] = [:]
            for piece in row.pieces {
                guard let karaoke = line.segments[piece.segment].karaoke else { continue }
                let extent = syllables[karaoke.syllable] ?? (piece.x, piece.x + piece.width)
                syllables[karaoke.syllable] = (min(extent.start, piece.x), max(extent.end, piece.x + piece.width))
            }
            for piece in row.pieces {
                let segment = line.segments[piece.segment]
                let style = segment.style
                let borderX = min(style.borderX * scales.borderX, 1000), borderY = min(style.borderY * scales.borderY, 1000)
                // within reason, whatever the file says
                let shadowX = Int(min(max(style.shadowX * scales.borderX, -4000), 4000).rounded())
                let shadowY = Int(min(max(style.shadowY * scales.borderY, -4000), 4000).rounded())
                let placement = Placement(local: CGPoint(x: rowX + Double(piece.x), y: baseline), origin: CGPoint(x: origin.x, y: origin.y),
                                          style: style, ascent: Double(piece.ascent), scales: scales,
                                          shadow: CGPoint(x: shadowX, y: shadowY),
                                          picture: CGPoint(x: mapping.pictureX, y: mapping.pictureY))
                let fillPath = placement.map(piece.path)
                // `\blur`: a Gaussian measured in the video's own pixels (its strength the
                // edge's, VSFilter's: σ = blur × 2/√ln 256)
                let blurScale = 2 / log(256.0).squareRoot()
                let sigmaX = min(style.blur * scales.videoX * blurScale, 100), sigmaY = min(style.blur * scales.videoY * blurScale, 100)
                let passes = style.edgeBlur > 0 ? min(max(Int(min(style.edgeBlur * edgeScale, 1000).rounded()), 1), 100) : 0
                let spreadX = Int((sigmaX * 3).rounded(.up)) + passes + 2, spreadY = Int((sigmaY * 3).rounded(.up)) + passes + 2
                let limit = frameBounds.insetBy(dx: -CGFloat(spreadX + abs(shadowX)), dy: -CGFloat(spreadY + abs(shadowY)))
                let embolden = piece.embolden * CGFloat(scaleY)
                func soften(_ mask: ASSMask) -> ASSMask {
                    mask.edgeBlurred(times: passes).gaussianBlurred(sigmaX: sigmaX, sigmaY: sigmaY)
                }

                // karaoke: which colour fills it, or where the sweep has got to
                var fillColor = style.primary
                var sweep: (primary: CGPath, secondary: CGPath)?
                var outlineShown = true
                if let karaoke = segment.karaoke {
                    let started = now >= karaoke.start
                    switch karaoke.kind {
                    case .instant: fillColor = started ? style.primary : style.secondary
                    case .outline:
                        fillColor = started ? style.primary : style.secondary
                        outlineShown = started
                    case .sweep:
                        let progress = karaoke.duration > 0 ? min(max((now - karaoke.start) / karaoke.duration, 0), 1) : (started ? 1 : 0)
                        let extent = syllables[karaoke.syllable] ?? (piece.x, piece.x + piece.width)
                        // left to right, or from the right in right-to-left text
                        let sung = (extent.end - extent.start) * CGFloat(progress)
                        let split = (piece.rightToLeft ? extent.end - sung : extent.start + sung) - piece.x
                        let before = piece.rightToLeft ? split >= piece.width : split <= 0
                        let after = piece.rightToLeft ? split <= 0 : split >= piece.width
                        if before {
                            fillColor = style.secondary
                        } else if !after {
                            let tall = (row.ascent + row.descent) * 3
                            let reach = piece.width + tall
                            let left = placement.map(CGPath(rect: CGRect(x: -reach, y: -tall, width: split + reach, height: 2 * tall), transform: nil))
                            let right = placement.map(CGPath(rect: CGRect(x: split, y: -tall, width: reach, height: 2 * tall), transform: nil))
                            sweep = piece.rightToLeft ? (right, left) : (left, right)
                        }
                    }
                }

                let boxed = style.borderStyle == 3
                // BorderStyle 4's box (above) takes the shadow's colour: the glyphs cast none
                let casts = style.borderStyle != 4
                // VSFilter's rules: an outline keeps what's under an opaque fill (no seam between
                // them) unless the line's fading; a shadow takes in the fill unless it's invisible
                let opaqueFill = style.primary.alpha == 0 && style.secondary.alpha == 0 && line.fade == 0
                let fillInShadow = style.primary.alpha != 255 || boxed || segment.karaoke.map { $0.kind != .instant } == true
                // glyphs with no outline (colour emoji): drawn as pictures, as see-through as the fill
                for glyph in piece.colorGlyphs {
                    if let picture = Self.picture(glyph, placement: placement, limit: limit) {
                        fills.append(Layer(image: picture.pixels, x: picture.x, y: picture.y, width: picture.width,
                                           height: picture.height, alpha: style.primary.alpha))
                    }
                }
                var fill = Self.raster(fillPath, embolden: embolden, limit: limit)
                guard fill != nil || boxed else { continue }
                if boxed {
                    // an opaque box behind each run in the outline colour, its shadow behind that
                    // (with no outline, only the shadow's): VSFilter's sizes, padded by the
                    // outline (a pixel at least) and scaled by `\fscx`/`\fscy` over again
                    let outlined = borderX > 0 || borderY > 0, shadowed = shadowX != 0 || shadowY != 0
                    if outlined || shadowed {
                        let padX = max(borderX * style.scaleX, 1) / scaleX, padY = max(borderY * style.scaleY, 1) / scaleY
                        let rect = CGRect(x: -padX, y: -Double(row.ascent) - padY, width: Double(piece.width) + 2 * padX,
                                          height: Double(row.ascent + row.descent) * style.scaleY + 2 * padY)
                        if let box = Self.raster(placement.map(CGPath(rect: rect, transform: nil)), limit: limit).map(soften) {
                            if outlined, style.outline.alpha < 255 { borders.append(Layer(mask: box, color: style.outline)) }
                            if shadowed { shadows.append(Layer(mask: box.offset(dx: shadowX, dy: shadowY), color: style.back)) }
                        }
                    }
                } else if borderX > 0 || borderY > 0 {
                    // turned lines are outlined before they're turned (the outline turns with them)
                    let outlinePath = placement.turned ? placement.outline(piece.path, borderX: borderX, borderY: borderY) : nil
                    let grown = outlinePath.flatMap { Self.raster(fillPath, embolden: embolden, also: $0, limit: limit) }
                        ?? Self.raster(fillPath, embolden: embolden, border: (borderX, borderY), limit: limit)
                    if let dilated = grown.map(soften) {
                        var hollow = dilated
                        if let fill { hollow.hollow(by: fill) }
                        if outlineShown { borders.append(Layer(mask: opaqueFill ? dilated : hollow, color: style.outline)) }
                        if casts, shadowX != 0 || shadowY != 0 {
                            shadows.append(Layer(mask: (fillInShadow ? dilated : hollow).offset(dx: shadowX, dy: shadowY), color: style.back))
                        }
                    }
                } else {
                    // no outline: the fill itself is softened, and casts the shadow
                    fill = fill.map(soften)
                    if let fill, fillInShadow, casts, shadowX != 0 || shadowY != 0 {
                        shadows.append(Layer(mask: fill.offset(dx: shadowX, dy: shadowY), color: style.back))
                    }
                }
                guard let fill else { continue }
                // the fill's softened too where it has no outline, or sits on a box
                let softFill = !(borderX > 0 || borderY > 0) || boxed
                if let sweep {
                    for (path, color) in [(sweep.primary, style.primary), (sweep.secondary, style.secondary)] {
                        if var part = Self.raster(fillPath, embolden: embolden, limit: limit, clip: path) {
                            if softFill { part = soften(part) }
                            fills.append(Layer(mask: part, color: color))
                        }
                    }
                } else {
                    // (with no outline it's softened already)
                    fills.append(Layer(mask: boxed ? soften(fill) : fill, color: fillColor))
                }
            }
            rowTop += Double(row.height)
        }

        var layers = boxes + shadows + borders + fills
        // the line's clip, over all of it
        if let clip = line.clip {
            switch clip {
            case .rect(let x1, let y1, let x2, let y2):
                let x0 = mapping.pictureX + x1 * scaleX, y0 = mapping.pictureY + y1 * scaleY
                let x3 = mapping.pictureX + x2 * scaleX, y3 = mapping.pictureY + y2 * scaleY
                for index in layers.indices {
                    layers[index].mask.clip(x0: x0, y0: y0, x1: x3, y1: y3, inverse: line.inverseClip)
                }
            case .drawing(let scale, let commands):
                let path = Self.path(ASSDrawing.elements(commands, scale: scale)) { point in
                    CGPoint(x: mapping.pictureX + point.x * scaleX, y: mapping.pictureY + point.y * scaleY)
                }
                let shape = Self.raster(path, limit: frameBounds)
                for index in layers.indices {
                    if let shape {
                        layers[index].mask.clip(by: shape, inverse: line.inverseClip)
                    } else if !line.inverseClip {
                        layers[index].mask = ASSMask(x: 0, y: 0, width: 0, height: 0)
                    }
                }
            }
        }
        // a banner's or scroll's band: nothing outside it, fading towards its edges
        if let band = placed.band {
            let (start, end, ramp) = band.across
                ? (mapping.pictureX + band.start * scaleX, mapping.pictureX + band.end * scaleX, band.ramp * scaleX)
                : (mapping.pictureY + band.start * scaleY, mapping.pictureY + band.end * scaleY, band.ramp * scaleY)
            for index in layers.indices { layers[index].mask.fade(across: band.across, from: start, to: end, ramp: ramp) }
        }
        return layers.compactMap { layer in
            guard layer.image == nil else { return layer.mask.isEmpty ? nil : layer }
            return layer.mask.trimmed().map { Layer(mask: $0, color: layer.color) }
        }
    }

    /// Where a run's outline goes: from its own space (x from its start, y down from its
    /// baseline, canvas units) to the frame's pixels, slanted (`\fax`, `\fay`) and turned in
    /// 3D about the line's origin when it asks, as VSFilter (and libass) transform it.
    private struct Placement {
        let local: CGPoint
        let scaleX: Double, scaleY: Double
        let picture: CGPoint
        /// Slanted or turned: not a plain scale and move.
        let turned: Bool
        /// The slants (canvas units): across about the run's top (its ascent above the
        /// baseline), down about its start; as the letters are widened, so the slant.
        let shearX: Double, shearY: Double, ascent: Double
        /// What it turns about (pixels): the origin less the shadow's offset, VSFilter's quirk.
        let pivot: CGPoint
        let pixelAspect: Double
        /// The camera's distance (pixels): see `ASSRenderer.cameraDistance`.
        let distance: Double
        let sinX: Double, cosX: Double, sinY: Double, cosY: Double, sinZ: Double, cosZ: Double

        init(local: CGPoint, origin: CGPoint, style: ASSTags.RunStyle, ascent: Double, scales: Scales, shadow: CGPoint,
             picture: CGPoint) {
            self.local = local
            scaleX = scales.x
            scaleY = scales.y
            self.picture = picture
            turned = style.isTransformed
            // a slant's in the letters' own proportions (`\fscx`/`\fscy`, and the canvas's stretch)
            let across = style.scaleX * scales.stretch, down = style.scaleY
            shearX = down != 0 ? style.shearX * across / down : 0
            shearY = across != 0 ? style.shearY * down / across : 0
            self.ascent = ascent
            pivot = CGPoint(x: Double(picture.x) + Double(origin.x) * scales.x - Double(shadow.x),
                            y: Double(picture.y) + Double(origin.y) * scales.y - Double(shadow.y))
            pixelAspect = scales.pixelAspect
            distance = ASSRenderer.cameraDistance * scales.videoY
            let radians = Double.pi / 180
            sinX = -sin(style.rotateX * radians)
            cosX = cos(style.rotateX * radians)
            sinY = sin(style.rotateY * radians)
            cosY = cos(style.rotateY * radians)
            sinZ = -sin(style.rotateZ * radians)
            cosZ = cos(style.rotateZ * radians)
        }

        /// A point in the run's space → the frame's pixels.
        func pixel(_ point: CGPoint) -> CGPoint {
            let px = Double(point.x), py = Double(point.y)
            let left = Double(picture.x) + Double(local.x) * scaleX, top = Double(picture.y) + Double(local.y) * scaleY
            guard turned else { return CGPoint(x: left + px * scaleX, y: top + py * scaleY) }
            // slanted in its own space, then turned about the pivot (in pixels, across as the
            // letters are drawn: before the picture's own aspect), then seen in perspective
            let sx = px + shearX * (py + ascent), sy = py + shearY * px
            let x1 = (left + sx * scaleX - Double(pivot.x)) / pixelAspect
            let y1 = top + sy * scaleY - Double(pivot.y)
            let x2 = x1 * cosZ - y1 * sinZ
            let y2 = x1 * sinZ + y1 * cosZ
            let y3 = y2 * cosX
            let z3 = y2 * sinX
            let x4 = x2 * cosY - z3 * sinY
            let z4 = x2 * sinY + z3 * cosY
            let depth = max(z4 + distance, 0.1)
            return CGPoint(x: Double(pivot.x) + x4 * distance / depth * pixelAspect, y: Double(pivot.y) + y3 * distance / depth)
        }

        func map(_ path: CGPath) -> CGPath {
            if !turned {
                var transform = CGAffineTransform(a: scaleX, b: 0, c: 0, d: scaleY,
                                                  tx: picture.x + local.x * scaleX, ty: picture.y + local.y * scaleY)
                return path.copy(using: &transform) ?? path
            }
            return ASSRenderer.mapped(path) { pixel($0) }
        }

        /// The outline `borderX` by `borderY` pixels round a run's path, drawn in the run's
        /// own space (before it's slanted and turned), then placed: the outline turns with it.
        func outline(_ path: CGPath, borderX: Double, borderY: Double) -> CGPath {
            // in the run's space the outline's an ellipse this wide and tall: stroked round in a
            // space squashed to make it a circle
            let wide = max(borderX / scaleX, 0.0001), tall = max(borderY / scaleY, 0.0001)
            var squash = CGAffineTransform(scaleX: 1, y: wide / tall)
            let squashed = path.copy(using: &squash) ?? path
            let stroke = squashed.copy(strokingWithWidth: 2 * wide, lineCap: .round, lineJoin: .round, miterLimit: 10)
            var unsquash = CGAffineTransform(scaleX: 1, y: tall / wide)
            return map(stroke.copy(using: &unsquash) ?? stroke)
        }
    }

    // MARK: Paths and masks

    /// The path with every point moved through `transform` (curves by their control points).
    static func mapped(_ path: CGPath, _ transform: (CGPoint) -> CGPoint) -> CGPath {
        let result = CGMutablePath()
        withoutActuallyEscaping(transform) { transform in
            path.applyWithBlock { pointer in
                let element = pointer.pointee
                switch element.type {
                case .moveToPoint: result.move(to: transform(element.points[0]))
                case .addLineToPoint: result.addLine(to: transform(element.points[0]))
                case .addQuadCurveToPoint: result.addQuadCurve(to: transform(element.points[1]), control: transform(element.points[0]))
                case .addCurveToPoint:
                    result.addCurve(to: transform(element.points[2]), control1: transform(element.points[0]), control2: transform(element.points[1]))
                case .closeSubpath: result.closeSubpath()
                @unknown default: break
                }
            }
        }
        return result
    }

    /// A drawing's shapes as a path, each point through `transform`.
    static func path(_ elements: [ASSDrawing.Element], _ transform: (CGPoint) -> CGPoint) -> CGPath {
        let path = CGMutablePath()
        var open = false
        func point(_ point: ASSDrawing.Point) -> CGPoint { transform(CGPoint(x: point.x, y: point.y)) }
        for element in elements {
            switch element {
            case .move(let target):
                if open { path.closeSubpath() }
                path.move(to: point(target))
                open = true
            case .line(let target): path.addLine(to: point(target))
            case .cubic(let c1, let c2, let end): path.addCurve(to: point(end), control1: point(c1), control2: point(c2))
            case .close:
                if open { path.closeSubpath() }
                open = false
            }
        }
        return path
    }

    /// A path (frame pixels) drawn into a coverage mask: filled, made bolder by a stroke
    /// `embolden` wide, or grown by an outline `border` thick each way, or with `also` (an
    /// outline already drawn round it) filled as well; only inside `clip`, and no further out
    /// than `limit`. Nil if nothing's covered.
    static func raster(_ path: CGPath, embolden: CGFloat = 0, border: (x: Double, y: Double)? = nil, also: CGPath? = nil,
                       limit: CGRect, clip: CGPath? = nil) -> ASSMask? {
        var bounds = path.boundingBoxOfPath
        if let also { bounds = bounds.union(also.boundingBoxOfPath) }
        guard !bounds.isNull, !bounds.isInfinite else { return nil }
        let grow = CGFloat(max(border?.x ?? 0, border?.y ?? 0)) + embolden / 2 + 2
        var box = bounds.insetBy(dx: -grow, dy: -grow).intersection(limit)
        if let clip { box = box.intersection(clip.boundingBoxOfPath.insetBy(dx: -1, dy: -1)) }
        guard !box.isNull else { return nil }
        box = box.integral
        let width = Int(box.width), height = Int(box.height)
        guard width > 0, height > 0, width * height < 64_000_000,
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
        else { return nil }
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        context.translateBy(x: -box.minX, y: -box.minY)
        context.setShouldAntialias(true)
        context.setFillColor(gray: 1, alpha: 1)
        context.setStrokeColor(gray: 1, alpha: 1)
        context.setLineJoin(.round)
        context.setLineCap(.round)
        if let clip {
            context.addPath(clip)
            context.clip()
        }
        if let also {
            // the path and its outline, each filled (made bolder alike)
            for shape in [path, also] {
                context.addPath(shape)
                if embolden > 0 {
                    context.setLineWidth(embolden)
                    context.drawPath(using: .fillStroke)
                } else {
                    context.fillPath(using: .winding)
                }
            }
        } else if let border, border.x > 0 || border.y > 0 {
            // an outline thicker one way than the other: drawn in a squashed space
            let thickX = max(border.x, 0.01), ratio = max(border.y, 0.01) / thickX
            if abs(ratio - 1) > 0.01 {
                var squash = CGAffineTransform(scaleX: 1, y: 1 / ratio)
                context.scaleBy(x: 1, y: ratio)
                if let squashed = path.copy(using: &squash) { context.addPath(squashed) }
            } else {
                context.addPath(path)
            }
            context.setLineWidth(CGFloat(2 * thickX) + embolden)
            context.drawPath(using: .fillStroke)
        } else if embolden > 0 {
            context.addPath(path)
            context.setLineWidth(embolden)
            context.drawPath(using: .fillStroke)
        } else {
            context.addPath(path)
            context.fillPath(using: .winding)
        }
        guard let data = context.data else { return nil }
        let bytesPerRow = context.bytesPerRow
        let source = data.assumingMemoryBound(to: UInt8.self)
        var pixels = [UInt8](repeating: 0, count: width * height)
        var any = false
        pixels.withUnsafeMutableBufferPointer { target in
            for row in 0..<height {
                let from = source + row * bytesPerRow
                for column in 0..<width {
                    let value = from[column]
                    target[row * width + column] = value
                    if value != 0 { any = true }
                }
            }
        }
        guard any else { return nil }
        return ASSMask(x: Int(box.minX), y: Int(box.minY), width: width, height: height, pixels: pixels)
    }

    /// A colour glyph (an emoji) drawn as the picture it is, where its run puts it (turns and
    /// slants followed as far as a flat transform can), in premultiplied RGBA.
    private static func picture(_ glyph: ASSTypesetter.ColorGlyph, placement: Placement, limit: CGRect)
        -> (x: Int, y: Int, width: Int, height: Int, pixels: [UInt8])? {
        let origin = placement.pixel(.zero), across = placement.pixel(CGPoint(x: 1, y: 0)), down = placement.pixel(CGPoint(x: 0, y: 1))
        let toFrame = CGAffineTransform(a: across.x - origin.x, b: across.y - origin.y, c: down.x - origin.x, d: down.y - origin.y,
                                        tx: origin.x, ty: origin.y)
        let transform = CGAffineTransform(a: glyph.scaleX, b: 0, c: 0, d: -glyph.scaleY, tx: glyph.position.x, ty: glyph.position.y)
            .concatenating(toFrame)
        var symbol = glyph.glyph
        let bounds = CTFontGetBoundingRectsForGlyphs(glyph.font, .default, &symbol, nil, 1)
        var box = bounds.insetBy(dx: -1, dy: -1).applying(transform).intersection(limit)
        guard !box.isNull, !box.isEmpty else { return nil }
        box = box.integral
        let width = Int(box.width), height = Int(box.height)
        guard width > 0, height > 0, width * height < 16_000_000,
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        context.translateBy(x: -box.minX, y: -box.minY)
        context.concatenate(transform)
        var position = CGPoint.zero
        CTFontDrawGlyphs(glyph.font, &symbol, &position, 1, context)
        guard let data = context.data else { return nil }
        let bytesPerRow = context.bytesPerRow, source = data.assumingMemoryBound(to: UInt8.self)
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        pixels.withUnsafeMutableBufferPointer { target in
            for row in 0..<height {
                let from = source + row * bytesPerRow
                for byte in 0..<(width * 4) { target[row * width * 4 + byte] = from[byte] }
            }
        }
        return (Int(box.minX), Int(box.minY), width, height, pixels)
    }

    /// Blended pixels → an image, with where it goes.
    private static func image(_ composed: (x: Int, y: Int, width: Int, height: Int, pixels: [UInt8])?) -> Frame? {
        guard let composed,
              let provider = CGDataProvider(data: Data(composed.pixels) as CFData),
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let image = CGImage(width: composed.width, height: composed.height, bitsPerComponent: 8, bitsPerPixel: 32,
                                  bytesPerRow: composed.width * 4, space: space,
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
        else { return nil }
        return Frame(image: image, rect: CGRect(x: composed.x, y: composed.y, width: composed.width, height: composed.height))
    }
}
