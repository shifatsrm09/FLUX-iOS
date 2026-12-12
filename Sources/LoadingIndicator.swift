import SwiftUI

struct LoadingIndicator: View {
    let label: String
    var size: CGFloat = 36

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var visible = false
    @State private var spinning = false

    var body: some View {
        Group {
            if reduceMotion {
                if size < 30 {
                    Image(systemName: "hourglass").frame(width: size, height: size)
                } else {
                    Text("Loading…")
                        .font(.subheadline.weight(.medium))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(.black.opacity(0.6), in: Capsule())
                }
            } else {
                Circle()
                    .trim(from: 0.04, to: 0.96)
                    .stroke(AngularGradient(colors: [.white.opacity(0.05), .white], center: .center),
                            style: StrokeStyle(lineWidth: max(2, size / 12), lineCap: .round))
                    .frame(width: size, height: size)
                    .shadow(color: .black.opacity(0.8), radius: 2)
                    .rotationEffect(.degrees(spinning ? 360 : 0))
                    .animation(.linear(duration: 0.85).repeatForever(autoreverses: false), value: spinning)
                    .onAppear { spinning = true }
            }
        }
        .opacity(visible ? 1 : 0)
        .animation(.easeOut(duration: 0.14), value: visible)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(label))
        .allowsHitTesting(false)
        .task {
            // Avoid flashing the ring for short waits.
            do { try await Task.sleep(for: .milliseconds(160)) }
            catch { return }
            visible = true
        }
    }
}
