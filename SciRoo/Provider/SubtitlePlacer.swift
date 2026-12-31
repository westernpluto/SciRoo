import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Where each subtitle line goes on the screen: at its exact spot (a positioned sign), else at
/// its edge or corner, its margins in, clear of the lines already there (along the bottom, later
/// ones above). Lines at the bottom and the top keep clear of the controls while they're up. Lines never cover each
/// other: one there's no room left for isn't shown.
nonisolated struct SubtitlePlacer {
    /// Where the picture is, and the whole view it's in.
    let picture: CGRect
    let bounds: CGRect
    /// How much of the bottom the controls cover, when they do.
    let bottomInset: CGFloat
    /// How much of the top they cover.
    var topInset: CGFloat = 0
    /// Between lines sharing an edge.
    static let gap: CGFloat = 4

    /// The part of the picture on screen (zoomed to fill, some of it isn't).
    var visible: CGRect {
        let overlap = picture.intersection(bounds)
        return overlap.isNull || overlap.isEmpty ? bounds : overlap
    }

    /// The side margins as written (ASS's MarginL/MarginR), else a little in from the edges.
    private func sides(_ look: SubtitleLook) -> (left: CGFloat, right: CGFloat) {
        (CGFloat(look.marginLeft ?? 0.04) * picture.width, CGFloat(look.marginRight ?? 0.04) * picture.width)
    }

    /// How wide a line may be before it wraps.
    func width(for look: SubtitleLook) -> CGFloat {
        let visible = self.visible
        guard look.position == nil else { return visible.width }
        let (left, right) = sides(look)
        let whole = max(visible.width - left - right, visible.width * 0.5)
        guard let across = look.across else { return whole }
        // from its spot to the edge it runs towards; centred on it, as far as the nearer edge
        let x = CGFloat(across) * picture.width + picture.minX
        let toLeft = x - visible.minX - left, toRight = visible.maxX - right - x
        let room = [toRight, 2 * min(toLeft, toRight), toLeft][(look.alignment - 1) % 3]
        return min(max(room, visible.width * 0.4), whole)
    }

    /// Each line's frame, nil for one there's no room for. `sizes` are the lines as measured at
    /// `width(for:)`.
    func frames(for lines: [(look: SubtitleLook, size: CGSize)]) -> [CGRect?] {
        let visible = self.visible
        var taken: [CGRect] = []
        return lines.map { look, size in
            if let spot = look.position {
                let point = CGPoint(x: picture.minX + spot.x * picture.width, y: picture.minY + spot.y * picture.height)
                return onScreen(CGRect(x: point.x - size.width * look.horizontalAnchor,
                                       y: point.y - size.height * look.verticalAnchor, width: size.width, height: size.height))
            }
            let (left, right) = sides(look)
            let x: CGFloat
            if let across = look.across {
                x = picture.minX + CGFloat(across) * picture.width
            } else {
                x = [visible.minX + left, visible.minX + left + (visible.width - left - right) / 2, visible.maxX - right][(look.alignment - 1) % 3]
            }
            let margin = CGFloat(look.margin ?? 0.05) * picture.height
            let y: CGFloat
            switch look.verticalAnchor {
            case 1:
                let clear = max(0, bottomInset - (bounds.maxY - visible.maxY))
                y = visible.maxY - max(margin, clear) - size.height
            case 0: y = visible.minY + max(margin, topInset - (visible.minY - bounds.minY))
            default: y = visible.midY - size.height / 2
            }
            var frame = onScreen(CGRect(x: x - size.width * look.horizontalAnchor, y: y, width: size.width, height: size.height))
            // past each line in the way: up from the bottom, down from the top and the middle
            let up = look.verticalAnchor == 1
            while let other = taken.filter({ $0.insetBy(dx: 0, dy: -Self.gap + 0.5).intersects(frame) })
                .max(by: { up ? $0.minY > $1.minY : $0.maxY < $1.maxY }) {
                frame.origin.y = up ? other.minY - Self.gap - size.height : other.maxY + Self.gap
            }
            guard taken.isEmpty || (frame.minY >= bounds.minY && frame.maxY <= bounds.maxY) else { return nil }
            taken.append(frame)
            return frame
        }
    }

    /// Nothing leaves the screen (a line longer than it starts at its top left).
    private func onScreen(_ frame: CGRect) -> CGRect {
        var frame = frame
        frame.origin.x = min(max(frame.minX, bounds.minX), max(bounds.minX, bounds.maxX - frame.width))
        frame.origin.y = min(max(frame.minY, bounds.minY), max(bounds.minY, bounds.maxY - frame.height))
        return frame
    }
}
