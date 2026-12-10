import CoreGraphics
import Foundation
// only this file sees libass (nothing outside it, the tests included, needs its module)
private import SwiftLibass

/// ASS subtitles drawn by libass: the renderer mpv, VLC and the web's players (JASSUB, as on
/// miruro.to) use, so a line looks as its typesetter made it: every override tag (\t
/// transforms, \clip and \iclip, vector drawings, karaoke, \frx/\fry/\frz with \org, \fax/\fay,
/// \blur and \be, \move, \fad), fonts the file embeds, collisions, wrapping styles, right-to-left
/// text and shaping. Fonts come from the phone through CoreText, a stand-in for one it doesn't
/// have, and fallbacks for characters a font lacks (Japanese, signs).
///
/// libass works on one serial queue (it isn't thread-safe). Each frame, it says whether
/// anything changed since the last; when it did, its glyph, outline and shadow masks are
/// blended into one premultiplied RGBA image, with where it goes.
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

    private let queue = DispatchQueue(label: "dev.sciroo.libass", qos: .userInteractive)
    private let library: OpaquePointer
    private let renderer: OpaquePointer
    private let track: UnsafeMutablePointer<ASS_Track>
    private var frameSize = (width: Int32(0), height: Int32(0))
    private var storageSize = (width: Int32(0), height: Int32(0))
    private var margins = (top: Int32(0), bottom: Int32(0), left: Int32(0), right: Int32(0))
    private var options = Options()
    private var last: Frame?

    /// The font for a style whose own the phone doesn't have.
    static let standInFamily = "Helvetica Neue"

    /// Reads the file (nil if libass can't, or it has no events).
    init?(content: String) {
        guard let library = ass_library_init() else { return nil }
        // fonts the file carries ([Fonts]) are used as it names them
        ass_set_extract_fonts(library, 1)
        guard let renderer = ass_renderer_init(library) else {
            ass_library_done(library)
            return nil
        }
        ass_set_fonts(renderer, nil, Self.standInFamily, Int32(ASS_FONTPROVIDER_CORETEXT.rawValue), nil, 1)
        // dialogue stays on the picture, not in the bars beside it
        ass_set_use_margins(renderer, 0)
        // the text size asked for goes to dialogue, not signs
        ass_set_selective_style_override_enabled(renderer, Int32(ASS_OVERRIDE_BIT_SELECTIVE_FONT_SCALE.rawValue))
        var bytes = Array(content.utf8CString)
        let track = bytes.withUnsafeMutableBufferPointer { buffer in
            ass_read_memory(library, buffer.baseAddress, buffer.count - 1, nil)
        }
        guard let track, track.pointee.n_events > 0 else {
            if let track { ass_free_track(track) }
            ass_renderer_done(renderer)
            ass_library_done(library)
            return nil
        }
        self.library = library
        self.renderer = renderer
        self.track = track
    }

    // nothing can be drawing now (a render in flight holds the renderer), and the last
    // release can come at the end of one, on the queue itself: free straight away
    deinit {
        ass_free_track(track)
        ass_renderer_done(renderer)
        ass_library_done(library)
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

    private func draw(at seconds: Double, frame: CGSize, picture: CGRect?, storage: CGSize, options: Options) -> Result {
        let width = Int32(frame.width.rounded()), height = Int32(frame.height.rounded())
        guard width > 0, height > 0, seconds.isFinite else { return Result(frame: nil, changed: last != nil) }
        var resized = false
        if (width, height) != frameSize {
            ass_set_frame_size(renderer, width, height)
            frameSize = (width, height)
            resized = true
        }
        // how far the picture's edges are inside the frame (negative: cut off by it)
        let picture = picture ?? CGRect(origin: .zero, size: frame)
        let edges = (top: Int32(picture.minY.rounded()), bottom: Int32((frame.height - picture.maxY).rounded()),
                     left: Int32(picture.minX.rounded()), right: Int32((frame.width - picture.maxX).rounded()))
        if edges != margins {
            ass_set_margins(renderer, edges.top, edges.bottom, edges.left, edges.right)
            margins = edges
            resized = true
        }
        let videoWidth = Int32(storage.width.rounded()), videoHeight = Int32(storage.height.rounded())
        if videoWidth > 0, videoHeight > 0, (videoWidth, videoHeight) != storageSize {
            ass_set_storage_size(renderer, videoWidth, videoHeight)
            storageSize = (videoWidth, videoHeight)
            resized = true
        }
        if options != self.options {
            ass_set_font_scale(renderer, options.textScale)
            ass_set_line_position(renderer, min(max(options.lift, 0), 100))
            self.options = options
            resized = true
        }
        var changed: Int32 = 0
        let images = ass_render_frame(renderer, track, Int64((seconds * 1000).rounded()), &changed)
        guard changed != 0 || resized else { return Result(frame: last, changed: false) }
        last = images.flatMap(Self.compose)
        return Result(frame: last, changed: true)
    }

    /// libass's masks (each a glyph run's fill, outline or shadow, in one colour) blended in
    /// order into one premultiplied RGBA image over their bounds.
    private static func compose(_ first: UnsafeMutablePointer<ASS_Image>) -> Frame? {
        var minX = Int.max, minY = Int.max, maxX = Int.min, maxY = Int.min
        var node: UnsafeMutablePointer<ASS_Image>? = first
        while let image = node {
            let part = image.pointee
            if part.w > 0, part.h > 0 {
                minX = min(minX, Int(part.dst_x))
                minY = min(minY, Int(part.dst_y))
                maxX = max(maxX, Int(part.dst_x + part.w))
                maxY = max(maxY, Int(part.dst_y + part.h))
            }
            node = part.next
        }
        guard minX < maxX, minY < maxY else { return nil }
        let width = maxX - minX, height = maxY - minY, bytesPerRow = width * 4
        var pixels = [UInt8](repeating: 0, count: bytesPerRow * height)
        pixels.withUnsafeMutableBufferPointer { buffer in
            guard let base = buffer.baseAddress else { return }
            node = first
            while let image = node {
                let part = image.pointee
                node = part.next
                guard part.w > 0, part.h > 0, let bitmap = part.bitmap else { continue }
                // RGBA, the A being how see-through (0 opaque)
                let red = Int((part.color >> 24) & 0xFF), green = Int((part.color >> 16) & 0xFF)
                let blue = Int((part.color >> 8) & 0xFF), opacity = 255 - Int(part.color & 0xFF)
                guard opacity > 0 else { continue }
                let left = Int(part.dst_x) - minX, top = Int(part.dst_y) - minY
                let stride = Int(part.stride), columns = Int(part.w)
                for row in 0..<Int(part.h) {
                    let source = bitmap + row * stride
                    var target = base + (top + row) * bytesPerRow + left * 4
                    for column in 0..<columns {
                        let coverage = Int(source[column])
                        if coverage != 0 {
                            let alpha = coverage * opacity / 255, rest = 255 - alpha
                            target[0] = UInt8((red * alpha + Int(target[0]) * rest) / 255)
                            target[1] = UInt8((green * alpha + Int(target[1]) * rest) / 255)
                            target[2] = UInt8((blue * alpha + Int(target[2]) * rest) / 255)
                            target[3] = UInt8(alpha + Int(target[3]) * rest / 255)
                        }
                        target += 4
                    }
                }
            }
        }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData),
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                                  bytesPerRow: bytesPerRow, space: space,
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
        else { return nil }
        return Frame(image: image, rect: CGRect(x: minX, y: minY, width: width, height: height))
    }
}
