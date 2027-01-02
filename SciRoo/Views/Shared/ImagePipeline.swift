import CoreImage
import ImageIO
import SwiftUI

/// Loads artwork once, downsampled to the size it's shown at. `AsyncImage` decodes the full
/// image: a 1280-pixel banner for a 120-point poster costs megabytes of memory and frame time
/// while scrolling. Here images are decoded off the main thread with ImageIO at the pixel size
/// needed, kept in a memory cache (and the shared URL cache on disk), and a second request for
/// the same image waits for the first.
nonisolated final class ImagePipeline: @unchecked Sendable {
    static let shared = ImagePipeline()

    /// A decoded image, passed between threads.
    final class Box: @unchecked Sendable {
        let image: PlatformImage
        init(_ image: PlatformImage) { self.image = image }
    }

    private let memory = NSCache<NSString, Box>()
    private let session: URLSession
    private let lock = NSLock()
    private var running: [String: Task<Box?, Never>] = [:]
    /// The last size kept of each picture, and which have been softened.
    private var sizes: [URL: String] = [:]
    private var softs: Set<URL> = []

    init() {
        memory.totalCostLimit = 96 << 20 // decoded bytes
        let configuration = URLSessionConfiguration.default
        configuration.urlCache = .shared
        configuration.requestCachePolicy = .returnCacheDataElseLoad
        configuration.httpMaximumConnectionsPerHost = 6
        configuration.httpAdditionalHeaders = ["User-Agent": SafariHTTPClient.userAgent]
        session = URLSession(configuration: configuration)
    }

    /// Sizes snap to steps, so nearby sizes share a cached image.
    static func bucket(forPixels pixels: CGFloat) -> Int {
        let step: CGFloat = 160
        return Int(max(step, (pixels / step).rounded(.up) * step))
    }

    func cached(_ url: URL, pixels: Int) -> PlatformImage? {
        memory.object(forKey: key(url, pixels))?.image
    }

    /// Whatever size of it is in memory: something to show on the very first frame.
    func anyCached(_ url: URL) -> PlatformImage? {
        guard let key = lock.withLock({ sizes[url] }) else { return nil }
        return memory.object(forKey: key as NSString)?.image
    }

    /// Only its colours: a few dozen pixels, blurred once here. Stretched over half the screen
    /// it's the same as blurring it there, which costs a pass over all of that every frame.
    func softened(_ url: URL) async -> PlatformImage? {
        let key = "\(url.absoluteString)#soft"
        if let hit = memory.object(forKey: key as NSString) { return hit.image }
        guard let image = await image(url, pixels: 160) else { return nil }
        let box = await Task.detached(priority: .userInitiated) { Self.soften(image).map(Box.init) }.value
        if let box {
            memory.setObject(box, forKey: key as NSString, cost: 64 * 64 * 4)
            lock.withLock { _ = softs.insert(url) }
        }
        return box?.image
    }

    func cachedSoft(_ url: URL) -> PlatformImage? {
        lock.withLock { softs.contains(url) } ? memory.object(forKey: "\(url.absoluteString)#soft" as NSString)?.image : nil
    }

    private static let drawing = CIContext(options: [.cacheIntermediates: false])

    private static func soften(_ image: PlatformImage) -> PlatformImage? {
        guard let picture = image.cgImage else { return nil }
        let small = CIImage(cgImage: picture).transformed(by: CGAffineTransform(scaleX: 64 / CGFloat(picture.width), y: 64 / CGFloat(picture.width)))
        let soft = small.clampedToExtent().applyingGaussianBlur(sigma: 7)
            .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 1.35]).cropped(to: small.extent)
        return drawing.createCGImage(soft, from: small.extent).map { PlatformImage(cgImage: $0) }
    }

    func image(_ url: URL, pixels: Int) async -> PlatformImage? {
        let key = key(url, pixels)
        if let hit = memory.object(forKey: key) { return hit.image }
        let task = lock.withLock { () -> Task<Box?, Never> in
            if let task = running[key as String] { return task }
            let task = Task.detached(priority: .userInitiated) { [session] () -> Box? in
                guard let (data, response) = try? await session.data(from: url),
                      (response as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? true,
                      let image = Self.downsample(data, maxPixels: pixels)
                else { return nil }
                return Box(image)
            }
            running[key as String] = task
            return task
        }
        let box = await task.value
        lock.withLock { running[key as String] = nil }
        if let box {
            let cost = Int(box.image.size.width * box.image.size.height * box.image.scale * box.image.scale * 4)
            memory.setObject(box, forKey: key, cost: cost)
            lock.withLock { sizes[url] = key as String }
        }
        return box?.image
    }

    /// Decodes at most `maxPixels` on the longer side (WebP, JPEG and PNG alike).
    static func downsample(_ data: Data, maxPixels: Int) -> PlatformImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary)
        else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixels,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return PlatformImage(cgImage: image)
    }

    private func key(_ url: URL, _ pixels: Int) -> NSString {
        "\(url.absoluteString)#\(pixels)" as NSString
    }
}

