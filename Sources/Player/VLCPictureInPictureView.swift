import UIKit
import VLCKit

/// Conformance lets VLC supply its native sample-buffer PiP output.
final class VLCPictureInPictureView: UIView, VLCPictureInPictureDrawable {
    weak var playback: Playback?
    private(set) var contentAspectRatio: CGFloat?
    private(set) var fillsContainer = false
    private(set) var holdsInlineLayout = false
    private var restoreLink: CADisplayLink?
    private var settlement = InlineVideoLayout()
    private var nativeRatio: CGFloat?

    func holdInlineLayout() {
        cancelRestore()
        holdsInlineLayout = true
    }

    private func cancelRestore() {
        restoreLink?.invalidate()
        restoreLink = nil
        settlement = InlineVideoLayout()
    }

    func restoreInlineLayout() {
        guard holdsInlineLayout, restoreLink == nil, window != nil,
              playback?.pictureInPictureActive == false,
              UIApplication.shared.applicationState == .active else { return }
        // Size the inline target immediately if already full screen. Keep the
        // geometry guard up while AVKit hands the renderer back to VLC.
        let link = CADisplayLink(target: self, selector: #selector(checkReturn(_:)))
        restoreLink = link
        link.add(to: .main, forMode: .common)
        superview?.setNeedsLayout()
    }

    @objc private func checkReturn(_ link: CADisplayLink) {
        guard link === restoreLink else { return }
        guard let window, let host = superview as? VLCVideoContainer,
              UIApplication.shared.applicationState == .active,
              playback?.pictureInPictureActive == false else {
            cancelRestore()
            return
        }
        let size = host.bounds.size
        guard size.width > 0, size.height > 0 else {
            cancelRestore() // The next nonzero host layout restarts settlement.
            return
        }
        // Model bounds can be final while the visible host is still scaling.
        let moving = host.layer.presentation().map {
            !InlineVideoLayout.matchesWindow($0.bounds.size, window: size) ||
            !CATransform3DEqualToTransform($0.transform, host.layer.transform)
        } ?? false
        let ready = settlement.ready(size, window: window.bounds.size,
                                     interval: link.targetTimestamp - link.timestamp, moving: moving)
        if ready {
            cancelRestore()
            holdsInlineLayout = false
        }
        if ready || InlineVideoLayout.matchesWindow(size, window: window.bounds.size) {
            stabilizeInlineLayout()
            // Disabling implicit animations doesn't remove a bounds animation
            // already running on the returning inline host. Leave AVKit alone.
            for view in [self as UIView] + subviews {
                for key in view.layer.animationKeys() ?? [] {
                    guard let animation = view.layer.animation(forKey: key) as? CAPropertyAnimation,
                          let path = animation.keyPath,
                          ["bounds", "position", "transform"].contains(where: { path == $0 || path.hasPrefix($0 + ".") })
                    else { continue }
                    view.layer.removeAnimation(forKey: key)
                }
            }
        }
    }

    func resetInlineLayout() {
        cancelRestore()
        holdsInlineLayout = false
        nativeRatio = nil
        contentAspectRatio = nil
        fillsContainer = false
        stabilizeInlineLayout()
    }

    func updateVideoGeometry(size: CGSize, aspectRatio: String?, fillsContainer: Bool) {
        // PiP output dimensions are not the source video's aspect ratio.
        if (!holdsInlineLayout || nativeRatio == nil), size.width.isFinite, size.height.isFinite,
           size.width > 0, size.height > 0 {
            nativeRatio = size.width / size.height
        }
        var ratio = nativeRatio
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
        guard window != nil else { cancelRestore(); return }
        stabilizeInlineLayout()
        restoreInlineLayout()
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
        if videoView.holdsInlineLayout { videoView.restoreInlineLayout() }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        UIView.performWithoutAnimation {
            super.layoutSubviews()
            if videoView.holdsInlineLayout {
                // When FLUX is visible behind PiP, prepare the final destination
                // before closing PiP, including after a phone rotation.
                guard let window, UIApplication.shared.applicationState == .active,
                      InlineVideoLayout.matchesWindow(bounds.size, window: window.bounds.size) else { return }
            }
            let videoFrame = InlineVideoLayout.frame(in: bounds, ratio: videoView.contentAspectRatio,
                                                    fill: videoView.fillsContainer)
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
