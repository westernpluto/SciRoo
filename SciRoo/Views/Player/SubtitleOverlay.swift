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
    /// How much of the top they cover.
    var topInset: CGFloat = 0

    var body: some View {
        GeometryReader { proxy in
            let picture = Self.pictureRect(video: videoSize, in: proxy.size, fill: fill)
            SubtitleLayout(picture: picture, bottomInset: bottomInset, topInset: topInset) {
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
                        .layoutValue(key: SubtitleLineLook.self, value: placed)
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
    /// A crowd of signs, gathered along the top: smaller than anything said.
    static let crowdedSize = 0.036

    var body: some View {
        let look = cue.look
        let height = pictureSize.height
        // an ASS size is its line's height; the font's own size is a little less
        let size = look.isCrowded
            ? max(12, CGFloat(Self.crowdedSize) * height) * min(scale, 1.25) // it stays out of the picture's way
            : max(16, CGFloat(look.size.map { $0 * 0.92 } ?? Self.standardSize) * height) * scale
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
            .lineLimit(look.isCrowded ? 6 : nil)
            .fixedSize(horizontal: false, vertical: true)
            .modifier(SubtitleBorder(look: look, width: outline, softness: soft))
            .shadow(color: shadow > 0 ? Color(look.shadowColor) : .black.opacity(look.boxed || look.isCrowded ? 0 : 0.35),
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
        return .system(size: size, weight: look.size == nil && !look.isCrowded ? .bold : .semibold)
    }
}

/// The line's border as written: an outline (see `OutlinedText`), or an opaque box in the
/// outline colour.
private struct SubtitleBorder: ViewModifier {
    let look: SubtitleLook
    let width: CGFloat
    let softness: CGFloat

    @ViewBuilder
    func body(content: Content) -> some View {
        if look.isCrowded {
            // a quiet panel, so small words read over whatever they're up with
            content
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(.black.opacity(0.62), in: .rect(cornerRadius: 8, style: .continuous))
        } else if look.boxed {
            content
                .padding(.horizontal, width + 2)
                .padding(.vertical, width)
                .background(Color(look.outlineColor), in: .rect)
        } else {
            content.textRenderer(OutlinedText(color: look.outlineColor, width: width, softness: softness))
        }
    }
}

/// Text with an even, round outline: its glyphs drawn in the outline's colour all the way
/// around where they go (softened by `\blur`), then the glyphs themselves over them.
private struct OutlinedText: TextRenderer {
    let color: SubtitleLook.Color
    let width: CGFloat
    let softness: CGFloat

    /// Enough of them for no corner to show at any size a subtitle comes in.
    private static let steps = 16

    var displayPadding: EdgeInsets {
        let around = width + softness * 2 + 1
        return EdgeInsets(top: around, leading: around, bottom: around, trailing: around)
    }

    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        if width > 0, color.alpha > 0 {
            var border = context
            border.opacity *= color.alpha
            if softness > 0 { border.addFilter(.blur(radius: softness)) }
            // whatever colours the words are in, their outline is the one colour
            var tint = ColorMatrix()
            (tint.r1, tint.g2, tint.b3) = (0, 0, 0)
            (tint.r5, tint.g5, tint.b5) = (Float(color.red), Float(color.green), Float(color.blue))
            border.addFilter(.colorMatrix(tint))
            // one layer, so the see-through-ness is the outline's as a whole
            border.drawLayer { layer in
                for step in 0..<Self.steps {
                    let angle = Double(step) / Double(Self.steps) * 2 * .pi
                    var around = layer
                    around.translateBy(x: cos(angle) * width, y: sin(angle) * width)
                    for line in layout { around.draw(line) }
                }
            }
        }
        for line in layout { context.draw(line) }
    }
}

/// Each line's look, for placing it.
nonisolated struct SubtitleLineLook: LayoutValueKey {
    static let defaultValue = SubtitleLook.standard
}

/// Measures each line and puts it where `SubtitlePlacer` says.
struct SubtitleLayout: Layout {
    var picture: CGRect
    var bottomInset: CGFloat
    var topInset: CGFloat = 0

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let placer = SubtitlePlacer(picture: picture.offsetBy(dx: bounds.minX, dy: bounds.minY), bounds: bounds,
                                    bottomInset: bottomInset, topInset: topInset)
        let lines = subviews.map { subview in
            let look = subview[SubtitleLineLook.self]
            return (look: look, size: subview.sizeThatFits(ProposedViewSize(width: placer.width(for: look), height: nil)))
        }
        for (subview, frame) in zip(subviews, placer.frames(for: lines)) {
            if let frame {
                subview.place(at: frame.origin, proposal: ProposedViewSize(frame.size))
            } else {
                // no room: well off the screen (a layout has to put every view somewhere)
                subview.place(at: CGPoint(x: bounds.minX, y: bounds.minY - 100_000), proposal: .zero)
            }
        }
    }
}

extension Color {
    init(_ color: SubtitleLook.Color) {
        self.init(red: color.red, green: color.green, blue: color.blue, opacity: color.alpha)
    }
}
