import UIKit
import VLCKit

/// Conformance lets VLC supply its native sample-buffer PiP output.
final class VLCPictureInPictureView: UIView, VLCPictureInPictureDrawable {
    weak var playback: Playback?

    init(playback: Playback) {
        self.playback = playback
        super.init(frame: .zero)
        backgroundColor = .black
        clipsToBounds = true
        // The container applies real bounds in one non-animated layout pass.
        // UIKit autoresizing would also resize us through PiP's transient bounds.
        autoresizingMask = []
    }

    required init?(coder: NSCoder) { fatalError("Use init(playback:)") }

    override func layoutSubviews() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        UIView.performWithoutAnimation { super.layoutSubviews() }
        CATransaction.commit()
    }

    func stabilizeInlineLayout() {
        guard let container = superview as? VLCVideoContainer else { return }
        UIView.performWithoutAnimation {
            container.setNeedsLayout()
            container.layoutIfNeeded()
        }
    }

    func mediaController() -> (any VLCPictureInPictureMediaControlling)! {
        playback
    }

    func pictureInPictureReady() -> (((any VLCPictureInPictureWindowControlling)?) -> Void)! {
        let generation = playback?.pictureInPictureGeneration
        return { [weak self] controller in
            DispatchQueue.main.async {
                guard let controller, let playback = self?.playback, playback.pictureInPictureGeneration == generation else { return }
                playback.preparePictureInPicture(controller)
            }
        }
    }

    // Newer VLC builds consult this selector; older builds default to automatic PiP.
    @objc func canStartPictureInPictureAutomaticallyFromInline() -> Bool { true }
}

/// Keeps the same VLC drawable and never sends it a temporary zero-sized frame.
final class VLCVideoContainer: UIView {
    private let videoView: VLCPictureInPictureView

    init(videoView: VLCPictureInPictureView) {
        self.videoView = videoView
        super.init(frame: .zero)
        backgroundColor = .black
        clipsToBounds = true
        videoView.removeFromSuperview()
        addSubview(videoView)
    }

    required init?(coder: NSCoder) { fatalError("Use init(videoView:)") }

    override func layoutSubviews() {
        guard bounds.width > 0, bounds.height > 0, videoView.superview === self else {
            super.layoutSubviews()
            return
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        UIView.performWithoutAnimation {
            super.layoutSubviews()
            if videoView.frame != bounds { videoView.frame = bounds }
            videoView.layoutIfNeeded()
        }
        CATransaction.commit()
    }
}
