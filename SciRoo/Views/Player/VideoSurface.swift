import AVKit
import SwiftUI

/// AVPlayerLayer host with Picture in Picture (started from the controls, or automatically when
/// leaving the app during playback).
struct VideoSurface: UIViewRepresentable {
    let model: PlayerModel
    let fill: Bool

    func makeCoordinator() -> Coordinator { Coordinator(model: model) }

    func makeUIView(context: Context) -> PlayerLayerView {
        let view = PlayerLayerView()
        view.backgroundColor = .black
        view.playerLayer.player = model.player
        view.playerLayer.videoGravity = fill ? .resizeAspectFill : .resizeAspect

        if AVPictureInPictureController.isPictureInPictureSupported() {
            let controller: AVPictureInPictureController? = AVPictureInPictureController(playerLayer: view.playerLayer)
            controller?.canStartPictureInPictureAutomaticallyFromInline = true
            controller?.delegate = context.coordinator
            context.coordinator.controller = controller
            model.pictureInPicture = controller
        }
        return view
    }

    func updateUIView(_ view: PlayerLayerView, context: Context) {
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

final class PlayerLayerView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}
