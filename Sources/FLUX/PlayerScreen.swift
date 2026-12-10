import SwiftUI
import UIKit
import AVFAudio
import VLCKit
import UniformTypeIdentifiers

struct PlayerScreen: View {
    let item: MediaItem
    @State private var episodes: [MediaItem] = []
    @State private var currentItem: MediaItem?
    @State private var searchSubtitle = false
    @State private var importSubtitle = false
    @State private var subtitleError: String?
    @State private var locked = false
    @State private var speed: Float = 1
    @AppStorage("autoplayNext") private var autoplayNext = true
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var playback = Playback()
    @State private var showControls = true
    @State private var scrubbing = false
    @State private var sliderPosition = 0.0
    private let clock = Timer.publish(every: 0.35, on: .main, in: .common).autoconnect()

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VLCVideoSurface(playback: playback)
                .ignoresSafeArea()
                .overlay {
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture { withAnimation(.easeInOut(duration: 0.2)) { showControls.toggle() } }
                        .accessibilityHidden(true)
                }
            if playback.failed {
                VStack(spacing: 14) {
                    Text("The video couldn’t be played.")
                    Button("Retry") { playback.start(item.url) }
                        .buttonStyle(.borderedProminent)
                }
                .padding()
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
            } else if playback.loading {
                ProgressView("Loading video")
                    .padding()
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
            }
            if (showControls || playback.failed) && !locked {
                VStack {
                    HStack(spacing: 14) {
                        Button { dismiss() } label: {
                            Image(systemName: "xmark")
                                .frame(width: 44, height: 44)
                                .background(.thinMaterial, in: Circle())
                        }
                        .accessibilityLabel("Close player")
                        Text((currentItem ?? item).title).font(.headline).lineLimit(2)
                        Spacer()
                    }
                    Spacer()
                    if !playback.failed { controls }
                }
                .padding()
            }
            if locked {
                VStack {
                    HStack {
                        Spacer()
                        Button { locked = false } label: {
                            Label("Unlock", systemImage: "lock.open")
                                .padding().background(.regularMaterial, in: Capsule())
                        }
                    }
                    Spacer()
                }.padding()
            }
        }
        .sheet(isPresented: $searchSubtitle) {
            SubtitleSearchScreen(title: (currentItem ?? item).title) { url in
                if playback.player.addPlaybackSlave(url, type: .subtitle, enforce: true) != 0 {
                    subtitleError = "Couldn’t load the downloaded subtitle."
                }
            }
        }
        .fileImporter(isPresented: $importSubtitle, allowedContentTypes: [.data]) { result in
            do {
                let url = try result.get()
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                let folder = FileManager.default.temporaryDirectory.appendingPathComponent("FLUX Subtitles", isDirectory: true)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let copy = folder.appendingPathComponent(UUID().uuidString).appendingPathExtension(url.pathExtension)
                try FileManager.default.copyItem(at: url, to: copy)
                if playback.player.addPlaybackSlave(copy, type: .subtitle, enforce: true) != 0 {
                    subtitleError = "Couldn’t load this subtitle file."
                }
            } catch { subtitleError = error.localizedDescription }
        }
        .alert("Subtitles", isPresented: Binding(get: { subtitleError != nil }, set: { if !$0 { subtitleError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(subtitleError ?? "") }
        .foregroundStyle(.white)
        .statusBarHidden(!showControls)
        .onAppear { playback.start(item.url) }
        .task {
            if let references = item.episodes {
                episodes = references.map { MediaItem(title: $0.title, url: $0.url, detail: $0.season) }
            } else if item.url.isFileURL {
                episodes = OfflineLibrary.shared.items
            } else {
                let parent = MediaItem(title: "Episodes", url: item.url.deletingLastPathComponent(), kind: .directory)
                episodes = (try? await Catalog.listing(parent))?.filter { $0.kind == .video } ?? []
            }
        }
        .onDisappear { playback.stop() }
        .onChange(of: scenePhase) { phase in
            if phase != .active {
                playback.pause()
                showControls = true
            }
        }
        .onReceive(clock) { _ in
            playback.refresh()
            if playback.playing { playback.player.rate = speed }
            if autoplayNext && playback.finished, let next = nextEpisode {
                currentItem = next
                playback.start(next.url)
            }
        }
    }

    private var controls: some View {
        VStack(spacing: 8) {
            HStack {
                Menu("Playback") {
                    Button("Find Subtitles") { searchSubtitle = true }
                    Button("Import Subtitle") { importSubtitle = true }
                    Menu("Equalizer") {
                        Button("Off") { playback.player.equalizer = nil }
                        ForEach(Array(VLCAudioEqualizer.presets.enumerated()), id: \.offset) { entry in
                            Button(entry.element.name) {
                                playback.player.equalizer = VLCAudioEqualizer(preset: entry.element)
                            }
                        }
                    }
                    Menu("Video Size") {
                        Button("Fit") { playback.player.videoFitMode = .smaller }
                        Button("Fill") { playback.player.videoFitMode = .larger }
                    }
                    Menu("Subtitle Timing") {
                        Button("Earlier by 0.5 seconds") { playback.player.currentVideoSubTitleDelay -= 500_000 }
                        Button("Later by 0.5 seconds") { playback.player.currentVideoSubTitleDelay += 500_000 }
                        Button("Reset") { playback.player.currentVideoSubTitleDelay = 0 }
                    }
                    Menu("Speed") {
                    ForEach([Float(0.5), 0.75, 1, 1.25, 1.5, 2], id: \.self) { rate in
                        Button("\(rate.formatted())×") { speed = rate; playback.player.rate = rate }
                    }
                    }
                }
                Spacer()
                if let next = nextEpisode {
                    Button("Next Episode") { currentItem = next; playback.start(next.url) }
                }
                Button { locked = true } label: { Image(systemName: "lock").frame(width: 44, height: 44) }
                    .accessibilityLabel("Lock playback controls")
            }
            if playback.seekable {
                Slider(value: Binding(
                    get: { scrubbing ? sliderPosition : playback.position },
                    set: { sliderPosition = $0 }
                ), in: 0...1) { editing in
                    if editing {
                        sliderPosition = playback.position
                    } else {
                        playback.seek(sliderPosition)
                    }
                    scrubbing = editing
                }
                .accessibilityLabel("Playback position")
            }
            HStack {
                Text(playback.elapsed).monospacedDigit()
                Spacer()
                Button {
                    playback.toggle()
                } label: {
                    Image(systemName: playback.playing ? "pause.fill" : "play.fill")
                        .frame(minWidth: 44, minHeight: 44)
                }
                .accessibilityLabel(playback.playing ? "Pause" : "Play")
                Spacer()
                Button { playback.jump(-10) } label: {
                    Image(systemName: "gobackward.10").frame(width: 44, height: 44)
                }.accessibilityLabel("Back ten seconds").disabled(!playback.seekable)
                Button { playback.jump(10) } label: {
                    Image(systemName: "goforward.10").frame(width: 44, height: 44)
                }.accessibilityLabel("Forward ten seconds").disabled(!playback.seekable)
                if !playback.audioTracks.isEmpty || !playback.subtitleTracks.isEmpty {
                    Menu {
                        if !playback.audioTracks.isEmpty {
                            Section("Audio") { trackButtons(playback.audioTracks) }
                        }
                        if !playback.subtitleTracks.isEmpty {
                            Section("Subtitles") {
                                Button("Off") { playback.player.deselectAllTextTracks() }
                                trackButtons(playback.subtitleTracks)
                            }
                        }
                    } label: {
                        Image(systemName: "captions.bubble")
                            .frame(minWidth: 44, minHeight: 44)
                    }
                    .accessibilityLabel("Audio and subtitles")
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
    }

    private var nextEpisode: MediaItem? {
        let current = currentItem ?? item
        let sorted = episodes.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        guard let index = sorted.firstIndex(where: { $0.url == current.url }), index + 1 < sorted.count else { return nil }
        let next = sorted[index + 1]
        if let season = current.detail, !season.isEmpty, next.detail == season { return next }
        // Require the same series name to avoid autoplaying an unrelated movie.
        let pattern = #"(?i)(s\d{1,2}e\d{1,3}|episode\s*\d+|ep\s*\d+)"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: current.title, range: NSRange(current.title.startIndex..., in: current.title)),
              let range = Range(match.range, in: current.title) else { return nil }
        let prefix = current.title[..<range.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prefix.isEmpty, next.title.lowercased().hasPrefix(prefix.lowercased()) else { return nil }
        return next
    }

    private func trackButtons(_ tracks: [VLCMediaPlayerTrack]) -> some View {
        ForEach(Array(tracks.enumerated()), id: \.offset) { entry in
            Button {
                entry.element.selectedExclusively = true
                playback.refresh()
            } label: {
                let title = entry.element.trackName ?? "Track \(entry.offset + 1)"
                if entry.element.isSelected {
                    Label(title, systemImage: "checkmark")
                } else {
                    Text(title)
                }
            }
        }
    }
}

private final class Playback: NSObject, ObservableObject, VLCMediaPlayerDelegate {
    let player = VLCMediaPlayer()
    @Published private(set) var loading = true
    @Published private(set) var failed = false
    @Published private(set) var playing = false
    @Published private(set) var seekable = false
    @Published private(set) var position = 0.0
    @Published private(set) var elapsed = "0:00"
    @Published private(set) var audioTracks: [VLCMediaPlayerTrack] = []
    @Published private(set) var subtitleTracks: [VLCMediaPlayerTrack] = []

    private(set) var finished = false
    private var url: URL?
    private var pendingPosition = 0.0
    private var lastPosition = 0.0
    private var selectedDialogue = false
    private var bufferProgress = 1.0
    private var previousIdleTimer: Bool?
    private var openingSince = Date()

    func start(_ url: URL) {
        if self.url != nil { storePosition() }
        self.url = url
        finished = false
        selectedDialogue = false
        player.delegate = self
        if previousIdleTimer == nil { previousIdleTimer = UIApplication.shared.isIdleTimerDisabled }
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        try? AVAudioSession.sharedInstance().setActive(true)
        pendingPosition = savedPosition(for: url)
        lastPosition = pendingPosition
        position = pendingPosition
        bufferProgress = 1
        openingSince = Date()
        elapsed = "0:00"
        failed = false
        loading = true
        player.media = VLCMedia(url: url)
        player.play()
    }

    func pause() {
        player.pause()
        UIApplication.shared.isIdleTimerDisabled = previousIdleTimer ?? false
        storePosition()
    }

    func toggle() {
        if player.isPlaying {
            pause()
        } else if player.state == .stopped, let url {
            start(url)
        } else {
            player.play()
        }
    }

    func jump(_ seconds: Double) {
        guard player.isSeekable else { return }
        if seconds > 0 { player.jumpForward(seconds) }
        else { player.jumpBackward(-seconds) }
    }

    func seek(_ value: Double) {
        guard player.isSeekable else { return }
        player.position = value
        position = value
        lastPosition = value
    }

    func refresh() {
        guard url != nil else { return }
        let state = player.state
        if !failed && (state == .error || (loading && Date().timeIntervalSince(openingSince) > 45 && !player.isPlaying)) {
            failed = true
            loading = false
            player.stop()
        } else if !failed {
            loading = state == .opening || (state == .playing && bufferProgress < 1)
            if state == .playing && player.isSeekable && pendingPosition > 0 {
                seek(pendingPosition)
                pendingPosition = 0
            } else if (state == .playing || state == .paused) && player.isSeekable && player.position.isFinite {
                position = min(max(player.position, 0), 1)
                lastPosition = position
            }
            if state == .stopped && lastPosition >= 0.97 { finished = true; lastPosition = 0 }
        }
        playing = player.isPlaying
        seekable = player.isSeekable
        elapsed = player.time.stringValue ?? "0:00"
        audioTracks = player.audioTracks
        subtitleTracks = player.textTracks
        if !selectedDialogue, UserDefaults.standard.object(forKey: "preferDialogue") as? Bool ?? true,
           let track = subtitleTracks.first(where: {
               let name = ($0.trackName ?? "").lowercased()
               return name.contains("english") && !name.contains("sign") && !name.contains("song")
           }) {
            track.selectedExclusively = true
            selectedDialogue = true
        }
        UIApplication.shared.isIdleTimerDisabled = playing || previousIdleTimer == true
    }

    func mediaPlayerBufferingChanged(_ progress: Float) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.url != nil else { return }
            if self.bufferProgress == 1 && progress < 1 { self.openingSince = Date() }
            self.bufferProgress = Double(progress)
        }
    }

    func stop() {
        guard url != nil else { return }
        storePosition()
        url = nil
        player.delegate = nil
        player.stop()
        UIApplication.shared.isIdleTimerDisabled = previousIdleTimer ?? false
        previousIdleTimer = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func savedPosition(for url: URL) -> Double {
        let positions = UserDefaults.standard.dictionary(forKey: "playbackPositions") as? [String: Double] ?? [:]
        let position = positions[url.absoluteString] ?? 0
        return (0.001..<0.97).contains(position) ? position : 0
    }

    private func storePosition() {
        guard let url else { return }
        var positions = UserDefaults.standard.dictionary(forKey: "playbackPositions") as? [String: Double] ?? [:]
        positions[url.absoluteString] = lastPosition > 0.001 && lastPosition < 0.97 ? lastPosition : nil
        UserDefaults.standard.set(positions, forKey: "playbackPositions")
    }
}

private struct VLCVideoSurface: UIViewRepresentable {
    let playback: Playback

    func makeCoordinator() -> Playback { playback }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .black
        playback.player.drawable = view
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {}

    static func dismantleUIView(_ view: UIView, coordinator: Playback) {
        coordinator.stop()
        coordinator.player.drawable = nil
    }
}
