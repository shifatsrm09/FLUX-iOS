import SwiftUI
import Combine
import UIKit
import AVFAudio
import VLCKit
import UniformTypeIdentifiers

struct PlayerScreen: View {
    @EnvironmentObject var connections: ServerConnections
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject var party = TelepartySession.shared
    let item: MediaItem
    let onEpisodeChange: (MediaItem) -> Void
    @State var playlist = EpisodeQueue([])
    var episodes: [MediaItem] { playlist.items }
    @State private var episodeRefresh = UUID()
    @State private var episodeRevision = -1
    @State private var loadingEpisodes = false
    @State private var retryEpisodes = false
    @State var currentItem: MediaItem?
    @State var searchSubtitle = false
    @State var importSubtitle = false
    @State var showPlaylist = false
    @State var showTelepartySidebar = false
    @State var showAudioSubSheet = false
    @State var showAspectSheet = false
    @State var showOptions = false
    @State private var subtitleError: String?
    @AppStorage("lockRotationOnly") var lockRotationOnly = false
    @State var rotationLocked = false
    private var controlsLocked: Bool { rotationLocked && !lockRotationOnly }
    @State private var unlockHintID: UUID?
    @State var speed = Float(UserDefaults.standard.object(forKey: "defaultSpeed") as? Double ?? 1)
    @AppStorage("skipSeconds") var skipSeconds = 10
    @AppStorage("controlsTimeout") private var controlsTimeout = 4
    var aspectOption: VLCAspectOption { playback.aspectOption }
    @State var isLandscape = false
    @AppStorage("showRemainingTime") var showRemainingTime = false
    @State private var brightness: Double = Double(UIScreen.main.brightness)
    @State private var volume: Double = Double(AVAudioSession.sharedInstance().outputVolume)
    @State private var showBrightnessHUD = false
    @State private var showVolumeHUD = false
    @State private var centerHUDText: String?
    @State private var seekSeconds = 0
    @State private var seekWorkItem: DispatchWorkItem?
    @State private var sideWorkItem: DispatchWorkItem?
    @State private var hudWorkItem: DispatchWorkItem?
    @State var hideControlsWorkItem: DispatchWorkItem?
    @AppStorage("autoplayNext") private var autoplayNext = true
    @Environment(\.dismiss) var dismiss
    @ObservedObject var playback = Playback.shared
    @State private var showControls = true
    @State var scrubbing = false
    @State var sliderPosition = 0.0
    private let clock = Timer.publish(every: 0.35, on: .main, in: .common).autoconnect()

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            VLCVideoSurface(playback: playback)
                .transaction { $0.animation = nil }
                .onReceive(playback.videoView.inlineSizeSettled) { size in
                    updateAspect(for: size)
                    refreshHomeIndicator()
                }
                .background {
                    GeometryReader { geometry in
                        Color.clear
                            .onAppear { updateAspect(for: geometry.size, initial: true) }
                            .onChange(of: geometry.size) { updateAspect(for: $0) }
                    }
                }
                .ignoresSafeArea()

            // Native UIKit gesture layer for exact VLC touch handling:
            // 1-finger tap (controls/unlock), 1-finger double tap left/right (seek),
            // 2-finger tap (play/pause), left/right vertical pan (brightness/volume).
            VLCGestureSurface(
                isLocked: controlsLocked,
                brightness: $brightness,
                volume: $volume,
                onSingleTap: handleSingleTap,
                onDoubleTapLeft: { handleDoubleTapSeek(-skipSeconds) },
                onDoubleTapRight: { handleDoubleTapSeek(skipSeconds) },
                onTwoFingerTap: handleTwoFingerTap,
                onBrightnessDrag: { value in
                    setBrightness(value)
                    flashSideHUD(isBrightness: true)
                },
                onVolumeDrag: { value in
                    volume = value
                    playback.setSoftwareVolumeBoost(value)
                    flashSideHUD(isBrightness: false)
                }
            )
            .ignoresSafeArea()

