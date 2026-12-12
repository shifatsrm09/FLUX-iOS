import SwiftUI
import UIKit

let vlcOrange = Color.fluxAccent

struct VLCScrubber: View {
    @Binding var value: Double
    let enabled: Bool
    let onEditingChanged: (Bool) -> Void
    @State private var dragging = false

    var body: some View {
        GeometryReader { geo in
            let width = max(geo.size.width, 1)
            let clamped = min(max(value, 0), 1)
            let thumbSize: CGFloat = dragging ? 16 : 14
            let xOffset = clamped * width

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.white.opacity(0.32))
                    .frame(height: 3)
                Capsule()
                    .fill(vlcOrange)
                    .frame(width: max(0, xOffset), height: 3)
                Circle()
                    .fill(.white)
                    .frame(width: thumbSize, height: thumbSize)
                    .position(x: min(max(xOffset, thumbSize / 2), width - thumbSize / 2), y: geo.size.height / 2)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        guard enabled else { return }
                        if !dragging {
                            dragging = true
                            onEditingChanged(true)
                        }
                        value = min(max(Double(drag.location.x / width), 0), 1)
                    }
                    .onEnded { drag in
                        guard enabled else { return }
                        value = min(max(Double(drag.location.x / width), 0), 1)
                        dragging = false
                        onEditingChanged(false)
                    }
            )
        }
        .frame(height: 24)
        .opacity(enabled ? 1 : 0.45)
    }
}

struct VLCVerticalBar: View {
    let icon: String
    @Binding var value: Double
    var maxValue: Double = 1.0

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white)
            if maxValue > 1.0 {
                Text("\(Int((min(max(value, 0), maxValue) * 100).rounded()))%")
                    .font(.system(size: 10, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(value > 1.0 ? vlcOrange : .white.opacity(0.85))
            }
            GeometryReader { geo in
                let height = max(geo.size.height, 1)
                let clamped = min(max(value, 0), maxValue)
                let normalized = clamped / maxValue
                ZStack(alignment: .bottom) {
                    Capsule()
                        .fill(Color.white.opacity(0.28))
                        .frame(width: 3)
                    Capsule()
                        .fill(value > 1.0 ? vlcOrange : .white)
                        .frame(width: 3, height: height * normalized)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { drag in
                            let progress = 1.0 - Double(drag.location.y / height)
                            value = min(max(progress * maxValue, 0), maxValue)
                        }
                )
            }
            .frame(width: 28, height: 145)
        }
    }
}

struct VLCRotateIcon: View {
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 2.5)
                .stroke(.white, lineWidth: 1.5)
                .frame(width: 15, height: 11)
            Image(systemName: "arrow.triangle.2.circlepath")
                .font(.system(size: 18, weight: .regular))
                .foregroundStyle(.white)
                .opacity(0.001)
            Path { path in
                // Top-right curved arrow
                path.move(to: CGPoint(x: 13, y: 2))
                path.addQuadCurve(to: CGPoint(x: 19, y: 7), control: CGPoint(x: 18, y: 2))
                path.move(to: CGPoint(x: 17, y: 5.5))
                path.addLine(to: CGPoint(x: 19, y: 7.5))
                path.addLine(to: CGPoint(x: 20.5, y: 5))
                // Bottom-left curved arrow
                path.move(to: CGPoint(x: 8, y: 18))
                path.addQuadCurve(to: CGPoint(x: 2, y: 13), control: CGPoint(x: 3, y: 18))
                path.move(to: CGPoint(x: 0.5, y: 15))
                path.addLine(to: CGPoint(x: 2, y: 12.5))
                path.addLine(to: CGPoint(x: 4, y: 14.5))
            }
            .stroke(.white, style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round))
            .frame(width: 21, height: 20)
        }
    }
}

struct VLCPlaylistIcon: View {
    var body: some View {
        ZStack(alignment: .topTrailing) {
            VStack(alignment: .leading, spacing: 3.5) {
                Rectangle().frame(width: 11, height: 1.7)
                Rectangle().frame(width: 18, height: 1.7)
                Rectangle().frame(width: 18, height: 1.7)
            }
            .frame(width: 18, height: 14, alignment: .bottomLeading)
            Image(systemName: "play.fill")
                .font(.system(size: 6.5, weight: .bold))
                .offset(x: 1, y: -1)
        }
        .foregroundStyle(.white)
    }
}

struct VLCLockIcon: View {
    var body: some View {
        ZStack {
            Circle()
                .trim(from: 0.12, to: 0.92)
                .stroke(.white, style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
                .frame(width: 21, height: 21)
                .rotationEffect(.degrees(-25))
            Image(systemName: "lock.fill")
                .font(.system(size: 9.5, weight: .bold))
                .foregroundStyle(.white)
        }
    }
}

struct VLCSpeechBubbleIcon: View {
    var body: some View {
        Image(systemName: "bubble.right")
            .font(.system(size: 18, weight: .regular))
            .foregroundStyle(.white)
    }
}

struct VLCAspectRatioIcon: View {
    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            RoundedRectangle(cornerRadius: 2)
                .stroke(.white, lineWidth: 1.5)
                .frame(width: 20, height: 14)
            RoundedRectangle(cornerRadius: 1)
                .stroke(.white, lineWidth: 1.2)
                .frame(width: 9, height: 7)
                .padding(2)
        }
    }
}
