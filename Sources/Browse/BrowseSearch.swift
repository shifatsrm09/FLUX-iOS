import SwiftUI
import UIKit

// Only the header subscribes to finger movement. Keep the catalog and
// search results out of the per-frame SwiftUI update path.
final class SearchPull: ObservableObject {
    @Published var distance: CGFloat = 0
}

struct SearchReveal: ViewModifier {
    @ObservedObject var pull: SearchPull
    let expanded: Bool

    func body(content: Content) -> some View {
        let progress = expanded ? CGFloat(1) : min(0.7, pull.distance / 180)
        SearchHeight(progress: progress) {
            content
        }
        .clipped()
        .opacity(Double(min(1, progress * 3)))
    }
}

// Interpolate a numeric fraction of the intrinsic height. Switching between
// zero and an unspecified frame height can snap directly to full size.
private struct SearchHeight: Layout {
    var progress: CGFloat
    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let size = subviews[0].sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        return CGSize(width: size.width, height: size.height * progress)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews[0].place(at: bounds.origin, anchor: .topLeading,
                          proposal: ProposedViewSize(width: bounds.width, height: nil))
    }
}

// Observe the existing vertical scroll pan without competing with its recognition.
// Translation measures finger travel even when the scroll view barely rubber-bands.
struct BrowsePanObserver: UIViewRepresentable {
    let canReveal: Bool
    let preview: SearchPull?
    let action: (Bool) -> Void

    func makeUIView(context: Context) -> Probe {
        let probe = Probe()
        probe.isUserInteractionEnabled = false
        probe.canReveal = canReveal
        probe.preview = preview
        probe.action = action
        return probe
    }

    func updateUIView(_ view: Probe, context: Context) {
        view.canReveal = canReveal
        view.preview = preview
        view.action = action
        view.attach()
    }

    static func dismantleUIView(_ view: Probe, coordinator: ()) { view.detach() }

    final class Probe: UIView {
        var action: ((Bool) -> Void)?
        private weak var scroll: UIScrollView?
        var canReveal = false
        weak var preview: SearchPull?
        private let feedback = UIImpactFeedbackGenerator(style: .medium)
        private var armed = false
        private var startedAtTop = false

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window == nil { detach() } else { attach() }
        }

        func attach() {
            guard window != nil else { return }
            var parent = superview
            while let ancestor = parent {
                if let candidate = ancestor as? UIScrollView {
                    guard candidate !== scroll else { return }
                    detach()
                    scroll = candidate
                    candidate.alwaysBounceVertical = true
                    candidate.panGestureRecognizer.addTarget(self, action: #selector(panned(_:)))
                    return
                }
                parent = ancestor.superview
            }
        }

        func detach() {
            if let preview, preview.distance > 0 {
                DispatchQueue.main.async { preview.distance = 0 }
            }
            scroll?.panGestureRecognizer.removeTarget(self, action: #selector(panned(_:)))
            scroll = nil
        }

        private func cancelPreview() {
            guard let preview, preview.distance > 0 else { return }
            withAnimation(.easeOut(duration: 0.2)) { preview.distance = 0 }
        }

        @objc private func panned(_ pan: UIPanGestureRecognizer) {
            guard let scroll else { return }
            let travel = pan.translation(in: scroll.window)
            switch pan.state {
            case .began:
                armed = false
                startedAtTop = scroll.contentOffset.y + scroll.adjustedContentInset.top <= 3
                if startedAtTop && canReveal { feedback.prepare() }
            case .changed, .ended:
                break
            default:
                armed = false
                cancelPreview()
                return
            }

            let vertical = abs(travel.y) > abs(travel.x)
            if !armed && startedAtTop && canReveal && vertical && travel.y >= 20 {
                armed = true
                feedback.impactOccurred(intensity: 0.85)
            }

            if pan.state != .ended {
                if let preview, startedAtTop && canReveal {
                    // The scroll view already contributes its own rubber-band travel.
                    let distance = max(0, min(travel.y, 2 * (travel.y - abs(travel.x))))
                    if preview.distance != distance { preview.distance = distance }
                }
                return
            }
            if vertical && armed && canReveal && travel.y >= 10 {
                action?(true)
            } else {
                cancelPreview()
                if vertical && travel.y <= -18 { action?(false) }
            }
        }
    }
}

struct SearchServerPicker: View {
    @Binding var serverName: String
    let servers: [MediaServer]
    let onSelect: () -> Void

    var body: some View {
        Menu {
            ForEach(servers) { server in
                Button {
                    serverName = server.rawValue
                    onSelect()
                } label: {
                    if serverName == server.rawValue {
                        Label(server.rawValue, systemImage: "checkmark")
                    } else {
                        Text(server.rawValue)
                    }
                }
            }
        } label: {
            HStack(spacing: 8) {
                Text("Media server").foregroundStyle(.secondary)
                Spacer(minLength: 8)
                Text(serverName).foregroundStyle(.primary)
                Image(systemName: "chevron.down")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .font(.subheadline)
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Media server")
        .accessibilityValue(serverName)
    }
}
