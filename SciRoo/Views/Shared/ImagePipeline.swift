import ImageIO
import SwiftUI
import UIKit

/// Loads artwork once, downsampled to the size it's shown at. `AsyncImage` decodes the full
/// image: a 1280-pixel banner for a 120-point poster costs megabytes of memory and frame time
/// while scrolling. Here images are decoded off the main thread with ImageIO at the pixel size
/// needed, kept in a memory cache (and the shared URL cache on disk), and a second request for
/// the same image waits for the first.
nonisolated final class ImagePipeline: @unchecked Sendable {
    static let shared = ImagePipeline()

    /// A decoded image, passed between threads.
    final class Box: @unchecked Sendable {
        let image: UIImage
        init(_ image: UIImage) { self.image = image }
    }

    private let memory = NSCache<NSString, Box>()
    private let session: URLSession
    private let lock = NSLock()
    private var running: [String: Task<Box?, Never>] = [:]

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

    func cached(_ url: URL, pixels: Int) -> UIImage? {
        memory.object(forKey: key(url, pixels))?.image
    }

    func image(_ url: URL, pixels: Int) async -> UIImage? {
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
        }
        return box?.image
    }

    /// Decodes at most `maxPixels` on the longer side (WebP, JPEG and PNG alike).
    static func downsample(_ data: Data, maxPixels: Int) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary)
        else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixels,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: image)
    }

    private func key(_ url: URL, _ pixels: Int) -> NSString {
        "\(url.absoluteString)#\(pixels)" as NSString
    }
}

/// A remote image filling its frame, loaded through `ImagePipeline` at the size it's shown.
struct RemoteImage<Placeholder: View, Failure: View>: View {
    let url: URL?
    @ViewBuilder var placeholder: () -> Placeholder
    @ViewBuilder var failure: () -> Failure

    @Environment(\.displayScale) private var displayScale
    @State private var side: CGFloat = 0
    @State private var image: UIImage?
    @State private var failed = false

    private var pixels: Int { ImagePipeline.bucket(forPixels: side * displayScale) }

    var body: some View {
        Color.clear
            .overlay {
                if let shown = image ?? cachedImage {
                    Image(uiImage: shown)
                        .resizable()
                        .scaledToFill()
                        .transition(.opacity)
                } else if url == nil || failed {
                    failure()
                } else {
                    placeholder()
                }
            }
            .onGeometryChange(for: CGFloat.self) { max($0.size.width, $0.size.height).settled } action: { side = $0 }
            .task(id: LoadKey(url: url, pixels: side > 0 ? pixels : 0)) {
                guard let url, side > 0 else { return }
                if let hit = ImagePipeline.shared.cached(url, pixels: pixels) {
                    image = hit
                    return
                }
                let loaded = await ImagePipeline.shared.image(url, pixels: pixels)
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.2)) {
                    image = loaded
                    failed = loaded == nil
                }
            }
    }

    /// Already in memory (scrolling back): shown on the first frame, no placeholder flash.
    private var cachedImage: UIImage? {
        guard let url, side > 0 else { return nil }
        return ImagePipeline.shared.cached(url, pixels: pixels)
    }

    private struct LoadKey: Equatable {
        let url: URL?
        let pixels: Int
    }
}
