import UIKit
import Combine
import AVFoundation
import VLCKit

/// Conformance lets VLC supply its native sample-buffer PiP output.
final class VLCPictureInPictureView: UIView, VLCPictureInPictureDrawable {
    weak var playback: Playback?
    private(set) var contentAspectRatio: CGFloat?
    private(set) var fillsContainer = false
    private(set) var holdsInlineLayout = false
    let inlineSizeSettled = PassthroughSubject<CGSize, Never>()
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

    private var returningFromPiP = false

    func holdInlineLayout(forPiP: Bool = false) {
        if forPiP { returningFromPiP = true }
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
        // Only the destination geometry matters. AVKit owns the moving
        // sample-buffer layer, which can also remain unready while paused.
        let visible = host.layer.presentation()
        let moving = visible.map { $0.bounds != host.layer.bounds || $0.position != host.layer.position } ?? false
        guard settlement.ready(size, window: window.bounds.size,
                               interval: link.targetTimestamp - link.timestamp, moving: moving) else { return }
        holdsInlineLayout = false
        returningFromPiP = false
        cancelRestore()
        // A rotation can finish after SwiftUI's last geometry notification.
        inlineSizeSettled.send(size)
        stabilizeInlineLayout()
    }

    func resetInlineLayout() {
        returningFromPiP = false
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
            for renderer in subviews where renderer.transform == .identity && renderer.frame != bounds {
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
    // Keep the live drawable at its last committed size while AVKit animates.
    private var committedSize: CGSize?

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
                guard let window,
                      InlineVideoLayout.shouldResizeDuringReturn(from: committedSize, to: bounds.size,
                                                                 window: window.bounds.size) else { return }
            }
            committedSize = bounds.size
            let videoFrame = InlineVideoLayout.frame(in: bounds, ratio: videoView.contentAspectRatio,
                                                    fill: videoView.fillsContainer)
            let localBounds = CGRect(origin: .zero, size: videoFrame.size)
            // Never reset a system presentation transform or invalidate VLC
            // again for the same destination on foreground and PiP callbacks.
            let center = CGPoint(x: videoFrame.midX, y: videoFrame.midY)
            guard videoView.bounds != localBounds || videoView.center != center else { return }
            if videoView.bounds != localBounds { videoView.bounds = localBounds }
            if videoView.center != center { videoView.center = center }
            videoView.setNeedsLayout()
            videoView.layoutIfNeeded()
        }
        CATransaction.commit()
    }
}