/// A remote image filling its frame, loaded through `ImagePipeline` at the size it's shown. One
/// that's in memory is there on the first frame; one that has to come fades in where it belongs,
/// and nothing but its own fading is animated: not the row it's in, nor the rows made meanwhile.
struct RemoteImage<Placeholder: View, Failure: View>: View {
    let url: URL?
    @ViewBuilder var placeholder: () -> Placeholder
    @ViewBuilder var failure: () -> Failure

    @Environment(\.displayScale) private var displayScale
    @State private var side: CGFloat = 0
    /// The last picture shown and whose it is: another takes its place once it's in, not before.
    @State private var last: Shown?
    @State private var failed: URL?
    /// It came after the view did: it fades in.
    @State private var cameLate = false

    private struct Shown: Equatable {
        let url: URL
        let image: PlatformImage
    }

    private var pixels: Int { ImagePipeline.bucket(forPixels: side * displayScale) }

    private var shown: Shown? {
        guard let url else { return nil }
        if let last, last.url == url { return last }
        if let kept = ImagePipeline.shared.anyCached(url) { return Shown(url: url, image: kept) }
        return failed == url ? nil : last
    }

    var body: some View {
        let shown = shown
        Color.clear
            .overlay {
                if shown == nil || cameLate {
                    if url == nil || (failed == url && shown == nil) { failure() } else { placeholder() }
                }
            }
            .overlay {
                if let shown { Image(platform: shown.image).resizable().scaledToFill().id(shown.url).transition(.opacity) }
            }
            .animation(cameLate ? .easeOut(duration: 0.22) : nil, value: shown?.url)
            .geometryGroup()
            .onGeometryChange(for: CGFloat.self) { max($0.size.width, $0.size.height).settled } action: { side = $0 }
            .task(id: LoadKey(url: url, pixels: side > 0 ? pixels : 0)) {
                guard let url, side > 0 else { return }
                if let hit = ImagePipeline.shared.cached(url, pixels: pixels) {
                    last = Shown(url: url, image: hit)
                    return
                }
                let loaded = await ImagePipeline.shared.image(url, pixels: pixels)
                guard !Task.isCancelled else { return }
                if shown?.url != url { cameLate = true }
                if let loaded { last = Shown(url: url, image: loaded) } else { failed = url }
            }
    }

    private struct LoadKey: Equatable {
        let url: URL?
        let pixels: Int
    }
}

/// A picture's colours, spread softly over a space (see `ImagePipeline.softened`).
struct SoftImage: View {
    let url: URL?
    @State private var image: PlatformImage?

    var body: some View {
        let shown = image ?? url.flatMap(ImagePipeline.shared.cachedSoft)
        Color.clear
            .overlay {
                if let shown {
                    Image(platform: shown).resizable().interpolation(.high).scaledToFill()
                        .id(url)
                        .transition(.opacity)
                }
            }
            .clipped()
            .animation(.easeInOut(duration: 0.45), value: shown)
            .geometryGroup()
            .task(id: url) {
                guard let url else { return image = nil }
                let soft = await ImagePipeline.shared.softened(url)
                if !Task.isCancelled { image = soft }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
