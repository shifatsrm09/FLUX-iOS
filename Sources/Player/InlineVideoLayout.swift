import Foundation

/// SwiftUI may propose several nonzero sizes before the full-screen host is ready.
struct InlineVideoLayout {
    private var lastSize: CGSize = .zero
    private var stableTime: TimeInterval = 0
    private let returningFromPiP: Bool

    init(returningFromPiP: Bool = false) {
        self.returningFromPiP = returningFromPiP
    }
    private var elapsed: TimeInterval = 0

    static func matchesWindow(_ size: CGSize, window: CGSize) -> Bool {
        size.width > 0 && size.height > 0 && window.width > 0 && window.height > 0 &&
        abs(size.width - window.width) <= 1 && abs(size.height - window.height) <= 1
    }

    mutating func ready(_ size: CGSize, window: CGSize, interval: TimeInterval, moving: Bool = false) -> Bool {
        guard size.width > 0, size.height > 0 else {
            stableTime = 0
            return false
        }
        elapsed += interval
        // Bound the wait even if a renderer never reports ready (e.g. paused).
        if elapsed >= 1 { return true }
        guard !moving,
              Self.matchesWindow(size, window: window) || elapsed >= 0.5 else {
            stableTime = 0
            return false
        }
        // Some presentation hosts are permanently inset. Accept their own
        // settled bounds after the transition, never a zero-sized drawable.
        stableTime = size == lastSize ? stableTime + interval : interval
        lastSize = size
        // A renderer can reattach several display ticks after the host settles.
        return returningFromPiP ? elapsed >= 0.18 && stableTime >= 0.08 : stableTime >= 3 * interval
    }

    static func frame(in bounds: CGRect, ratio: CGFloat?, fill: Bool) -> CGRect {
        guard bounds.height > bounds.width, !fill, let ratio, ratio.isFinite, ratio > 0 else { return bounds }
        let width = min(bounds.width, bounds.height * ratio)
        let height = width / ratio
        return CGRect(x: bounds.midX - width / 2, y: bounds.midY - height / 2, width: width, height: height)
    }
}
