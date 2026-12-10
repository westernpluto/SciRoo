import SwiftUI
import UIKit

/// ASS subtitles as libass draws them (see `ASSRenderer`), over the player's picture: each
/// screen refresh asks for the frame at the player's own time (as the picture shows it), and
/// the image changes only when libass says it did. Fitted, the frame is the picture's (signs
/// sit on what they translate); filled, it's the screen's (so dialogue isn't cut off).
struct ASSSubtitleView: UIViewRepresentable {
    let renderer: ASSRenderer
    /// The video's own size (zero until known).
    let videoSize: CGSize
    let fill: Bool
    let visible: Bool
    /// The subtitles' clock: where playback is, less the subtitle timing (where you're
    /// scrubbing, while you scrub).
    let time: @MainActor () -> Double

    func makeUIView(context: Context) -> ASSSubtitleUIView { ASSSubtitleUIView() }

    func updateUIView(_ view: ASSSubtitleUIView, context: Context) {
        view.configure(renderer: renderer, videoSize: videoSize, fill: fill, visible: visible, time: time)
    }

    static func dismantleUIView(_ view: ASSSubtitleUIView, coordinator: ()) { view.stop() }
}

final class ASSSubtitleUIView: UIView {
    private let subtitles = CALayer()
    private var renderer: ASSRenderer?
    private var videoSize = CGSize.zero
    private var fill = false
    private var visible = true
    private var time: (@MainActor () -> Double)?
    private var link: CADisplayLink?
    private var drawing = false
    /// What the last frame was drawn for: a new size or renderer draws afresh.
    private var drawnFor: (size: CGSize, renderer: ObjectIdentifier)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = .clear
        subtitles.contentsGravity = .resize
        subtitles.magnificationFilter = .linear
        layer.addSublayer(subtitles)
    }

    required init?(coder: NSCoder) { fatalError("not used from a storyboard") }

    func configure(renderer: ASSRenderer, videoSize: CGSize, fill: Bool, visible: Bool,
                   time: @escaping @MainActor () -> Double) {
        if self.renderer !== renderer { clear() }
        self.renderer = renderer
        self.videoSize = videoSize
        self.fill = fill
        self.visible = visible
        self.time = time
        if !visible { clear() }
        step()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil {
            stop()
        } else if link == nil {
            let link = CADisplayLink(target: self, selector: #selector(step))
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

    /// Where the frame goes, in this view's points: the picture (fitted), else the view.
    private var canvas: CGRect {
        let bounds = self.bounds
        guard !fill else { return bounds }
        return SubtitleOverlay.pictureRect(video: videoSize, in: bounds.size, fill: false)
    }

    @objc private func step() {
        guard visible, !drawing, let renderer, let time, bounds.width > 0, bounds.height > 0 else { return }
        let canvas = self.canvas
        let scale = window?.screen.scale ?? traitCollection.displayScale
        let pixels = CGSize(width: (canvas.width * scale).rounded(), height: (canvas.height * scale).rounded())
        let storage = videoSize.width > 0 ? videoSize : pixels
        let key = (size: pixels, renderer: ObjectIdentifier(renderer))
        let fresh = drawnFor.map { $0.size != key.size || $0.renderer != key.renderer } ?? true
        drawing = true
        renderer.render(at: time(), frame: pixels, storage: storage) { [weak self] result in
            guard let self else { return }
            self.drawing = false
            guard result.changed || fresh, self.renderer === renderer, self.visible else { return }
            self.drawnFor = key
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            if let frame = result.frame {
                self.subtitles.contents = frame.image
                self.subtitles.frame = CGRect(x: canvas.minX + frame.rect.minX / scale, y: canvas.minY + frame.rect.minY / scale,
                                              width: frame.rect.width / scale, height: frame.rect.height / scale)
            } else {
                self.subtitles.contents = nil
            }
            CATransaction.commit()
        }
    }
}
