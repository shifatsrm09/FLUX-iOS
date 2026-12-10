import SwiftUI
import UIKit
import AVFAudio
import VLCKit

struct PlayerScreen: View {
    let url: URL
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var paused = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VLCVideoSurface(url: url, paused: paused)
            VStack {
                HStack {
                    Button { dismiss() } label: {
                        Label("Close", systemImage: "xmark")
                    }
                    Spacer()
                }
                Spacer()
                Button {
                    paused.toggle()
                } label: {
                    Label(paused ? "Play" : "Pause", systemImage: paused ? "play.fill" : "pause.fill")
                }
            }
            .padding(24)
            .buttonStyle(.borderedProminent)
        }
        .onChange(of: scenePhase) { phase in
            if phase != .active { paused = true }
        }
    }
}

// Keep the VLC lifetime separate from SwiftUI view recomputation.
private struct VLCVideoSurface: UIViewRepresentable {
    let url: URL
    let paused: Bool

    final class Coordinator {
        let player = VLCMediaPlayer()
        var currentURL: URL?
        var isPaused = false
        var previousIdleTimer = false
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .black
        context.coordinator.player.drawable = view
        context.coordinator.previousIdleTimer = UIApplication.shared.isIdleTimerDisabled
        UIApplication.shared.isIdleTimerDisabled = true
        // Audio-session errors should not prevent VLC from attempting playback.
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        try? AVAudioSession.sharedInstance().setActive(true)
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        let coordinator = context.coordinator
        if coordinator.currentURL != url {
            coordinator.player.stop()
            coordinator.player.media = VLCMedia(url: url)
            coordinator.currentURL = url
            coordinator.isPaused = paused
            if !paused { coordinator.player.play() }
        } else if coordinator.isPaused != paused {
            coordinator.isPaused = paused
            if paused { coordinator.player.pause() } else { coordinator.player.play() }
        }
        UIApplication.shared.isIdleTimerDisabled = !paused
    }

    static func dismantleUIView(_ view: UIView, coordinator: Coordinator) {
        coordinator.player.stop()
        coordinator.player.drawable = nil
        UIApplication.shared.isIdleTimerDisabled = coordinator.previousIdleTimer
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}
