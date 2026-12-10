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

    /// A mask in its colour, before the line's fade.
    private struct Layer {
        var mask: ASSMask
        var color: ASSScript.Color
    }

    private struct Placed {
        var event: ASSScript.Event
        var line: ASSTags.Line
        var block: ASSTypesetter.Block
        var layoutKey: LayoutKey
        var x: Double, y: Double
        var anchorX: Double, anchorY: Double
        var direction: Int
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
    /// The 3D camera's distance (canvas units), as VSFilter's.
    fileprivate static let cameraDistance = 20000.0

    /// Reads the file (nil if it isn't ASS, or has no lines).
    init?(content: String) {
        guard let script = ASSScript(content), !script.events.isEmpty else { return nil }
        self.script = script
        items = script.events.map { ASSTags.items($0.text) }
        fonts = ASSFontLibrary(embedded: script.fonts)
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
            if !line.line.isPositioned {
                requests.append(ASSCollisions.Request(event: index, layer: line.event.layer,
                                                      rect: .init(x0: line.x, y0: line.y, x1: line.x + Double(line.block.width),
                                                                  y1: line.y + Double(line.block.height)),
                                                      direction: line.direction))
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

        var layers: [ASSMask.Layer] = []
        for entry in ordered {
            for layer in entry.layers {
                var color = layer.color
                color.alpha = ASSTags.faded(color.alpha, by: entry.fade)
                layers.append(ASSMask.Layer(mask: layer.mask, color: color))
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
        let scaleX = mapping.pictureWidth / script.playResX, scaleY = mapping.pictureHeight / script.playResY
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
        var stretch = 1.0
        if let layoutX = script.layoutResX, let layoutY = script.layoutResY {
            stretch = (scaleY / scaleX) * (layoutX / script.playResX) / (layoutY / script.playResY)
        }
        let layoutKey = LayoutKey(segments: line.segments, wrapWidth: Int((wrapWidth * 4).rounded()), wrapStyle: line.wrapStyle,
                                  stretch: stretch)
        let block: ASSTypesetter.Block
        if let cached = layouts[index], cached.key == layoutKey {
            block = cached.block
        } else {
            block = ASSTypesetter.layout(line.segments, fonts: fonts, wrapWidth: CGFloat(wrapWidth), wrapStyle: line.wrapStyle,
                                         stretch: CGFloat(stretch))
            layouts[index] = (layoutKey, block)
        }
        guard !block.rows.isEmpty else { return nil }

        let width = Double(block.width), height = Double(block.height)
        let column = (line.alignment - 1) % 3
        let row = line.alignment >= 7 ? 0 : line.alignment >= 4 ? 1 : 2 // top, middle, bottom
        var x: Double, y: Double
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
            case 0: y = area.minY + line.marginV
            case 1: y = area.midY - height / 2
            default: y = area.maxY - line.marginV - height - options.lift / 100 * area.height
            }
        }
        return Placed(event: event, line: line, block: block, layoutKey: layoutKey, x: x, y: y,
                      anchorX: x + [0, width / 2, width][column], anchorY: y + [0, height / 2, height][row],
                      direction: row == 0 ? 1 : -1)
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
        let scaleX = mapping.pictureWidth / script.playResX, scaleY = mapping.pictureHeight / script.playResY
        // outlines and shadows: with the canvas, or in the video's own pixels
        let borderScaleX = script.scaledBorderAndShadow ? scaleX : mapping.pictureWidth / mapping.storageWidth
        let borderScaleY = script.scaledBorderAndShadow ? scaleY : mapping.pictureHeight / mapping.storageHeight
        let edgeScale = mapping.pictureHeight / mapping.storageHeight
        let origin = line.origin ?? (placed.anchorX, placed.anchorY)
        let frameBounds = CGRect(x: 0, y: 0, width: mapping.frameWidth, height: mapping.frameHeight)

        var shadows: [Layer] = [], borders: [Layer] = [], fills: [Layer] = []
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
                let placement = Placement(local: CGPoint(x: rowX + Double(piece.x), y: baseline), origin: CGPoint(x: origin.x, y: origin.y),
                                      style: style, scaleX: scaleX, scaleY: scaleY,
                                      picture: CGPoint(x: mapping.pictureX, y: mapping.pictureY))
                let fillPath = placement.map(piece.path)
                let borderX = min(style.borderX * borderScaleX, 1000), borderY = min(style.borderY * borderScaleY, 1000)
                // within reason, whatever the file says
                let shadowX = Int(min(max(style.shadowX * borderScaleX, -4000), 4000).rounded())
                let shadowY = Int(min(max(style.shadowY * borderScaleY, -4000), 4000).rounded())
                let sigma = min(style.blur * borderScaleY, 100)
                let passes = style.edgeBlur > 0 ? min(max(Int(min(style.edgeBlur * edgeScale, 1000).rounded()), 1), 100) : 0
                let spread = Int((sigma * 3).rounded(.up)) + passes + 2
                let limit = frameBounds.insetBy(dx: -CGFloat(spread + abs(shadowX)), dy: -CGFloat(spread + abs(shadowY)))
                let embolden = piece.embolden * CGFloat(scaleY)
                func soften(_ mask: ASSMask) -> ASSMask { mask.edgeBlurred(times: passes).gaussianBlurred(sigma: sigma) }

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
                        let split = extent.start + (extent.end - extent.start) * CGFloat(progress) - piece.x
                        if split <= 0 {
                            fillColor = style.secondary
                        } else if split < piece.width {
                            let tall = (row.ascent + row.descent) * 3
                            let reach = piece.width + tall
                            sweep = (placement.map(CGPath(rect: CGRect(x: -reach, y: -tall, width: split + reach, height: 2 * tall), transform: nil)),
                                     placement.map(CGPath(rect: CGRect(x: split, y: -tall, width: reach, height: 2 * tall), transform: nil)))
                        }
                    }
                }

                let boxed = style.borderStyle == 3 || style.borderStyle == 4
                // VSFilter's rules: an outline keeps what's under an opaque fill (no seam between
                // them) unless the line's fading; a shadow takes in the fill unless it's invisible
                let opaqueFill = style.primary.alpha == 0 && style.secondary.alpha == 0 && line.fade == 0
                let fillInShadow = style.primary.alpha != 255 || boxed || segment.karaoke.map { $0.kind != .instant } == true
                var fill = Self.raster(fillPath, embolden: embolden, limit: limit)
                guard fill != nil || boxed else { continue }
                if boxed {
                    // an opaque box in the outline colour behind each run, its shadow behind that
                    let padX = borderX / scaleX, padY = borderY / scaleY
                    let rect = CGRect(x: -padX, y: -Double(row.ascent) - padY, width: Double(piece.width) + 2 * padX,
                                      height: Double(row.ascent + row.descent) + 2 * padY)
                    if let box = Self.raster(placement.map(CGPath(rect: rect, transform: nil)), limit: limit).map(soften) {
                        if style.outline.alpha < 255 { borders.append(Layer(mask: box, color: style.outline)) }
                        if shadowX != 0 || shadowY != 0 { shadows.append(Layer(mask: box.offset(dx: shadowX, dy: shadowY), color: style.back)) }
                    }
                } else if borderX > 0 || borderY > 0 {
                    if let dilated = Self.raster(fillPath, embolden: embolden, border: (borderX, borderY), limit: limit).map(soften) {
                        var hollow = dilated
                        if let fill { hollow.subtract(fill) }
                        if outlineShown { borders.append(Layer(mask: opaqueFill ? dilated : hollow, color: style.outline)) }
                        if shadowX != 0 || shadowY != 0 {
                            shadows.append(Layer(mask: (fillInShadow ? dilated : hollow).offset(dx: shadowX, dy: shadowY), color: style.back))
                        }
                    }
                } else {
                    // no outline: the fill itself is softened, and casts the shadow
                    fill = fill.map(soften)
                    if let fill, fillInShadow, shadowX != 0 || shadowY != 0 {
                        shadows.append(Layer(mask: fill.offset(dx: shadowX, dy: shadowY), color: style.back))
                    }
                }
                guard let fill else { continue }
                let softFill = !(borderX > 0 || borderY > 0) && !boxed
                if let sweep {
                    for (path, color) in [(sweep.primary, style.primary), (sweep.secondary, style.secondary)] {
                        if var part = Self.raster(fillPath, embolden: embolden, limit: limit, clip: path) {
                            if softFill { part = soften(part) }
                            fills.append(Layer(mask: part, color: color))
                        }
                    }
                } else {
                    fills.append(Layer(mask: fill, color: fillColor))
                }
            }
            rowTop += Double(row.height)
        }

        var layers = shadows + borders + fills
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
        return layers.compactMap { layer in layer.mask.trimmed().map { Layer(mask: $0, color: layer.color) } }
    }

    /// Where a run's outline goes: from its own space (x from its start, y down from its
    /// baseline, canvas units) to the frame's pixels, through the line's 3D turn and slant
    /// about its origin when it has one.
    private struct Placement {
        let local: CGPoint
        let origin: CGPoint
        let scaleX: Double, scaleY: Double
        let picture: CGPoint
        let turned: Bool
        let shearX: Double, shearY: Double
        let sinX: Double, cosX: Double, sinY: Double, cosY: Double, sinZ: Double, cosZ: Double

        init(local: CGPoint, origin: CGPoint, style: ASSTags.RunStyle, scaleX: Double, scaleY: Double, picture: CGPoint) {
            self.local = local
            self.origin = origin
            self.scaleX = scaleX
            self.scaleY = scaleY
            self.picture = picture
            turned = style.isTransformed
            shearX = style.shearX
            shearY = style.shearY
            let radians = Double.pi / 180
            sinX = -sin(style.rotateX * radians)
            cosX = cos(style.rotateX * radians)
            sinY = sin(style.rotateY * radians)
            cosY = cos(style.rotateY * radians)
            sinZ = -sin(style.rotateZ * radians)
            cosZ = cos(style.rotateZ * radians)
        }

        /// A point in the run's space → the canvas (VSFilter's transform: slant,
        /// turn about z, then x, then y, then perspective).
        func canvas(_ point: CGPoint) -> CGPoint {
            guard turned else { return CGPoint(x: local.x + point.x, y: local.y + point.y) }
            let shiftX = Double(local.x - origin.x), shiftY = Double(local.y - origin.y)
            let px = Double(point.x), py = Double(point.y)
            let x1 = px + shearX * py + shiftX
            let y1 = shearY * px + py + shiftY
            let x2 = x1 * cosZ - y1 * sinZ
            let y2 = x1 * sinZ + y1 * cosZ
            let y3 = y2 * cosX
            let z3 = y2 * sinX
            let x4 = x2 * cosY - z3 * sinY
            let z4 = x2 * sinY + z3 * cosY
            let distance = ASSRenderer.cameraDistance
            let depth = max(z4 + distance, 1)
            return CGPoint(x: Double(origin.x) + x4 * distance / depth, y: Double(origin.y) + y3 * distance / depth)
        }

        func map(_ path: CGPath) -> CGPath {
            if !turned {
                var transform = CGAffineTransform(a: scaleX, b: 0, c: 0, d: scaleY,
                                                  tx: picture.x + local.x * scaleX, ty: picture.y + local.y * scaleY)
                return path.copy(using: &transform) ?? path
            }
            return ASSRenderer.mapped(path) { point in
                let onCanvas = canvas(point)
                return CGPoint(x: picture.x + onCanvas.x * scaleX, y: picture.y + onCanvas.y * scaleY)
            }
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
    /// `embolden` wide, or grown by an outline `border` thick each way; only inside `clip`,
    /// and no further out than `limit`. Nil if nothing's covered.
    static func raster(_ path: CGPath, embolden: CGFloat = 0, border: (x: Double, y: Double)? = nil, limit: CGRect,
                       clip: CGPath? = nil) -> ASSMask? {
        let bounds = path.boundingBoxOfPath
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
        if let border, border.x > 0 || border.y > 0 {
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
