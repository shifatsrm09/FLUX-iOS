import SwiftUI
import UIKit
import VLCKit

struct VLCVideoSurface: UIViewRepresentable {
    let playback: Playback

    func makeCoordinator() -> Playback { playback }

    func makeUIView(context: Context) -> UIView {
        let view = VLCVideoContainer(videoView: playback.videoView)
        if (playback.player.drawable as? UIView) !== playback.videoView {
            playback.player.drawable = playback.videoView
        }
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        // UIKit lays out on bounds changes. Playback updates must not force
        // the renderer through intermediate SwiftUI presentation frames.
    }

    static func dismantleUIView(_ view: UIView, coordinator: Playback) {
        // A previous host can be dismantled after the next host has already mounted.
        guard coordinator.videoView.superview === view else { return }
        coordinator.videoView.removeFromSuperview()
        if !TelepartySession.shared.active && !coordinator.preservesBackgroundVideo {
            coordinator.stop()
            coordinator.player.drawable = nil
        }
    }
}
