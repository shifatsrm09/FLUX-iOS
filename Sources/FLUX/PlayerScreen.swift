import SwiftUI
import Combine
import UIKit
import AVFAudio
import AVKit
import MediaPlayer
import VLCKit
import UniformTypeIdentifiers

private let vlcOrange = Color(red: 1.0, green: 0.533, blue: 0.0)

struct PlayerScreen: View {
    let item: MediaItem
    @State private var episodes: [MediaItem] = []
    @State private var currentItem: MediaItem?
    @State private var searchSubtitle = false
    @State private var importSubtitle = false
    @State private var showPlaylist = false
    @State private var subtitleError: String?
    @State private var locked = false
    @State private var showUnlockHint = false
    @State private var speed: Float = 1
    @State private var videoFilled = false
    @State private var isLandscape = false
    @State private var brightness: Double = Double(UIScreen.main.brightness)
    @State private var volume: Double = Double(AVAudioSession.sharedInstance().outputVolume)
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
                        .onTapGesture {
                            if locked {
                                withAnimation(.easeInOut(duration: 0.2)) { showUnlockHint.toggle() }
                            } else {
                                withAnimation(.easeInOut(duration: 0.2)) { showControls.toggle() }
                            }
                        }
                        .accessibilityHidden(true)
                }

            // Hidden system volume bridge so vertical volume drags update iOS output volume.
            SystemVolumeBridge(volume: $volume)
                .frame(width: 0, height: 0)
                .opacity(0.001)
                .allowsHitTesting(false)

            if playback.failed {
                VStack(spacing: 14) {
                    Text("The video couldn’t be played.")
                    Button("Retry") { playback.start((currentItem ?? item).url) }
                        .buttonStyle(.borderedProminent)
                        .tint(vlcOrange)
                }
                .padding()
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
            } else if playback.loading {
                ProgressView("Loading video")
                    .tint(vlcOrange)
                    .padding()
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
            }

            if (showControls || playback.failed) && !locked {
                ZStack {
                    // Subtle top and bottom scrims matching VLC's overlay contrast.
                    VStack(spacing: 0) {
                        LinearGradient(
                            colors: [.black.opacity(0.68), .clear],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                        .frame(height: 110)
                        Spacer()
                        LinearGradient(
                            colors: [.clear, .black.opacity(0.78)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                        .frame(height: 170)
                    }
                    .ignoresSafeArea()
                    .allowsHitTesting(false)

                    VStack(spacing: 0) {
                        topBar
                        Spacer()
                        if !playback.failed {
                            sideSliders
                            Spacer()
                            controls
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                }
            }

            if locked && showUnlockHint {
                VStack {
                    HStack {
                        Button {
                            locked = false
                            showUnlockHint = false
                            showControls = true
                        } label: {
                            Image(systemName: "lock.open")
                                .font(.title3.weight(.medium))
                                .frame(width: 44, height: 44)
                                .background(.black.opacity(0.55), in: Circle())
                        }
                        .accessibilityLabel("Unlock playback controls")
                        Spacer()
                    }
                    Spacer()
                }
                .padding()
            }
        }
        .sheet(isPresented: $searchSubtitle) {
            SubtitleSearchScreen(title: (currentItem ?? item).title) { url in
                if playback.player.addPlaybackSlave(url, type: .subtitle, enforce: true) != 0 {
                    subtitleError = "Couldn’t load the downloaded subtitle."
                }
            }
        }
        .sheet(isPresented: $showPlaylist) {
            NavigationStack {
                List {
                    let list = sortedEpisodes.isEmpty ? [currentItem ?? item] : sortedEpisodes
                    ForEach(list) { ep in
                        Button {
                            currentItem = ep
                            playback.start(ep.url)
                            showPlaylist = false
                        } label: {
                            HStack {
                                Text(ep.title)
                                    .foregroundStyle(.primary)
                                Spacer()
                                if ep.url == (currentItem ?? item).url {
                                    Image(systemName: "speaker.wave.2.fill")
                                        .foregroundStyle(vlcOrange)
                                }
                            }
                        }
                    }
                }
                .navigationTitle("Playlist")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Done") { showPlaylist = false }
                    }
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

    private var topBar: some View {
        HStack(spacing: 12) {
            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .font(.title3.weight(.medium))
                    .frame(width: 36, height: 36)
            }
            .accessibilityLabel("Close player")

            Text((currentItem ?? item).title)
                .font(.subheadline.weight(.medium))
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 14) {
                Button {
                    isLandscape.toggle()
                    requestOrientation(landscape: isLandscape)
                } label: {
                    Image(systemName: "rectangle.portrait.rotate")
                        .font(.system(size: 18, weight: .medium))
                        .frame(width: 32, height: 32)
                }
                .accessibilityLabel("Rotate screen")

                Button { showPlaylist = true } label: {
                    VLCPlaylistIcon()
                        .frame(width: 32, height: 32)
                }
                .accessibilityLabel("Playlist")

                VLCAirPlayButton()
                    .frame(width: 32, height: 32)
                    .accessibilityLabel("AirPlay")
            }
        }
        .foregroundStyle(.white)
    }

    private var sideSliders: some View {
        HStack {
            VLCVerticalBar(
                icon: "sun.max.fill",
                value: Binding(
                    get: { brightness },
                    set: {
                        brightness = $0
                        UIScreen.main.brightness = CGFloat($0)
                    }
                )
            )
            Spacer()
            VLCVerticalBar(
                icon: "speaker.wave.2.fill",
                value: $volume
            )
        }
        .padding(.horizontal, 4)
    }

    private var controls: some View {
        VStack(spacing: 8) {
            HStack {
                Text(scrubbing ? Playback.formatTime(fromFraction: sliderPosition, elapsedText: playback.elapsed, currentPosition: playback.position) : playback.elapsed)
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(vlcOrange)
                Spacer()
                Text(playback.durationText)
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(.white)
            }

            VLCScrubber(
                value: Binding(
                    get: { scrubbing ? sliderPosition : playback.position },
                    set: { sliderPosition = $0 }
                ),
                enabled: playback.seekable,
                onEditingChanged: { editing in
                    if editing {
                        sliderPosition = playback.position
                    } else {
                        playback.seek(sliderPosition)
                    }
                    scrubbing = editing
                }
            )
            .accessibilityLabel("Playback position")

            HStack {
                HStack(spacing: 18) {
                    Button {
                        locked = true
                        showUnlockHint = false
                    } label: {
                        Image(systemName: "lock.circle")
                            .font(.system(size: 22, weight: .regular))
                            .frame(width: 36, height: 36)
                    }
                    .accessibilityLabel("Lock playback controls")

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
                        Section("Subtitle Tools") {
                            Button("Find Subtitles") { searchSubtitle = true }
                            Button("Import Subtitle") { importSubtitle = true }
                            Menu("Subtitle Timing") {
                                Button("Earlier by 0.5 seconds") { playback.player.currentVideoSubTitleDelay -= 500_000 }
                                Button("Later by 0.5 seconds") { playback.player.currentVideoSubTitleDelay += 500_000 }
                                Button("Reset") { playback.player.currentVideoSubTitleDelay = 0 }
                            }
                        }
                    } label: {
                        Image(systemName: "captions.bubble")
                            .font(.system(size: 20, weight: .regular))
                            .frame(width: 36, height: 36)
                    }
                    .accessibilityLabel("Audio and subtitles")
                }

                Spacer()

                HStack(spacing: 24) {
                    Button {
                        if let prev = previousEpisode {
                            currentItem = prev
                            playback.start(prev.url)
                        } else {
                            playback.jump(-10)
                        }
                    } label: {
                        Image(systemName: "backward.end.fill")
                            .font(.system(size: 20, weight: .semibold))
                            .frame(width: 36, height: 36)
                    }
                    .accessibilityLabel(previousEpisode != nil ? "Previous episode" : "Back ten seconds")

                    Button {
                        playback.toggle()
                    } label: {
                        ZStack {
                            Circle()
                                .stroke(.white, lineWidth: 2)
                                .frame(width: 44, height: 44)
                            Image(systemName: playback.playing ? "pause.fill" : "play.fill")
                                .font(.system(size: 18, weight: .bold))
                                .offset(x: playback.playing ? 0 : 1)
                        }
                    }
                    .accessibilityLabel(playback.playing ? "Pause" : "Play")

                    Button {
                        if let next = nextEpisode {
                            currentItem = next
                            playback.start(next.url)
                        } else {
                            playback.jump(10)
                        }
                    } label: {
                        Image(systemName: "forward.end.fill")
                            .font(.system(size: 20, weight: .semibold))
                            .frame(width: 36, height: 36)
                    }
                    .accessibilityLabel(nextEpisode != nil ? "Next episode" : "Forward ten seconds")
                }

                Spacer()

                HStack(spacing: 18) {
                    Button {
                        videoFilled.toggle()
                        playback.player.videoFitMode = videoFilled ? .larger : .smaller
                    } label: {
                        Image(systemName: videoFilled ? "rectangle.arrowtriangle.2.inward" : "rectangle.inset.filled")
                            .font(.system(size: 20, weight: .regular))
                            .frame(width: 36, height: 36)
                    }
                    .accessibilityLabel(videoFilled ? "Fit video" : "Fill video")

                    Menu {
                        Menu("Speed") {
                            ForEach([Float(0.5), 0.75, 1, 1.25, 1.5, 2], id: \.self) { rate in
                                Button {
                                    speed = rate
                                    playback.player.rate = rate
                                } label: {
                                    if speed == rate {
                                        Label("\(rate.formatted())×", systemImage: "checkmark")
                                    } else {
                                        Text("\(rate.formatted())×")
                                    }
                                }
                            }
                        }
                        Button("Back 10s") { playback.jump(-10) }
                            .disabled(!playback.seekable)
                        Button("Forward 10s") { playback.jump(10) }
                            .disabled(!playback.seekable)
                        Menu("Equalizer") {
                            Button("Off") { playback.player.equalizer = nil }
                            ForEach(Array(VLCAudioEqualizer.presets.enumerated()), id: \.offset) { entry in
                                Button(entry.element.name) {
                                    playback.player.equalizer = VLCAudioEqualizer(preset: entry.element)
                                }
                            }
                        }
                        Menu("Video Size") {
                            Button("Fit") { videoFilled = false; playback.player.videoFitMode = .smaller }
                            Button("Fill") { videoFilled = true; playback.player.videoFitMode = .larger }
                        }
                        Divider()
                        Button("Find Subtitles") { searchSubtitle = true }
                        Button("Import Subtitle") { importSubtitle = true }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 20, weight: .semibold))
                            .frame(width: 36, height: 36)
                    }
                    .accessibilityLabel("More playback options")
                }
            }
            .foregroundStyle(.white)
            .padding(.top, 2)
        }
    }

    private var sortedEpisodes: [MediaItem] {
        episodes.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    private var previousEpisode: MediaItem? {
        let current = currentItem ?? item
        let sorted = sortedEpisodes
        guard let index = sorted.firstIndex(where: { $0.url == current.url }), index > 0 else { return nil }
        return sorted[index - 1]
    }

    private func requestOrientation(landscape: Bool) {
        guard let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene else { return }
        let mask: UIInterfaceOrientationMask = landscape ? .landscapeRight : .portrait
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: mask)) { _ in }
    }

    private var nextEpisode: MediaItem? {
        let current = currentItem ?? item
        let sorted = sortedEpisodes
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

    private func trackButtons(_ tracks: [VLCMediaPlayer.Track]) -> some View {
        ForEach(Array(tracks.enumerated()), id: \.offset) { entry in
            Button {
                entry.element.isSelectedExclusively = true
                playback.refresh()
            } label: {
                let title = entry.element.trackName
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
    @Published private(set) var durationText = "--:--"
    @Published private(set) var audioTracks: [VLCMediaPlayer.Track] = []
    @Published private(set) var subtitleTracks: [VLCMediaPlayer.Track] = []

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
        durationText = "--:--"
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
        elapsed = player.time.stringValue
        if position > 0.005, let elapsedSeconds = Self.parseSeconds(elapsed) {
            durationText = Self.formatSeconds(elapsedSeconds / position)
        }
        audioTracks = player.audioTracks
        subtitleTracks = player.textTracks
        if !selectedDialogue, UserDefaults.standard.object(forKey: "preferDialogue") as? Bool ?? true,
           let track = subtitleTracks.first(where: {
               let name = $0.trackName.lowercased()
               return name.contains("english") && !name.contains("sign") && !name.contains("song")
           }) {
            track.isSelectedExclusively = true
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

    static func formatTime(fromFraction fraction: Double, elapsedText: String, currentPosition: Double) -> String {
        guard currentPosition > 0.005, let currentSeconds = parseSeconds(elapsedText) else {
            return elapsedText
        }
        let total = currentSeconds / currentPosition
        return formatSeconds(total * min(max(fraction, 0), 1))
    }

    static func parseSeconds(_ text: String) -> Double? {
        let parts = text.split(separator: ":").compactMap { Double($0) }
        switch parts.count {
        case 2: return parts[0] * 60 + parts[1]
        case 3: return parts[0] * 3600 + parts[1] * 60 + parts[2]
        default: return nil
        }
    }

    static func formatSeconds(_ raw: Double) -> String {
        guard raw.isFinite, raw >= 0 else { return "--:--" }
        let total = Int(raw.rounded())
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let seconds = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, seconds)
        }
        return String(format: "%d:%02d", minutes, seconds)
    }
}

private struct VLCScrubber: View {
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
        .frame(height: 26)
        .opacity(enabled ? 1 : 0.45)
    }
}

private struct VLCVerticalBar: View {
    let icon: String
    @Binding var value: Double

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white)
            GeometryReader { geo in
                let height = max(geo.size.height, 1)
                let clamped = min(max(value, 0), 1)
                ZStack(alignment: .bottom) {
                    Capsule()
                        .fill(Color.white.opacity(0.28))
                        .frame(width: 3)
                    Capsule()
                        .fill(.white)
                        .frame(width: 3, height: height * clamped)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { drag in
                            let progress = 1.0 - Double(drag.location.y / height)
                            value = min(max(progress, 0), 1)
                        }
                )
            }
            .frame(width: 28, height: 130)
        }
    }
}

private struct VLCPlaylistIcon: View {
    var body: some View {
        ZStack(alignment: .topTrailing) {
            VStack(alignment: .leading, spacing: 3.5) {
                Rectangle().frame(width: 11, height: 2)
                Rectangle().frame(width: 18, height: 2)
                Rectangle().frame(width: 18, height: 2)
            }
            .frame(width: 18, height: 14, alignment: .bottomLeading)
            Image(systemName: "play.fill")
                .font(.system(size: 6.5, weight: .bold))
                .offset(x: 1, y: -1)
        }
        .foregroundStyle(.white)
    }
}

private struct VLCAirPlayButton: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.tintColor = .white
        picker.activeTintColor = UIColor(red: 1.0, green: 0.533, blue: 0.0, alpha: 1.0)
        picker.prioritizesVideoDevices = true
        return picker
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}

private struct SystemVolumeBridge: UIViewRepresentable {
    @Binding var volume: Double

    func makeUIView(context: Context) -> MPVolumeView {
        let view = MPVolumeView(frame: .zero)
        view.showsRouteButton = false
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