            // Hidden system volume bridge so vertical volume drags update iOS output volume
            // and hardware volume buttons update the player volume bar HUD.
            SystemVolumeBridge(volume: $volume) {
                flashSideHUD(isBrightness: false)
            }
                .frame(width: 0, height: 0)
                .opacity(0.001)
                .allowsHitTesting(false)

            if playback.failed {
                VStack(spacing: 12) {
                    Text("The video couldn’t be played.")
                        .font(.subheadline.weight(.medium))
                        .shadow(color: .black, radius: 3)
                    Button { startVideo(currentItem ?? item) } label: {
                        Label("Retry", systemImage: "arrow.clockwise")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 20)
                            .frame(minHeight: 44)
                            .background(.white, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            } else if seekSeconds != 0 {
                Text(String(format: "%@ %02d:%02d", seekSeconds < 0 ? "⇐" : "⇒",
                            abs(seekSeconds) / 60, abs(seekSeconds) % 60))
                    .font(.system(size: 15.2, weight: .regular).monospacedDigit())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 11.2)
                    .padding(.vertical, 6.4)
                    .background(Color(white: 0.1).opacity(0.82), in: Capsule())
                    .allowsHitTesting(false)
                    .transition(.opacity)
            } else if playback.loading {
                LoadingIndicator(label: "Loading video")
            } else if let hud = centerHUDText {
                Text(hud)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.black.opacity(0.65), in: Capsule())
                    .allowsHitTesting(false)
            }

