import SwiftUI

/// ASS subtitles as SciRoo's renderer draws them (see `ASSRenderer`), over the player's
/// picture: each screen refresh asks for the frame at the player's own time (as the picture
/// shows it), and the image changes only when the renderer says it did. It draws on the whole
/// view, told where
/// the picture is in it: fitted, everything stays on the picture; filled (the picture cut off
/// at the edges), signs stay on what they translate and dialogue stays on screen.
struct ASSSubtitleView {
    let renderer: ASSRenderer
    /// The video's own size (zero until known).
    let videoSize: CGSize
    let fill: Bool
    let visible: Bool
    /// The text size asked for (dialogue only).
    var textScale = 1.0
    /// How far up from the picture's bottom dialogue sits, in points (clear of controls over it).
    var bottomInset: CGFloat = 0
    /// The subtitles' clock: where playback is, less the subtitle timing (where you're
    /// scrubbing, while you scrub).
    let time: @MainActor () -> Double

    private func update(_ view: ASSSubtitleUIView) {
        view.configure(renderer: renderer, videoSize: videoSize, fill: fill, visible: visible,
                       textScale: textScale, bottomInset: bottomInset, time: time)
    }
}

#if os(macOS)
extension ASSSubtitleView: NSViewRepresentable {
    func makeNSView(context: Context) -> ASSSubtitleUIView { ASSSubtitleUIView() }
    func updateNSView(_ view: ASSSubtitleUIView, context: Context) { update(view) }
    static func dismantleNSView(_ view: ASSSubtitleUIView, coordinator: ()) { view.stop() }
}
#else
extension ASSSubtitleView: UIViewRepresentable {
    func makeUIView(context: Context) -> ASSSubtitleUIView { ASSSubtitleUIView() }
    func updateUIView(_ view: ASSSubtitleUIView, context: Context) { update(view) }
    static func dismantleUIView(_ view: ASSSubtitleUIView, coordinator: ()) { view.stop() }
}
#endif

final class ASSSubtitleUIView: PlatformView {
    private let subtitles = CALayer()
    private var renderer: ASSRenderer?
    private var videoSize = CGSize.zero
    private var fill = false
    private var visible = true
    private var textScale = 1.0
    private var bottomInset: CGFloat = 0
    private var time: (@MainActor () -> Double)?
    private var link: CADisplayLink?
    private var drawing = false
    /// What the last frame was drawn for: a new size or renderer draws afresh.
    private var drawnFor: (picture: CGRect, renderer: ObjectIdentifier)?
    /// The moment on the subtitles' clock that what's on screen is of.
    private var drawnAt = 0.0

    override init(frame: CGRect) {
        super.init(frame: frame)
        subtitles.contentsGravity = .resize
        subtitles.magnificationFilter = .linear
        #if os(macOS)
        wantsLayer = true
        layer?.addSublayer(subtitles)
        #else
        isUserInteractionEnabled = false
        backgroundColor = .clear
        layer.addSublayer(subtitles)
        #endif
    }

    required init?(coder: NSCoder) { fatalError("not used from a storyboard") }

    func configure(renderer: ASSRenderer, videoSize: CGSize, fill: Bool, visible: Bool,
                   textScale: Double, bottomInset: CGFloat, time: @escaping @MainActor () -> Double) {
        if self.renderer !== renderer { clear() }
        self.renderer = renderer
        self.videoSize = videoSize
        self.fill = fill
        self.visible = visible
        self.textScale = textScale
        self.bottomInset = bottomInset
        self.time = time
        if !visible { clear() }
        step()
    }

    #if os(macOS)
    override var isFlipped: Bool { true } // (down from the top, as on an iPhone)
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        movedToWindow()
    }

    private func makeLink() -> CADisplayLink { displayLink(target: self, selector: #selector(step)) }
    private var screenScale: CGFloat { window?.backingScaleFactor ?? 2 }
    #else
    override func didMoveToWindow() {
        super.didMoveToWindow()
        movedToWindow()
    }

    private func makeLink() -> CADisplayLink { CADisplayLink(target: self, selector: #selector(step)) }
    private var screenScale: CGFloat { window?.screen.scale ?? traitCollection.displayScale }
    #endif

    private func movedToWindow() {
        if window == nil {
            stop()
        } else if link == nil {
            let link = makeLink()
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 24, maximum: 60, preferred: 60)
            link.add(to: .main, forMode: .common)
            self.link = link
        }
    }

    func stop() {
        link?.invalidate()
        link = nil
    }

    private func clear() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        subtitles.contents = nil
        CATransaction.commit()
        drawnFor = nil
    }

    @objc private func step() {
        guard visible, let renderer, let time, bounds.width > 0, bounds.height > 0 else { return }
        let now = time()
        guard !drawing else {
            // you jumped elsewhere while a heavy frame is being drawn: the last place's lines
            // don't wait there for it
            if abs(now - drawnAt) > 1, subtitles.contents != nil { clear() }
            return
        }
        let bounds = self.bounds
        let scale = screenScale
        let pixels = CGSize(width: (bounds.width * scale).rounded(), height: (bounds.height * scale).rounded())
        let shown = SubtitleOverlay.pictureRect(video: videoSize, in: bounds.size, fill: fill)
        let picture = CGRect(x: shown.minX * scale, y: shown.minY * scale,
                             width: shown.width * scale, height: shown.height * scale)
        let storage = videoSize.width > 0 ? videoSize : picture.size
        // the lift, as a share of the height dialogue is laid out in (the picture's part on screen)
        let height = min(shown.maxY, bounds.height) - max(shown.minY, 0)
        let options = ASSRenderer.Options(textScale: textScale,
                                          lift: height > 0 ? Double(max(bottomInset, 0) / height * 100) : 0)
        let key = (picture: picture, renderer: ObjectIdentifier(renderer))
        let fresh = drawnFor.map { $0.picture != key.picture || $0.renderer != key.renderer } ?? true
        drawing = true
        renderer.render(at: now, frame: pixels, picture: picture, storage: storage, options: options) { [weak self] result in
            guard let self else { return }
            self.drawing = false
            self.drawnAt = now
            // (drawn for a place you've since left: the next frame is for where you are)
            guard let time = self.time, abs(time() - now) <= 1 else { return self.clear() }
            let fresh = fresh || self.drawnFor == nil
            guard result.changed || fresh, self.renderer === renderer, self.visible else { return }
            self.drawnFor = key
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            if let frame = result.frame {
                self.subtitles.contents = frame.image
                self.subtitles.frame = CGRect(x: frame.rect.minX / scale, y: frame.rect.minY / scale,
                                              width: frame.rect.width / scale, height: frame.rect.height / scale)
            } else {
                self.subtitles.contents = nil
            }
            CATransaction.commit()
        }
    }
}
