import SwiftUI
import UIKit
import AVFAudio
import MediaPlayer

struct SystemVolumeBridge: UIViewRepresentable {
    @Binding var volume: Double
    let onHardwareVolumeChange: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(volume: $volume, onHardwareVolumeChange: onHardwareVolumeChange)
    }

    func makeUIView(context: Context) -> MPVolumeView {
        let view = MPVolumeView(frame: .zero)
        view.showsRouteButton = false
        context.coordinator.startObserving()
        return view
    }

    func updateUIView(_ uiView: MPVolumeView, context: Context) {
        guard let slider = uiView.subviews.first(where: { $0 is UISlider }) as? UISlider else { return }
        let target = Float(min(max(volume, 0), 1))
        if abs(slider.value - target) > 0.01 {
            DispatchQueue.main.async {
                slider.setValue(target, animated: false)
            }
        }
    }

    static func dismantleUIView(_ uiView: MPVolumeView, coordinator: Coordinator) {
        coordinator.stopObserving()
    }

    final class Coordinator: NSObject {
        @Binding var volume: Double
        let onHardwareVolumeChange: () -> Void
        private var observation: NSKeyValueObservation?

        init(volume: Binding<Double>, onHardwareVolumeChange: @escaping () -> Void) {
            _volume = volume
            self.onHardwareVolumeChange = onHardwareVolumeChange
        }

        func startObserving() {
            observation = AVAudioSession.sharedInstance().observe(\.outputVolume, options: [.new]) { [weak self] _, change in
                guard let self, let newVolume = change.newValue else { return }
                let clamped = min(max(Double(newVolume), 0), 1)
                DispatchQueue.main.async {
                    if abs(self.volume - clamped) > 0.005 {
                        self.volume = clamped
                    }
                    self.onHardwareVolumeChange()
                }
            }
        }

        func stopObserving() {
            observation?.invalidate()
            observation = nil
        }
    }
}
