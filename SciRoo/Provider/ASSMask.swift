import Foundation

/// A coverage mask on the frame: how much of each pixel a shape covers (0–255), over the box
/// it occupies. The renderer draws each stretch's fill, outline and shadow as one of these,
/// softens them (`\be`, `\blur`), clips them, and blends them, each in its colour, into the
/// frame's image (see `ASSMask.compose`).
nonisolated struct ASSMask: Sendable {
    /// Where its top-left pixel is on the frame.
    var x: Int, y: Int
    var width: Int, height: Int
    /// Row by row from the top, `width` to a row.
    var pixels: [UInt8]

    init(x: Int, y: Int, width: Int, height: Int, pixels: [UInt8]) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
        self.pixels = pixels
    }

    init(x: Int, y: Int, width: Int, height: Int) {
        self.init(x: x, y: y, width: width, height: height, pixels: [UInt8](repeating: 0, count: max(width * height, 0)))
    }

    var isEmpty: Bool { width <= 0 || height <= 0 || !pixels.contains { $0 != 0 } }

    subscript(column: Int, row: Int) -> UInt8 {
        guard column >= 0, column < width, row >= 0, row < height else { return 0 }
        return pixels[row * width + column]
    }

    /// The same, with `margin` empty pixels around it (room for a blur to spread into).
    func padded(by margin: Int) -> ASSMask {
        guard margin > 0 else { return self }
        var result = ASSMask(x: x - margin, y: y - margin, width: width + 2 * margin, height: height + 2 * margin)
        pixels.withUnsafeBufferPointer { source in
            result.pixels.withUnsafeMutableBufferPointer { target in
                for row in 0..<height {
                    let from = row * width, to = (row + margin) * result.width + margin
                    for column in 0..<width { target[to + column] = source[from + column] }
                }
            }
        }
        return result
    }

    /// VSFilter's `\be`: a 3×3 blur ([1 2 1] each way), `times` over.
    func edgeBlurred(times: Int) -> ASSMask {
        guard times > 0 else { return self }
        var result = padded(by: times)
        let width = result.width, height = result.height
        var scratch = [UInt16](repeating: 0, count: width * height)
        for _ in 0..<times {
            result.pixels.withUnsafeMutableBufferPointer { pixels in
                scratch.withUnsafeMutableBufferPointer { temp in
                    // across: [1 2 1], kept ×4
                    for row in 0..<height {
                        let base = row * width
                        for column in 0..<width {
                            let left = column > 0 ? UInt16(pixels[base + column - 1]) : 0
                            let right = column < width - 1 ? UInt16(pixels[base + column + 1]) : 0
                            temp[base + column] = left + 2 * UInt16(pixels[base + column]) + right
                        }
                    }
                    // down: [1 2 1], then ÷16
                    for row in 0..<height {
                        let base = row * width
                        for column in 0..<width {
                            let up = row > 0 ? UInt32(temp[base - width + column]) : 0
                            let down = row < height - 1 ? UInt32(temp[base + width + column]) : 0
                            let sum = up + 2 * UInt32(temp[base + column]) + down
                            pixels[base + column] = UInt8(min((sum + 8) / 16, 255))
                        }
                    }
                }
            }
        }
        return result
    }

    /// A Gaussian blur of standard deviation `sigma` pixels (`\blur`), as three box blurs.
    func gaussianBlurred(sigma: Double) -> ASSMask {
        guard sigma > 0.05 else { return self }
        let radii = Self.boxRadii(sigma: sigma)
        guard radii.contains(where: { $0 > 0 }) else { return self }
        var result = padded(by: radii.reduce(0, +) + 1)
        for radius in radii where radius > 0 { result.boxBlur(radius: radius) }
        return result
    }

    /// Three box widths whose passes together approximate a Gaussian of `sigma`, as radii.
    static func boxRadii(sigma: Double) -> [Int] {
        let passes = 3.0
        let ideal = (12 * sigma * sigma / passes + 1).squareRoot()
        var lower = Int(ideal.rounded(.down))
        if lower % 2 == 0 { lower -= 1 }
        lower = max(lower, 1)
        let upper = lower + 2
        let wl = Double(lower)
        let mIdeal = (12 * sigma * sigma - passes * wl * wl - 4 * passes * wl - 3 * passes) / (-4 * wl - 4)
        let m = Int(mIdeal.rounded())
        return (0..<3).map { $0 < m ? lower : upper }.map { ($0 - 1) / 2 }
    }

    /// One box blur pass each way, `radius` pixels either side (the mask needs the room).
    mutating func boxBlur(radius: Int) {
        guard radius > 0, width > 0, height > 0 else { return }
        let width = self.width, height = self.height
        let window = UInt32(2 * radius + 1)
        let half = window / 2
        var line = [UInt32](repeating: 0, count: max(width, height))
        pixels.withUnsafeMutableBufferPointer { pixels in
            line.withUnsafeMutableBufferPointer { line in
                // across
                for row in 0..<height {
                    let base = row * width
                    var sum: UInt32 = 0
                    for column in 0..<min(radius, width) { sum += UInt32(pixels[base + column]) }
                    for column in 0..<width {
                        let entering = column + radius, leaving = column - radius - 1
                        if entering < width { sum += UInt32(pixels[base + entering]) }
                        if leaving >= 0 { sum -= UInt32(pixels[base + leaving]) }
                        line[column] = (sum + half) / window
                    }
                    for column in 0..<width { pixels[base + column] = UInt8(min(line[column], 255)) }
                }
                // down
                for column in 0..<width {
                    var sum: UInt32 = 0
                    for row in 0..<min(radius, height) { sum += UInt32(pixels[row * width + column]) }
                    for row in 0..<height {
                        let entering = row + radius, leaving = row - radius - 1
                        if entering < height { sum += UInt32(pixels[entering * width + column]) }
                        if leaving >= 0 { sum -= UInt32(pixels[leaving * width + column]) }
                        line[row] = (sum + half) / window
                    }
                    for row in 0..<height { pixels[row * width + column] = UInt8(min(line[row], 255)) }
                }
            }
        }
    }

    /// Less `other` where they overlap (an outline with its letter's fill taken out of it).
    mutating func subtract(_ other: ASSMask) {
        let left = max(x, other.x), top = max(y, other.y)
        let right = min(x + width, other.x + other.width), bottom = min(y + height, other.y + other.height)
        guard left < right, top < bottom else { return }
        let width = self.width, otherWidth = other.width
        pixels.withUnsafeMutableBufferPointer { pixels in
            other.pixels.withUnsafeBufferPointer { cut in
                for row in top..<bottom {
                    let mine = (row - y) * width - x, theirs = (row - other.y) * otherWidth - other.x
                    for column in left..<right {
                        let value = Int(pixels[mine + column]) - Int(cut[theirs + column])
                        pixels[mine + column] = UInt8(max(value, 0))
                    }
                }
            }
        }
    }

    /// The same mask moved `dx`, `dy` pixels (a shadow).
    func offset(dx: Int, dy: Int) -> ASSMask {
        var moved = self
        moved.x += dx
        moved.y += dy
        return moved
    }

    /// Kept only inside the box from `x0`, `y0` to `x1`, `y1` (frame pixels, fractions blended
    /// at the edges), or only outside it.
    mutating func clip(x0: Double, y0: Double, x1: Double, y1: Double, inverse: Bool) {
        guard width > 0, height > 0 else { return }
        // how much of each column and row is inside, 0…1
        func coverage(_ index: Int, origin: Int, from start: Double, to end: Double) -> Double {
            let low = Double(origin + index), high = low + 1
            return max(0, min(high, end) - max(low, start))
        }
        let columns = (0..<width).map { coverage($0, origin: x, from: x0, to: x1) }
        let rows = (0..<height).map { coverage($0, origin: y, from: y0, to: y1) }
        let width = self.width
        pixels.withUnsafeMutableBufferPointer { pixels in
            for row in 0..<rows.count {
                let rowCoverage = rows[row]
                for column in 0..<columns.count {
                    let inside = rowCoverage * columns[column]
                    let keep = inverse ? 1 - inside : inside
                    if keep >= 1 { continue }
                    let index = row * width + column
                    pixels[index] = UInt8((Double(pixels[index]) * keep).rounded())
                }
            }
        }
    }

    /// Kept where `shape` covers (or, inverse, where it doesn't): a drawn clip.
    mutating func clip(by shape: ASSMask, inverse: Bool) {
        let width = self.width
        pixels.withUnsafeMutableBufferPointer { pixels in
            for row in 0..<height {
                for column in 0..<width {
                    let index = row * width + column
                    guard pixels[index] != 0 else { continue }
                    let cover = Int(shape[column + x - shape.x, row + y - shape.y])
                    let keep = inverse ? 255 - cover : cover
                    pixels[index] = UInt8((Int(pixels[index]) * keep + 127) / 255)
                }
            }
        }
    }

    /// The smallest mask with every covered pixel (nil: nothing's covered).
    func trimmed() -> ASSMask? {
        var top = height, bottom = -1, left = width, right = -1
        for row in 0..<height {
            let base = row * width
            for column in 0..<width where pixels[base + column] != 0 {
                top = min(top, row)
                bottom = max(bottom, row)
                left = min(left, column)
                right = max(right, column)
            }
        }
        guard bottom >= top, right >= left else { return nil }
        if top == 0, left == 0, bottom == height - 1, right == width - 1 { return self }
        var result = ASSMask(x: x + left, y: y + top, width: right - left + 1, height: bottom - top + 1)
        for row in 0..<result.height {
            let from = (row + top) * width + left, to = row * result.width
            for column in 0..<result.width { result.pixels[to + column] = pixels[from + column] }
        }
        return result
    }

    /// Faded out towards the ends of the stretch from `start` to `end` (frame pixels, across
    /// or down), over `ramp` pixels at each end; nothing outside it (a banner's or a scroll's
    /// edges).
    mutating func fade(across: Bool, from start: Double, to end: Double, ramp: Double) {
        guard width > 0, height > 0 else { return }
        let count = across ? width : height, origin = across ? x : y
        let factors = (0..<count).map { index -> Double in
            let center = Double(origin + index) + 0.5
            let inside = min(center - start, end - center)
            if inside <= 0 { return 0 }
            return ramp > 0 ? min(inside / ramp, 1) : 1
        }
        let width = self.width
        pixels.withUnsafeMutableBufferPointer { pixels in
            for row in 0..<height {
                for column in 0..<width {
                    let factor = factors[across ? column : row]
                    if factor >= 1 { continue }
                    let index = row * width + column
                    pixels[index] = UInt8((Double(pixels[index]) * factor).rounded())
                }
            }
        }
    }

    /// One mask in its colour (alpha: how see-through, 0 opaque), or a picture (a colour
    /// emoji): premultiplied RGBA over the mask's box, the mask saying how much of it shows
    /// (clips cut it), the colour's alpha how see-through it is.
    nonisolated struct Layer: Sendable {
        var mask: ASSMask
        var color: ASSScript.Color
        var image: [UInt8]? = nil

        init(mask: ASSMask, color: ASSScript.Color) {
            self.mask = mask
            self.color = color
        }

        /// A picture at `x`, `y` (frame pixels), all of it showing.
        init(image: [UInt8], x: Int, y: Int, width: Int, height: Int, alpha: UInt8) {
            mask = ASSMask(x: x, y: y, width: width, height: height,
                           pixels: [UInt8](repeating: 255, count: max(width * height, 0)))
            color = ASSScript.Color(red: 255, green: 255, blue: 255, alpha: alpha)
            self.image = image
        }
    }

    /// The layers blended in order, each over what's under it, into one image of premultiplied
    /// RGBA pixels over the box they cover: nil if nothing shows.
    static func compose(_ layers: [Layer]) -> (x: Int, y: Int, width: Int, height: Int, pixels: [UInt8])? {
        let visible = layers.filter { $0.color.alpha < 255 && $0.mask.width > 0 && $0.mask.height > 0 }
        guard !visible.isEmpty else { return nil }
        let minX = visible.map(\.mask.x).min()!, minY = visible.map(\.mask.y).min()!
        let maxX = visible.map { $0.mask.x + $0.mask.width }.max()!, maxY = visible.map { $0.mask.y + $0.mask.height }.max()!
        let width = maxX - minX, height = maxY - minY, stride = width * 4
        var pixels = [UInt8](repeating: 0, count: stride * height)
        pixels.withUnsafeMutableBufferPointer { target in
            for layer in visible {
                let mask = layer.mask
                let opacity = 255 - Int(layer.color.alpha)
                let left = mask.x - minX, top = mask.y - minY
                if let image = layer.image, image.count >= mask.width * mask.height * 4 {
                    // a picture: its own colours, as much of it as shows, as opaque as it is
                    image.withUnsafeBufferPointer { picture in
                        mask.pixels.withUnsafeBufferPointer { cover in
                            for row in 0..<mask.height {
                                let from = row * mask.width
                                var to = (top + row) * stride + left * 4
                                for column in 0..<mask.width {
                                    let scale = Int(cover[from + column]) * opacity
                                    let at = (from + column) * 4
                                    let alpha = Int(picture[at + 3]) * scale / 65025
                                    if alpha != 0 {
                                        let rest = 255 - alpha
                                        target[to] = UInt8(min(Int(picture[at]) * scale / 65025 + Int(target[to]) * rest / 255, 255))
                                        target[to + 1] = UInt8(min(Int(picture[at + 1]) * scale / 65025 + Int(target[to + 1]) * rest / 255, 255))
                                        target[to + 2] = UInt8(min(Int(picture[at + 2]) * scale / 65025 + Int(target[to + 2]) * rest / 255, 255))
                                        target[to + 3] = UInt8(min(alpha + Int(target[to + 3]) * rest / 255, 255))
                                    }
                                    to += 4
                                }
                            }
                        }
                    }
                    continue
                }
                let red = Int(layer.color.red), green = Int(layer.color.green), blue = Int(layer.color.blue)
                mask.pixels.withUnsafeBufferPointer { source in
                    for row in 0..<mask.height {
                        let from = row * mask.width
                        var to = (top + row) * stride + left * 4
                        for column in 0..<mask.width {
                            let coverage = Int(source[from + column])
                            if coverage != 0 {
                                let alpha = coverage * opacity / 255, rest = 255 - alpha
                                target[to] = UInt8((red * alpha + Int(target[to]) * rest) / 255)
                                target[to + 1] = UInt8((green * alpha + Int(target[to + 1]) * rest) / 255)
                                target[to + 2] = UInt8((blue * alpha + Int(target[to + 2]) * rest) / 255)
                                target[to + 3] = UInt8(alpha + Int(target[to + 3]) * rest / 255)
                            }
                            to += 4
                        }
                    }
                }
            }
        }
        return (minX, minY, width, height, pixels)
    }
}

