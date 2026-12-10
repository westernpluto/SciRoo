import SwiftUI

/// The subtitles on the picture, drawn as their file describes them (see `SubtitleLook`): each
/// line where it belongs (dialogue along the bottom, a sign at the top, over the thing it
/// translates, or moving with it), in its font, size, spacing, scale, angle and colours,
/// outlined (or boxed) as written, fading in and out as written. Lines sharing an edge stack,
/// later ones above.
struct SubtitleOverlay: View {
    let cues: [WebVTT.Cue]
    /// Where playback is on the subtitles' own clock: for lines that fade or move.
    var clock: Double = 0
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
                    let elapsed = clock - cue.start
                    // where a moving sign is now, and how far it has faded
                    let placed: SubtitleLook = {
                        var look = cue.look
                        if look.move != nil { look.position = look.position(after: elapsed, of: cue.end - cue.start) }
                        return look
                    }()
                    SubtitleLineView(cue: cue, pictureSize: picture.size, scale: scale)
                        .opacity(cue.look.opacity(after: elapsed))
                        .layoutValue(key: SubtitlePlacement.self, value: placed)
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
/// read), letter spacing, colours, italics, bold, underline and strikeout, an outline in its
/// outline colour (or an opaque box), a shadow, soft edges, stretched and turned as written.
struct SubtitleLineView: View {
    let cue: WebVTT.Cue
    let pictureSize: CGSize
    var scale: Double = 1

    init(cue: WebVTT.Cue, pictureSize: CGSize, scale: Double = 1) {
        self.cue = cue
        self.pictureSize = pictureSize
        self.scale = scale
    }

    /// The standard look (Settings' preview) at a picture this tall.
    init(cue: WebVTT.Cue, pictureHeight: CGFloat, scale: Double = 1) {
        self.init(cue: cue, pictureSize: CGSize(width: pictureHeight * 16 / 9, height: pictureHeight), scale: scale)
    }

    /// The standard look's size and outline: a line about 6.2% of the picture's height, bold,
    /// outlined (as Crunchyroll's own subtitles are).
    static let standardSize = 0.062
    static let standardOutline = 0.0042

    var body: some View {
        let look = cue.look
        let height = pictureSize.height
        // an ASS size is its line's height; the font's own size is a little less
        let size = max(16, CGFloat(look.size.map { $0 * 0.92 } ?? Self.standardSize) * height) * scale
        let outline = min(max(1.3, CGFloat(look.outline ?? Self.standardOutline) * height), 6) * min(scale, 1.4)
        let shadow = CGFloat(look.shadow ?? 0) * height
        let soft = CGFloat(look.blur) * height
        let anchor = UnitPoint(x: look.horizontalAnchor, y: look.verticalAnchor)
        Text(attributed)
            .font(lineFont(look, size: size))
            .italic(look.italic)
            .bold(look.bold)
            .underline(look.underline)
            .strikethrough(look.strikeout)
            .tracking(CGFloat(look.spacing) * height)
            .foregroundStyle(Color(look.color))
            .multilineTextAlignment([TextAlignment.leading, .center, .trailing][(look.alignment - 1) % 3])
            .fixedSize(horizontal: false, vertical: true)
            .modifier(SubtitleBorder(look: look, width: outline, softness: soft))
            .shadow(color: shadow > 0 ? Color(look.shadowColor) : .black.opacity(look.boxed ? 0 : 0.35),
                    radius: shadow > 0 ? soft : outline * 1.5, x: shadow, y: shadow)
            .scaleEffect(x: look.scaleX, y: look.scaleY, anchor: anchor)
            .rotationEffect(.degrees(-look.rotation), anchor: anchor) // ASS turns anticlockwise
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
            if span.underline { run.underlineStyle = .single }
            if span.strikeout { run.strikethroughStyle = .single }
            if let color = span.color { run.foregroundColor = Color(color) }
            text += run
        }
        return text
    }

    private func lineFont(_ look: SubtitleLook, size: CGFloat) -> Font {
        // the line's own font when the phone has it (Trebuchet MS, Arial…), else the system's
        if let name = look.font, !name.isEmpty { return .custom(name, size: size) }
        return .system(size: size, weight: look == .standard ? .bold : .semibold)
    }
}

/// The line's border as written: an outline (four hard shadows around the glyphs, which close
/// up into a border, softened by `\blur`), or an opaque box in the outline colour.
private struct SubtitleBorder: ViewModifier {
    let look: SubtitleLook
    let width: CGFloat
    let softness: CGFloat

    @ViewBuilder
    func body(content: Content) -> some View {
        if look.boxed {
            content
                .padding(.horizontal, width + 2)
                .padding(.vertical, width)
                .background(Color(look.outlineColor), in: .rect)
        } else {
            let color = Color(look.outlineColor)
            content
                .shadow(color: color, radius: softness, x: width, y: 0)
                .shadow(color: color, radius: softness, x: -width, y: 0)
                .shadow(color: color, radius: softness, x: 0, y: width)
                .shadow(color: color, radius: softness, x: 0, y: -width)
        }
    }
}

/// Each line's look, for placing it.
nonisolated struct SubtitlePlacement: LayoutValueKey {
    static let defaultValue = SubtitleLook.standard
}

/// Places each line on the picture: at its exact spot (a positioned sign), else at its edge or
/// corner, its margins in, lines at the same edge stacking (along the bottom, later ones above).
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
            // the side margins as written (ASS's MarginL/MarginR), else a little in from the edges
            let left = CGFloat(look.marginLeft ?? 0.04) * picture.width
            let right = CGFloat(look.marginRight ?? 0.04) * picture.width
            let width = look.position == nil ? max(visible.width - left - right, visible.width * 0.5) : visible.width
            let size = subview.sizeThatFits(ProposedViewSize(width: width, height: nil))
            let point: CGPoint
            if let spot = look.position {
                point = CGPoint(x: picture.minX + spot.x * picture.width, y: picture.minY + spot.y * picture.height)
            } else {
                let margin = CGFloat(look.margin ?? 0.05) * picture.height
                let x = [visible.minX + left, visible.minX + left + (visible.width - left - right) / 2,
                         visible.maxX - right][(look.alignment - 1) % 3]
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
