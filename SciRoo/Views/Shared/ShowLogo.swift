import SwiftUI

// MARK: - A show's name as its titles draw it

/// The series' own logo; its name in words when it has none (or hasn't come in a moment).
struct ShowLogo: View {
    let url: URL?
    let title: String
    var room = CGSize(width: 400, height: 130)
    var textSize: CGFloat = 40
    @State private var logo: Logo?
    @State private var hasWaited = false

    private struct Logo {
        let url: URL
        let image: PlatformImage
        /// Too dark for a picture: in white.
        let isDark: Bool
    }

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            if let logo, logo.url == url {
                // (its own shape, as large as there's room for)
                let shape = logo.image.size, scale = min(room.width / max(shape.width, 1), room.height / max(shape.height, 1))
                Image(platform: logo.image)
                    .renderingMode(logo.isDark ? .template : .original)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: shape.width * scale, height: shape.height * scale)
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.45), radius: 12, y: 2)
                    .transition(.opacity)
            } else if hasWaited {
                Text(title)
                    .font(.system(size: textSize, weight: .heavy))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .minimumScaleFactor(0.6)
                    .multilineTextAlignment(.leading)
                    .shadow(color: .black.opacity(0.45), radius: 10, y: 2)
                    .frame(maxWidth: room.width * 1.5, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .transition(.opacity)
            } else {
                Color.clear.frame(width: 10, height: room.height * 0.6)
            }
        }
        .animation(.easeOut(duration: 0.25), value: logo?.url)
        .animation(.easeOut(duration: 0.25), value: hasWaited)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityAddTraits(.isHeader)
        .task(id: url) {
            guard let url else { return }
            guard let image = await ImagePipeline.shared.image(url, pixels: 960), !Task.isCancelled else { return }
            guard let ready = await Task.detached(priority: .userInitiated, operation: { Self.trimmed(image) }).value else { return hasWaited = true }
            logo = Logo(url: url, image: ready.image, isDark: ready.isDark)
        }
        .task(id: title) {
            hasWaited = false
            try? await Task.sleep(for: .seconds(1.1))
            if !Task.isCancelled { hasWaited = true }
        }
    }

    /// The logo without the empty space round it, and whether what there is of it is mostly dark; nil
    /// when it isn't one.
    private nonisolated static func trimmed(_ image: PlatformImage) -> (image: PlatformImage, isDark: Bool)? {
        guard let picture = image.cgImage else { return nil }
        let scale = min(1, 240 / CGFloat(max(picture.width, picture.height)))
        let width = max(Int(CGFloat(picture.width) * scale), 1), height = max(Int(CGFloat(picture.height) * scale), 1)
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        guard let context = CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.draw(picture, in: CGRect(x: 0, y: 0, width: width, height: height))
        var left = width, right = -1, top = height, bottom = -1, light = 0.0, cover = 0.0
        for y in 0..<height {
            for x in 0..<width {
                let index = (y * width + x) * 4, alpha = pixels[index + 3]
                guard alpha > 24 else { continue }
                (left, right, top, bottom) = (min(left, x), max(right, x), min(top, y), max(bottom, y))
                light += 0.3 * Double(pixels[index]) + 0.59 * Double(pixels[index + 1]) + 0.11 * Double(pixels[index + 2])
                cover += Double(alpha)
            }
        }
        guard right >= left, bottom >= top else { return nil } // (nothing on it)
        // a solid picture (some are filed as logos) isn't one: lettering leaves most of its box bare
        guard cover / 255 < 0.86 * Double((right - left + 1) * (bottom - top + 1)) else { return nil }
        let box = CGRect(x: CGFloat(left) / scale, y: CGFloat(top) / scale, width: CGFloat(right - left + 1) / scale, height: CGFloat(bottom - top + 1) / scale)
        return (picture.cropping(to: box.insetBy(dx: -2, dy: -2)).map { PlatformImage(cgImage: $0) } ?? image, light / cover < 0.24)
    }
}

/// A wide picture with the words on it: darker to the left and along the foot, where they are.
struct ArtScrim: View {
    var body: some View {
        ZStack {
            LinearGradient(stops: [.init(color: .black.opacity(0.78), location: 0), .init(color: .black.opacity(0.5), location: 0.28), .init(color: .clear, location: 0.66)],
                           startPoint: .leading, endPoint: .trailing)
            LinearGradient(stops: [.init(color: .black.opacity(0.42), location: 0), .init(color: .clear, location: 0.2), .init(color: .clear, location: 0.45),
                                   .init(color: .black.opacity(0.62), location: 1)],
                           startPoint: .top, endPoint: .bottom)
        }
        .allowsHitTesting(false)
    }
}