/// Lines that would overlap each other move apart, as VSFilter moves them: a line
/// keeps the spot it first took for as long as it's up, and a new one takes the nearest free
/// spot above (lines along the bottom) or below (along the top) those already up on its layer.
/// Lines placed exactly (`\pos`, `\move`) take no part.
nonisolated struct ASSCollisions: Sendable {
    nonisolated struct Rect: Hashable, Sendable {
        var x0: Double, y0: Double, x1: Double, y1: Double

        func overlaps(_ other: Rect) -> Bool {
            x0 < other.x1 && other.x0 < x1 && y0 < other.y1 && other.y0 < y1
        }

        func shifted(_ dy: Double) -> Rect { Rect(x0: x0, y0: y0 + dy, x1: x1, y1: y1 + dy) }
    }

    nonisolated struct Request: Sendable {
        var event: Int
        var layer: Int
        /// Where it'd be with nothing else up (canvas units).
        var rect: Rect
        /// −1: it makes room by moving up; +1: down.
        var direction: Int
    }

    private struct Placed {
        var layer: Int
        var rect: Rect
        var shift: Double
    }

    private var placed: [Int: Placed] = [:]

    init() {}

    /// This frame's lines that make room for each other → how far each moves (canvas units).
    mutating func place(_ requests: [Request]) -> [Int: Double] {
        var shifts: [Int: Double] = [:]
        var fixed: [(layer: Int, rect: Rect)] = []
        var next: [Int: Placed] = [:]
        var fresh: [Request] = []
        // lines already up keep their spots (if they're the same size as when they took them)
        for request in requests {
            if let old = placed[request.event], old.layer == request.layer,
               abs(old.rect.y1 - old.rect.y0 - (request.rect.y1 - request.rect.y0)) < 0.5,
               abs(old.rect.y0 - request.rect.y0) < 0.5 {
                shifts[request.event] = old.shift
                fixed.append((request.layer, request.rect.shifted(old.shift)))
                next[request.event] = Placed(layer: request.layer, rect: request.rect, shift: old.shift)
            } else {
                fresh.append(request)
            }
        }
        for request in fresh {
            var shift = 0.0
            var moves = 0
            while moves <= fixed.count, let blocker = fixed.first(where: { $0.layer == request.layer && $0.rect.overlaps(request.rect.shifted(shift)) }) {
                shift = request.direction < 0 ? blocker.rect.y0 - request.rect.y1 : blocker.rect.y1 - request.rect.y0
                moves += 1
            }
            shifts[request.event] = shift
            fixed.append((request.layer, request.rect.shifted(shift)))
            next[request.event] = Placed(layer: request.layer, rect: request.rect, shift: shift)
        }
        placed = next
        return shifts
    }
}
