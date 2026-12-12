import UIKit
import AVFoundation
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

    // AVKit may move the sample-buffer layer away from the inline view in PiP.
    // Keep weak references so pausing can still release its sleep assertion.
    private let displays = NSHashTable<AVSampleBufferDisplayLayer>.weakObjects()
    private var displayAwake = false

    func setDisplayAwake(_ awake: Bool, rescan: Bool = false) {
        guard rescan || awake != displayAwake else { return }
        displayAwake = awake
        findDisplays(in: layer)
        for display in displays.allObjects where display.preventsDisplaySleepDuringVideoPlayback != awake {
            display.preventsDisplaySleepDuringVideoPlayback = awake
        }
    }

    private func findDisplays(in layer: CALayer) {
        if let display = layer as? AVSampleBufferDisplayLayer {
            displays.add(display)
            return
        }
        for child in layer.sublayers ?? [] { findDisplays(in: child) }
    }

    private(set) var returningFromPiP = false

    func holdInlineLayout(forPiP: Bool = false) {
        if forPiP {
            returningFromPiP = true
            (superview as? VLCVideoContainer)?.coverForPiP()
        }
        cancelRestore()
        holdsInlineLayout = true
    }

    private func cancelRestore() {
        restoreLink?.invalidate()
        restoreLink = nil
        settlement = InlineVideoLayout(returningFromPiP: returningFromPiP)
    }

    @objc private func becameActive(_ notification: Notification) { restoreInlineLayout() }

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
        // Let VLC finish its own animations under the cover. Cancelling a
        // running bounds animation can itself cause a one-frame size jump.
        let moving = Self.isTransitioning(host.layer)
        guard settlement.ready(size, window: window.bounds.size,
                               interval: link.targetTimestamp - link.timestamp, moving: moving) else { return }
        holdsInlineLayout = false
        let reveal = returningFromPiP
        returningFromPiP = false
        cancelRestore()
        stabilizeInlineLayout()
        if reveal { host.revealAfterPiP(animated: true) }
    }

    private static func isTransitioning(_ layer: CALayer) -> Bool {
        if #available(iOS 17.4, *), let display = layer as? AVSampleBufferDisplayLayer, !display.isReadyForDisplay { return true }
        if let visible = layer.presentation(),
           visible.bounds != layer.bounds || visible.position != layer.position ||
           !CATransform3DEqualToTransform(visible.transform, layer.transform) { return true }
        return layer.sublayers?.contains(where: { isTransitioning($0) }) == true
    }

    func resetInlineLayout() {
        returningFromPiP = false
        (superview as? VLCVideoContainer)?.revealAfterPiP(animated: false)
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
        // ScenePhase may become active before UIApplication does.
        NotificationCenter.default.addObserver(self, selector: #selector(becameActive(_:)),
                                               name: UIApplication.didBecomeActiveNotification, object: nil)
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
            setDisplayAwake(displayAwake, rescan: true)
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
    // A sibling keeps the VLC drawable live and leaves system PiP untouched.
    private let cover = UIView()

    func coverForPiP() {
        cover.layer.removeAllAnimations()
        cover.alpha = 1
    }

    func revealAfterPiP(animated: Bool) {
        guard animated, !UIAccessibility.isReduceMotionEnabled else {
            cover.layer.removeAllAnimations()
            cover.alpha = 0
            return
        }
        UIView.animate(withDuration: 0.12, delay: 0, options: [.curveEaseOut, .beginFromCurrentState]) {
            self.cover.alpha = 0
        }
    }

    init(videoView: VLCPictureInPictureView) {
        self.videoView = videoView
        super.init(frame: .zero)
        backgroundColor = .black
        clipsToBounds = true
        videoView.removeFromSuperview()
        addSubview(videoView)
        cover.backgroundColor = .black
        cover.isUserInteractionEnabled = false
        cover.alpha = videoView.returningFromPiP ? 1 : 0
        cover.frame = bounds
        cover.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(cover)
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
