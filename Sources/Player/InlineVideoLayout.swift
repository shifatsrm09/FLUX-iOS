import Foundation

/// SwiftUI may propose several nonzero sizes before the full-screen host is ready.
struct InlineVideoLayout {
    private var lastSize: CGSize = .zero
    private var consecutive = 0
    private var elapsed: TimeInterval = 0

    static func matchesWindow(_ size: CGSize, window: CGSize) -> Bool {
        size.width > 0 && size.height > 0 && window.width > 0 && window.height > 0 &&
        abs(size.width - window.width) <= 1 && abs(size.height - window.height) <= 1
    }

    mutating func ready(_ size: CGSize, window: CGSize, interval: TimeInterval, moving: Bool = false) -> Bool {
        elapsed += interval
        guard !moving || elapsed >= 1, size.width > 0, size.height > 0,
              Self.matchesWindow(size, window: window) || elapsed >= 0.5 else {
            consecutive = 0
            return false
        }
        // Some presentation hosts are permanently inset. Accept their own
        // settled bounds after the transition, never a zero-sized drawable.
        consecutive = size == lastSize ? consecutive + 1 : 1
        lastSize = size
        return consecutive >= 3
    }

    static func frame(in bounds: CGRect, ratio: CGFloat?, fill: Bool) -> CGRect {
        guard bounds.height > bounds.width, !fill, let ratio, ratio.isFinite, ratio > 0 else { return bounds }
        let width = min(bounds.width, bounds.height * ratio)
        let height = width / ratio
        return CGRect(x: bounds.midX - width / 2, y: bounds.midY - height / 2, width: width, height: height)
    }
}
