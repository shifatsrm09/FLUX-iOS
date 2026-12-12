import UIKit
import VLCKit

/// Conformance lets VLC supply its native sample-buffer PiP output.
final class VLCPictureInPictureView: UIView, VLCPictureInPictureDrawable {
    weak var playback: Playback?
    private(set) var contentAspectRatio: CGFloat?
    private(set) var fillsContainer = false
    private(set) var holdsInlineLayout = false
    private var pendingRestore: DispatchWorkItem?

    func holdInlineLayout() {
        pendingRestore?.cancel()
        pendingRestore = nil
        holdsInlineLayout = true
    }

    func restoreInlineLayout() {
        guard holdsInlineLayout, pendingRestore == nil else { return }
        // Let the foreground and PiP callbacks finish before measuring the host.
        let restore = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pendingRestore = nil
            self.holdsInlineLayout = false
            self.stabilizeInlineLayout()
        }
        pendingRestore = restore
        DispatchQueue.main.async(execute: restore)
    }

    func resetInlineLayout() {
        pendingRestore?.cancel()
        pendingRestore = nil
        holdsInlineLayout = false
        contentAspectRatio = nil
        fillsContainer = false
        stabilizeInlineLayout()
    }

    func updateVideoGeometry(size: CGSize, aspectRatio: String?, fillsContainer: Bool) {
        var ratio: CGFloat?
        if size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0 {
            ratio = size.width / size.height
        }
        if let aspectRatio {
            let parts = aspectRatio.split(separator: ":").compactMap { Double($0) }
            if parts.count == 2, parts[0].isFinite, parts[1].isFinite, parts[0] > 0, parts[1] > 0 {
                ratio = CGFloat(parts[0] / parts[1])
            }
        }
        // VLC can briefly report zero dimensions when returning its output.
        if ratio == nil && contentAspectRatio != nil { return }
        guard ratio != contentAspectRatio || self.fillsContainer != fillsContainer else { return }
        contentAspectRatio = ratio
        self.fillsContainer = fillsContainer
        stabilizeInlineLayout()
    }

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

    override func addSubview(_ view: UIView) {
        // VLC creates its renderer and subtitle views asynchronously, sometimes
        // before the SwiftUI host has received its final bounds.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        UIView.performWithoutAnimation {
            super.addSubview(view)
            view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            if bounds.width > 0, bounds.height > 0 { view.frame = bounds }
        }
        CATransaction.commit()
        setNeedsLayout()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { stabilizeInlineLayout() }
    }

    override func layoutSubviews() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        UIView.performWithoutAnimation {
            super.layoutSubviews()
            guard bounds.width > 0, bounds.height > 0 else { return }
            // Only resize VLC's top-level hosts. Its internal video layers retain
            // responsibility for aspect ratio, rotation, and PiP rendering.
            for renderer in subviews where renderer.frame != bounds {
                renderer.frame = bounds
                renderer.setNeedsLayout()
                renderer.layoutIfNeeded()
            }
        }
        CATransaction.commit()
    }

    func stabilizeInlineLayout() {
        guard !holdsInlineLayout, let container = superview as? VLCVideoContainer else { return }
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
        guard !videoView.holdsInlineLayout, bounds.width > 0, bounds.height > 0, videoView.superview === self else {
            super.layoutSubviews()
            return
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        UIView.performWithoutAnimation {
            super.layoutSubviews()
            var videoFrame = bounds
            if bounds.height > bounds.width, !videoView.fillsContainer,
               let ratio = videoView.contentAspectRatio, ratio.isFinite, ratio > 0 {
                // VLC lays subtitles out inside its drawable. In portrait, make
                // that drawable the fitted video rectangle, not the letterbox.
                let width = min(bounds.width, bounds.height * ratio)
                let height = width / ratio
                videoFrame = CGRect(x: bounds.midX - width / 2, y: bounds.midY - height / 2,
                                    width: width, height: height)
            }
            let localBounds = CGRect(origin: .zero, size: videoFrame.size)
            if videoView.transform != .identity { videoView.transform = .identity }
            if videoView.bounds != localBounds { videoView.bounds = localBounds }
            let center = CGPoint(x: videoFrame.midX, y: videoFrame.midY)
            if videoView.center != center { videoView.center = center }
            videoView.setNeedsLayout()
            videoView.layoutIfNeeded()
        }
        CATransaction.commit()
    }
}
