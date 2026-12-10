import SwiftUI

/// The subtitles on the picture, drawn the way ASS describes them (see `SubtitleLook`): each
/// line where it belongs (dialogue along the bottom, a sign at the top or over the thing it
/// translates), in its font, colour and size against the picture, outlined rather than boxed.
/// WebVTT and SRT lines take the standard look. Lines sharing an edge stack, later ones above.
struct SubtitleOverlay: View {
    let cues: [WebVTT.Cue]
    /// The video's own size (zero until it's known: the whole screen stands in).
    let videoSize: CGSize
    let fill: Bool
    /// The size setting (Settings → Subtitles).
    let scale: Double
    /// How much of the bottom the controls cover, when they do.
    let bottomInset: CGFloat

    var body: some View {
        GeometryReader { proxy in
            let picture = Self.pictureRect(video: videoSize, in: proxy.size, fill: fill)
            SubtitleLayout(picture: picture, bottomInset: bottomInset) {
                ForEach(Array(cues.enumerated()), id: \.offset) { _, cue in
                    SubtitleLineView(cue: cue, pictureHeight: picture.height, scale: scale)
                        .layoutValue(key: SubtitlePlacement.self, value: cue.look)
                }
            }
        }
        .ignoresSafeArea()
        .accessibilityElement(children: .combine)
    }

    /// Where the picture is on screen: fitted (or filled) and centred, as the video layer has it.
    static func pictureRect(video: CGSize, in container: CGSize, fill: Bool) -> CGRect {
        guard video.width > 0, video.height > 0, container.width > 0, container.height > 0 else {
            return CGRect(origin: .zero, size: container)
        }
        let fit = min(container.width / video.width, container.height / video.height)
        let filled = max(container.width / video.width, container.height / video.height)
        let scale = fill ? filled : fit
        let size = CGSize(width: video.width * scale, height: video.height * scale)
        return CGRect(x: (container.width - size.width) / 2, y: (container.height - size.height) / 2,
                      width: size.width, height: size.height)
    }
}

/// One line, styled: its font and size (a share of the picture's height, never too small to
/// read), colours, italics, and an outline in its outline colour.
struct SubtitleLineView: View {
    let cue: WebVTT.Cue
    let pictureHeight: CGFloat
    var scale: Double = 1

    /// The standard look's size and outline: a line about 6.2% of the picture's height, bold,
    /// outlined (as Crunchyroll's own subtitles are).
    static let standardSize = 0.062
    static let standardOutline = 0.0042

    var body: some View {
        let look = cue.look
        // an ASS size is its line's height; the font's own size is a little less
        let size = max(16, CGFloat(look.size.map { $0 * 0.92 } ?? Self.standardSize) * pictureHeight) * scale
        let outline = min(max(1.3, CGFloat(look.outline ?? Self.standardOutline) * pictureHeight), 5) * min(scale, 1.4)
        let shadow = CGFloat(look.shadow ?? 0) * pictureHeight
        Text(attributed)
            .font(lineFont(look, size: size))
            .italic(look.italic)
            .bold(look.bold)
            .foregroundStyle(Color(look.color))
            .multilineTextAlignment([TextAlignment.leading, .center, .trailing][(look.alignment - 1) % 3])
            .fixedSize(horizontal: false, vertical: true)
            .modifier(SubtitleOutline(color: Color(look.outlineColor), width: outline))
            .shadow(color: shadow > 0 ? Color(look.shadowColor) : .black.opacity(0.35),
                    radius: shadow > 0 ? 0 : outline * 1.5, x: shadow, y: shadow)
    }

    private var attributed: AttributedString {
        guard let spans = cue.look.spans else { return AttributedString(cue.text) }
        var text = AttributedString()
        for span in spans {
            var run = AttributedString(span.text)
            var intent: InlinePresentationIntent = []
            if span.italic { intent.insert(.emphasized) }
            if span.bold { intent.insert(.stronglyEmphasized) }
            if !intent.isEmpty { run.inlinePresentationIntent = intent }
            if let color = span.color { run.foregroundColor = Color(color) }
            text += run
        }
        return text
    }

    private func lineFont(_ look: SubtitleLook, size: CGFloat) -> Font {
        // the line's own font when the phone has it (Trebuchet MS, Arial…), else the system's
        if let name = look.font, !name.isEmpty { return .custom(name, size: size) }
        return .system(size: size, weight: cue.look == .standard ? .bold : .semibold)
    }
}

/// An outline drawn as four hard shadows around the glyphs (which together close up into a
/// border), the way subtitle renderers draw ASS's outline.
private struct SubtitleOutline: ViewModifier {
    let color: Color
    let width: CGFloat

    func body(content: Content) -> some View {
        content
            .shadow(color: color, radius: 0, x: width, y: 0)
            .shadow(color: color, radius: 0, x: -width, y: 0)
            .shadow(color: color, radius: 0, x: 0, y: width)
            .shadow(color: color, radius: 0, x: 0, y: -width)
    }
}

/// Each line's look, for placing it.
nonisolated struct SubtitlePlacement: LayoutValueKey {
    static let defaultValue = SubtitleLook.standard
}

/// Places each line on the picture: at its exact spot (a positioned sign), else at its edge or
/// corner, a margin in, lines at the same edge stacking (along the bottom, later ones above).
/// Bottom lines keep clear of the controls while they're up; nothing leaves the screen.
struct SubtitleLayout: Layout {
    var picture: CGRect
    var bottomInset: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let picture = self.picture.offsetBy(dx: bounds.minX, dy: bounds.minY)
        let overlap = picture.intersection(bounds)
        let visible = overlap.isNull || overlap.isEmpty ? bounds : overlap
        var reach: [Int: CGFloat] = [:] // how far the lines at each edge already reach in
        for subview in subviews {
            let look = subview[SubtitlePlacement.self]
            let width = look.position == nil ? visible.width * 0.92 : visible.width
            let size = subview.sizeThatFits(ProposedViewSize(width: width, height: nil))
            let point: CGPoint
            if let spot = look.position {
                point = CGPoint(x: picture.minX + spot.x * picture.width, y: picture.minY + spot.y * picture.height)
            } else {
                let margin = CGFloat(look.margin ?? 0.05) * picture.height
                let side = visible.width * 0.04
                let x = [visible.minX + side, visible.midX, visible.maxX - side][(look.alignment - 1) % 3]
                let already = reach[look.alignment, default: 0]
                switch look.verticalAnchor {
                case 1:
                    let clear = max(0, bottomInset - (bounds.maxY - visible.maxY))
                    point = CGPoint(x: x, y: visible.maxY - max(margin, clear) - already)
                case 0:
                    point = CGPoint(x: x, y: visible.minY + margin + already)
                default:
                    point = CGPoint(x: x, y: visible.midY + already)
                }
                reach[look.alignment] = already + size.height + 4
            }
            var origin = CGPoint(x: point.x - size.width * look.horizontalAnchor, y: point.y - size.height * look.verticalAnchor)
            origin.x = min(max(origin.x, bounds.minX), max(bounds.minX, bounds.maxX - size.width))
            origin.y = min(max(origin.y, bounds.minY), max(bounds.minY, bounds.maxY - size.height))
            subview.place(at: origin, proposal: ProposedViewSize(size))
        }
    }
}

extension Color {
    init(_ color: SubtitleLook.Color) {
        self.init(red: color.red, green: color.green, blue: color.blue, opacity: color.alpha)
    }
}
