import AVKit
import SwiftUI

/// AVPlayerLayer host with Picture in Picture (started from the controls, or automatically when
/// leaving the app during playback).
struct VideoSurface {
    let model: PlayerModel
    let fill: Bool

    func makeCoordinator() -> Coordinator { Coordinator(model: model) }

    private func makeView(_ coordinator: Coordinator) -> PlayerLayerView {
        let view = PlayerLayerView()
        view.playerLayer.backgroundColor = CGColor(gray: 0, alpha: 1)
        view.playerLayer.player = model.player
        view.playerLayer.videoGravity = fill ? .resizeAspectFill : .resizeAspect

        if AVPictureInPictureController.isPictureInPictureSupported() {
            let controller: AVPictureInPictureController? = AVPictureInPictureController(playerLayer: view.playerLayer)
            #if os(iOS)
            controller?.canStartPictureInPictureAutomaticallyFromInline = true
            #endif
            controller?.delegate = coordinator
            coordinator.controller = controller
            model.pictureInPicture = controller
        }
        return view
    }

    private func update(_ view: PlayerLayerView) {
        if view.playerLayer.player !== model.player { view.playerLayer.player = model.player } // a new one (see PlayerModel)
        let gravity: AVLayerVideoGravity = fill ? .resizeAspectFill : .resizeAspect
        guard view.playerLayer.videoGravity != gravity else { return }
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.25)
        view.playerLayer.videoGravity = gravity
        CATransaction.commit()
    }

    final class Coordinator: NSObject, AVPictureInPictureControllerDelegate {
        let model: PlayerModel
        /// Strong reference: the model only holds it weakly.
        var controller: AVPictureInPictureController?

        init(model: PlayerModel) { self.model = model }

        nonisolated func pictureInPictureControllerDidStartPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
            Task { @MainActor in self.model.isPictureInPictureActive = true }
        }

        nonisolated func pictureInPictureControllerDidStopPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
            Task { @MainActor in self.model.isPictureInPictureActive = false }
        }

        nonisolated func pictureInPictureController(
            _ pictureInPictureController: AVPictureInPictureController,
            restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void
        ) {
            // The player screen stays presented while PiP runs, so there is nothing to rebuild.
            completionHandler(true)
        }
    }
}

#if os(macOS)
extension VideoSurface: NSViewRepresentable {
    func makeNSView(context: Context) -> PlayerLayerView { makeView(context.coordinator) }
    func updateNSView(_ view: PlayerLayerView, context: Context) { update(view) }
}

final class PlayerLayerView: NSView {
    let playerLayer = AVPlayerLayer()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
    }

    required init?(coder: NSCoder) { fatalError("not used from a storyboard") }

    override func makeBackingLayer() -> CALayer { playerLayer }
    /// (the mouse is for what's over the picture)
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
#else
extension VideoSurface: UIViewRepresentable {
    func makeUIView(context: Context) -> PlayerLayerView { makeView(context.coordinator) }
    func updateUIView(_ view: PlayerLayerView, context: Context) { update(view) }
}

final class PlayerLayerView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}
#endif