            // Main VLC overlay when controls are visible
            if (showControls || playback.failed) && !controlsLocked {
                ZStack {
                    VStack(spacing: 0) {
                        LinearGradient(
                            colors: [.black.opacity(0.72), .clear],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                        .frame(height: 100)
                        Spacer()
                        LinearGradient(
                            colors: [.clear, .black.opacity(0.82)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                        .frame(height: 160)
                    }
                    .ignoresSafeArea()
                    .allowsHitTesting(false)

                    VStack(spacing: 0) {
                        topBar
                        Spacer()
                        if !playback.failed {
                            controls
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 10)
                }
            }

            // Side brightness & volume vertical bars (visible with controls OR during swipe gesture)
            if !controlsLocked && !playback.failed {
                HStack {
                    if showControls || showBrightnessHUD {
                        VLCVerticalBar(
                            icon: "sun.max.fill",
                            value: Binding(
                                get: { brightness },
                                set: {
                                    setBrightness($0)
                                    scheduleControlsAutoHide()
                                }
                            )
                        )
                    } else {
                        Spacer().frame(width: 28)
                    }

                    Spacer()

                    if showControls || showVolumeHUD {
                        VLCVerticalBar(
                            icon: "speaker.wave.2.fill",
                            value: Binding(
                                get: { volume },
                                set: {
                                    volume = $0
                                    playback.setSoftwareVolumeBoost($0)
                                    scheduleControlsAutoHide()
                                }
                            ),
                            maxValue: 2.0
                        )
                    } else {
                        Spacer().frame(width: 28)
                    }
                }
                .padding(.horizontal, 14)
            }

            if controlsLocked, let hintID = unlockHintID {
                VStack {
                    HStack {
                        Button {
                            setPlayerLocked(false)
                            showControls = true
                            scheduleControlsAutoHide()
                        } label: {
                            VLCLockIcon()
                                .frame(width: 40, height: 40)
                                .contentShape(Circle())
                        }
                        .accessibilityLabel("Unlock playback controls and rotation")
                        Spacer()
                    }
                    Spacer()
                }
                .padding(16)
                .transition(.opacity)
                .task(id: hintID) {
                    do { try await Task.sleep(for: .seconds(3)) }
                    catch { return }
                    guard unlockHintID == hintID else { return }
                    withAnimation(.easeOut(duration: 0.2)) { unlockHintID = nil }
                }
            }

            if showPlaylist {
                episodeSidebar
            }
            if showOptions {
                PlaybackOptionsSidebar(playback: playback, speed: $speed,
                                       lockRotationOnly: $lockRotationOnly, inParty: party.active) {
                    showOptions = false
                    scheduleControlsAutoHide()
                }
            }
            if showTelepartySidebar {
                telepartySidebar
            }

            if showAudioSubSheet {
                audioSubtitlePanel
            }

            if showAspectSheet {
                aspectRatioPanel
            }
        }
        .animation(.spring(response: 0.3, dampingFraction: 0.86), value: showPlaylist)
        .animation(.spring(response: 0.3, dampingFraction: 0.86), value: showOptions)
        .animation(.spring(response: 0.3, dampingFraction: 0.86), value: showTelepartySidebar)
        .animation(.spring(response: 0.3, dampingFraction: 0.86), value: showAudioSubSheet)
        .animation(.spring(response: 0.3, dampingFraction: 0.86), value: showAspectSheet)
        .sheet(isPresented: $searchSubtitle) {
            SubtitleSearchScreen(title: (currentItem ?? item).title) { url in
                if !playback.attachSubtitle(url) {
                    subtitleError = "Couldn’t load the downloaded subtitle."
                }
            }
        }
        .fileImporter(isPresented: $importSubtitle, allowedContentTypes: [.data]) { result in
            do {
                let url = try result.get()
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                if !playback.attachSubtitle(url) {
                    subtitleError = "Couldn’t load this subtitle file."
                }
            } catch { subtitleError = error.localizedDescription }
        }
        .alert("Subtitles", isPresented: Binding(get: { subtitleError != nil }, set: { if !$0 { subtitleError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(subtitleError ?? "") }
        .foregroundStyle(.white)
        .statusBarHidden(!showControls || controlsLocked)
        .persistentSystemOverlays(!showControls || controlsLocked ? .hidden : .automatic)
        .onChange(of: scenePhase) { phase in
            guard phase == .active else { return }
            refreshHomeIndicator()
            if showControls { scheduleControlsAutoHide() }
        }
        .onChange(of: isLandscape) { _ in refreshHomeIndicator() }
        .onAppear {
            updateOrientationPolicy(locked: rotationLocked)
            playback.attachParty()
            let activeItem = currentItem ?? item
            if playback.currentURL != activeItem.url {
                startVideo(activeItem)
            }
            updateRemoteEpisodes()
            scheduleControlsAutoHide()
        }
        .task(id: episodeRefresh) { await loadEpisodes(episodeRefresh) }
        .onChange(of: connections.offline) { _ in episodeRefresh = UUID() }
        .onChange(of: showPlaylist) { open in
            if open && !loadingEpisodes &&
                (retryEpisodes || episodes.count < 2 || episodeRevision != OfflineLibrary.shared.itemsRevision) {
                episodeRefresh = UUID()
            }
        }
        .onReceive(playback.remoteEpisode) { direction in
            guard playback.currentURL == (currentItem ?? item).url,
                  let episode = direction > 0 ? nextEpisode : previousEpisode else { return }
            playEpisode(episode)
        }
        .onDisappear {
            playback.setRemoteEpisodes(previous: false, next: false)
            hideControlsWorkItem?.cancel()
            hudWorkItem?.cancel()
            sideWorkItem?.cancel()
            seekWorkItem?.cancel()
            seekSeconds = 0
            centerHUDText = nil
            showVolumeHUD = false
            showBrightnessHUD = false
            if !party.active && !playback.preservesBackgroundVideo {
                playback.stop()
                party.snapshot = nil
                party.applyPlayback = nil
                party.playerMedia = nil
            }
        }
        .onChange(of: playback.playing) { _ in scheduleControlsAutoHide() }
        .onReceive(clock) { _ in
            playback.refresh(periodic: true)
            let rate = party.active ? 1 : speed
            if playback.playing && playback.player.rate != rate { playback.player.rate = rate }
            if autoplayNext && (!party.active || party.isHost) && playback.finished && !playback.sleepStopped, let next = nextEpisode {
                playEpisode(next)
            }
        }
        .onReceive(party.$requestedMedia) { media in
            guard !connections.offline, let media, party.currentMedia?.url == media.url,
                  media.url != (currentItem ?? item).url else { return }
            if playlist.indices[media.url] == nil {
                playlist = EpisodeQueue([])
                episodeRefresh = UUID()
            }
            currentItem = media
            if playback.currentURL != media.url { startVideo(media) }
            onEpisodeChange(media)
        }
    }

    @MainActor
    private func loadEpisodes(_ request: UUID) async {
        let source = currentItem ?? item
        let library = OfflineLibrary.shared
        let context = library.episodeContext(for: source)
        let offline = connections.offline
        loadingEpisodes = true
        retryEpisodes = false
        defer { if request == episodeRefresh { loadingEpisodes = false } }

        func publish(_ latest: EpisodeContext, _ listing: [MediaItem]) {
            let rows = latest.resolve(listing: listing, offline: offline, preferLocal: !party.active)
            playlist = EpisodeQueue(rows)
            episodeRevision = library.itemsRevision
            updateRemoteEpisodes()
        }
        // Keep a populated queue visible during retries. Never switch the URL
        // under the running VLC player when a download finishes.
        if offline || context.parent == nil || episodes.count < 2 || episodeRevision != library.itemsRevision {
            publish(context, [])
        }
        guard !offline, let parent = context.parent else { return }
        do {
            let listing = try await Catalog.listing(parent)
            guard !Task.isCancelled, request == episodeRefresh,
                  source.url == (currentItem ?? item).url else { return }
            guard context.containsCurrent(listing) else {
                retryEpisodes = true
                return
            }
            publish(library.episodeContext(for: source), listing)
        } catch {
            if request == episodeRefresh { retryEpisodes = true }
        }
    }

    func startVideo(_ media: MediaItem) {
        seekSeconds = 0
        let library = OfflineLibrary.shared
        let history = library.history(for: media.url)
        let keys = library.playbackKeys(for: media, history: history)
        playback.start(media, history: history, keys: keys, landscape: isLandscape)
        updateRemoteEpisodes()
    }

    private func updateRemoteEpisodes() {
        playback.setRemoteEpisodes(previous: previousEpisode != nil, next: nextEpisode != nil)
    }

    private func setBrightness(_ value: Double) {
        brightness = value
        UIScreen.main.brightness = CGFloat(value)
    }

    private func handleSingleTap() {
        if controlsLocked {
            withAnimation(.easeInOut(duration: 0.2)) {
                unlockHintID = unlockHintID == nil ? UUID() : nil
            }
        } else {
            withAnimation(.easeInOut(duration: 0.2)) { showControls.toggle() }
            if showControls {
                scheduleControlsAutoHide()
            } else {
                hideControlsWorkItem?.cancel()
            }
        }
    }

    private func handleDoubleTapSeek(_ seconds: Int) {
        guard !controlsLocked, playback.seekable, !playback.failed else { return }
        playback.jump(Double(seconds))
        hudWorkItem?.cancel()
        centerHUDText = nil
        let total = seekSeconds.signum() == seconds.signum() ? seekSeconds + seconds : seconds
        withAnimation(.easeOut(duration: 0.12)) { seekSeconds = total }
        seekWorkItem?.cancel()
        let item = DispatchWorkItem {
            withAnimation(.easeOut(duration: 0.16)) { seekSeconds = 0 }
        }
        seekWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(850), execute: item)
    }

    private func handleTwoFingerTap() {
        guard !controlsLocked else { return }
        let wasPlaying = playback.isMediaPlaying()
        playback.toggle()
        showCenterHUD(wasPlaying ? "Paused" : "Playing")
    }

    private func flashSideHUD(isBrightness: Bool) {
        if isBrightness {
            showBrightnessHUD = true
        } else {
            showVolumeHUD = true
        }
        sideWorkItem?.cancel()
        let item = DispatchWorkItem {
            withAnimation(.easeOut(duration: 0.2)) {
                showBrightnessHUD = false
                showVolumeHUD = false
            }
        }
        sideWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: item)
    }

    func showCenterHUD(_ text: String) {
        withAnimation(.easeOut(duration: 0.16)) {
            seekSeconds = 0
            centerHUDText = text
        }
        hudWorkItem?.cancel()
        let item = DispatchWorkItem {
            withAnimation(.easeOut(duration: 0.2)) {
                centerHUDText = nil
            }
        }
        hudWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: item)
    }

    func scheduleControlsAutoHide() {
        hideControlsWorkItem?.cancel()
        let anySheetOpen = showPlaylist || showTelepartySidebar || showAudioSubSheet || showAspectSheet || showOptions || searchSubtitle || importSubtitle
        guard controlsTimeout > 0, playback.playing, !scrubbing, !controlsLocked, !anySheetOpen else { return }
        let item = DispatchWorkItem {
            withAnimation(.easeInOut(duration: 0.25)) {
                showControls = false
            }
        }
        hideControlsWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(controlsTimeout), execute: item)
    }

    func chooseAspect(_ option: VLCAspectOption) {
        playback.chooseAspect(option, landscape: isLandscape)
    }

    private func updateAspect(for size: CGSize, initial: Bool = false) {
        guard size.width > 0, size.height > 0, size.width != size.height else { return }
        // A temporary SwiftUI proposal during PiP restoration must never
        // toggle VLC between portrait fit and the saved landscape override.
        if playback.videoView.holdsInlineLayout {
            guard let window = playback.videoView.window,
                  InlineVideoLayout.matchesWindow(size, window: window.bounds.size) else { return }
        }
        let landscape = size.width > size.height
        guard initial || landscape != isLandscape else { return }
        isLandscape = landscape
        playback.restoreAspect(landscape: landscape)
    }

    // UIKit may restore the indicator without a change to SwiftUI's visibility
    // preference. Ask the actual full-screen host again after the transition.
    private func refreshHomeIndicator() {
        DispatchQueue.main.async { [weak surface = playback.videoView] in
            guard let window = surface?.window,
                  window.windowScene?.activationState == .foregroundActive else { return }
            var controller = window.rootViewController
            while let current = controller {
                current.setNeedsUpdateOfHomeIndicatorAutoHidden()
                controller = current.presentedViewController
            }
        }
    }

    private var playerScene: UIWindowScene? {
        if let scene = playback.videoView.window?.windowScene { return scene }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
    }

    func setPlayerLocked(_ value: Bool) {
        unlockHintID = nil
        rotationLocked = value
        updateOrientationPolicy(locked: value)
    }

    func closePlayer() {
        AppDelegate.restorePortrait()
        dismiss()
    }

    private func updateOrientationPolicy(locked: Bool) {
        guard locked else {
            applyOrientationMask(.allButUpsideDown, request: false)
            return
        }
        // Lock the exact interface side, including when the phone is lying flat.
        let mask: UIInterfaceOrientationMask
        switch playerScene?.interfaceOrientation {
        case .landscapeLeft: mask = .landscapeLeft
        case .landscapeRight: mask = .landscapeRight
        case .portrait: mask = .portrait
        default: mask = isLandscape ? .landscapeRight : .portrait
        }
        applyOrientationMask(mask, request: true)
    }

    private func applyOrientationMask(_ mask: UIInterfaceOrientationMask, request: Bool) {
        AppDelegate.setOrientation(mask, in: playback.videoView.window, request: request ? mask : nil)
    }

    func requestOrientation(landscape: Bool) {
        guard !rotationLocked else { return }
        // Request a direction without pinning the player to it. Both landscape
        // sides must remain available for subsequent sensor-driven rotation.
        AppDelegate.setOrientation(.allButUpsideDown, in: playback.videoView.window,
                                   request: landscape ? .landscapeRight : .portrait)
    }
}
