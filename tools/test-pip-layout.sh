#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
source tools/env.sh
{
    cat Sources/Player/InlineVideoLayout.swift
    cat <<'SWIFT'
let portrait = CGSize(width: 393, height: 852)
let landscape = CGSize(width: 852, height: 393)
let inset = CGSize(width: 393, height: 769)
let pip = CGSize(width: 248, height: 140)
for rate in [60, 120] {
    let tick = 1.0 / Double(rate)
    for window in [portrait, landscape] {
        var gate = InlineVideoLayout()
        for _ in 0..<(rate / 4) {
            precondition(!gate.ready(window, window: window, interval: tick, moving: true))
        }
        let other = window == portrait ? landscape : portrait
        for size in [CGSize.zero, pip, other, window, window, inset, window, window] {
            precondition(!gate.ready(size, window: window, interval: tick))
        }
        precondition(gate.ready(window, window: window, interval: tick))
        let bounds = CGRect(origin: .zero, size: window)
        for ratio: CGFloat in [16.0 / 9, 4.0 / 3, 2.35] {
            let fit = InlineVideoLayout.frame(in: bounds, ratio: ratio, fill: false)
            precondition(fit.midX == bounds.midX && fit.midY == bounds.midY)
            if window == portrait {
                precondition(fit.width == window.width && fit.height == window.width / ratio)
            } else { precondition(fit == bounds) }
            precondition(InlineVideoLayout.frame(in: bounds, ratio: ratio, fill: true) == bounds)
        }
    }
    var fallback = InlineVideoLayout()
    for _ in 0..<rate { precondition(!fallback.ready(.zero, window: portrait, interval: tick)) }
    precondition(!fallback.ready(inset, window: portrait, interval: tick))
    precondition(!fallback.ready(inset, window: portrait, interval: tick))
    precondition(fallback.ready(inset, window: portrait, interval: tick))
    print("PASS: \(rate) Hz, interrupted return, rotation, fit, fill, zero and inset bounds")
}
SWIFT
} | swift -
