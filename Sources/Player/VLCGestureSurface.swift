import SwiftUI
import UIKit

struct VLCGestureSurface: UIViewRepresentable {
    let isLocked: Bool
    @Binding var brightness: Double
    @Binding var volume: Double
    let onSingleTap: () -> Void
    let onDoubleTapLeft: () -> Void
    let onDoubleTapRight: () -> Void
    let onTwoFingerTap: () -> Void
    let onBrightnessDrag: (Double) -> Void
    let onVolumeDrag: (Double) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        view.isMultipleTouchEnabled = true

        let singleTap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleSingleTap(_:)))
        singleTap.numberOfTapsRequired = 1
        singleTap.numberOfTouchesRequired = 1

        let doubleTap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleDoubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        doubleTap.numberOfTouchesRequired = 1

        let twoFingerTap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTwoFingerTap(_:)))
        twoFingerTap.numberOfTapsRequired = 1
        twoFingerTap.numberOfTouchesRequired = 2

        let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handlePan(_:)))
        pan.maximumNumberOfTouches = 1

        singleTap.require(toFail: doubleTap)
        singleTap.require(toFail: twoFingerTap)

        view.addGestureRecognizer(singleTap)
        view.addGestureRecognizer(doubleTap)
        view.addGestureRecognizer(twoFingerTap)
        view.addGestureRecognizer(pan)
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.parent = self
    }

    final class Coordinator: NSObject {
        var parent: VLCGestureSurface
        private var panStartValue = 0.0
        private var panIsLeft = true

        init(parent: VLCGestureSurface) {
            self.parent = parent
        }

        @objc func handleSingleTap(_ gesture: UITapGestureRecognizer) {
            parent.onSingleTap()
        }

        @objc func handleDoubleTap(_ gesture: UITapGestureRecognizer) {
            guard !parent.isLocked, let view = gesture.view else { return }
            let location = gesture.location(in: view)
            if location.x < view.bounds.width * 0.5 {
                parent.onDoubleTapLeft()
            } else {
                parent.onDoubleTapRight()
            }
        }

        @objc func handleTwoFingerTap(_ gesture: UITapGestureRecognizer) {
            guard !parent.isLocked else { return }
            parent.onTwoFingerTap()
        }

        @objc func handlePan(_ gesture: UIPanGestureRecognizer) {
            guard !parent.isLocked, let view = gesture.view else { return }
            switch gesture.state {
            case .began:
                let location = gesture.location(in: view)
                panIsLeft = location.x < view.bounds.width * 0.5
                panStartValue = panIsLeft ? parent.brightness : parent.volume
            case .changed:
                let translation = gesture.translation(in: view)
                let height = max(view.bounds.height * 0.55, 160)
                let range = panIsLeft ? 1.0 : 2.0
                let delta = -Double(translation.y / height) * range
                let updated = min(max(panStartValue + delta, 0), range)
                if panIsLeft {
                    parent.onBrightnessDrag(updated)
                } else {
                    parent.onVolumeDrag(updated)
                }
            default:
                break
            }
        }
    }
}
