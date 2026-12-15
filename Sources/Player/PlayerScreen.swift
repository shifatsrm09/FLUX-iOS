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
    @State private var roomEpisodeSource: MediaItem?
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
    @State private var leftSeekHUD = false
    @State private var rightSeekHUD = false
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
                onDoubleTapLeft: { handleDoubleTapSeek(-Double(skipSeconds), isLeft: true) },
                onDoubleTapRight: { handleDoubleTapSeek(Double(skipSeconds), isLeft: false) },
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
            } else if playback.loading {
                LoadingIndicator(label: "Loading video")
            }

            // Double-tap seek feedback indicators
            HStack {
                if leftSeekHUD {
                    VStack(spacing: 4) {
                        Image(systemName: "gobackward.\(skipSeconds)")
                            .font(.system(size: 26, weight: .semibold))
                        Text("-\(skipSeconds)s")
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(.white)
                    .padding(16)
                    .background(.black.opacity(0.5), in: Circle())
                    .padding(.leading, 40)
                }
                Spacer()
                if rightSeekHUD {
                    VStack(spacing: 4) {
                        Image(systemName: "goforward.\(skipSeconds)")
                            .font(.system(size: 26, weight: .semibold))
                        Text("+\(skipSeconds)s")
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(.white)
                    .padding(16)
                    .background(.black.opacity(0.5), in: Circle())
                    .padding(.trailing, 40)
                }
            }
            .allowsHitTesting(false)

            if let hud = centerHUDText {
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
                PlaybackOptionsSidebar(playback: playback, speed: $speed, inParty: party.active) {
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
        .task(id: roomEpisodeSource?.url) {
            let source = roomEpisodeSource ?? item
            let candidates: [MediaItem]
            if source.url.isFileURL {
                let local = OfflineLibrary.shared.downloadedEpisodes(for: source)
                playlist = EpisodeQueue(connections.offline ? local.filter { $0.url.isFileURL } : local)
                updateRemoteEpisodes()
                return
            }
            if let references = source.episodes {
                let history = OfflineLibrary.shared.history(for: source.url)
                candidates = references.compactMap { reference in
                    guard !history.matches(reference.url) else { return nil }
                    return MediaItem(title: reference.title, url: reference.url,
                                     posterTitle: source.posterTitle, detail: reference.season)
                }
            } else {
                let parent = MediaItem(title: "Episodes", url: source.url.deletingLastPathComponent(), kind: .directory)
                candidates = (try? await Catalog.listing(parent)) ?? []
            }
            guard !Task.isCancelled else { return }
            playlist = EpisodeQueue(EpisodePlaylist.ordered(for: source, among: candidates))
            updateRemoteEpisodes()
        }
        .onChange(of: connections.offline) { offline in
            guard offline, (currentItem ?? item).url.isFileURL else { return }
            playlist = EpisodeQueue(episodes.filter { $0.url.isFileURL })
            updateRemoteEpisodes()
        }
        .onReceive(playback.remoteEpisode) { direction in
            guard playback.currentURL == (currentItem ?? item).url,
                  let episode = direction > 0 ? nextEpisode : previousEpisode else { return }
            playEpisode(episode)
        }
        .onDisappear {
            playback.setRemoteEpisodes(previous: false, next: false)
            if !playback.preservesBackgroundVideo {
                applyOrientationMask(.portrait, request: true)
            }
            hideControlsWorkItem?.cancel()
            hudWorkItem?.cancel()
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
                roomEpisodeSource = media
            }
            currentItem = media
            if playback.currentURL != media.url { startVideo(media) }
            onEpisodeChange(media)
        }
    }

    func startVideo(_ media: MediaItem) {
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

    private func handleDoubleTapSeek(_ seconds: Double, isLeft: Bool) {
        guard !controlsLocked, playback.seekable else { return }
        playback.jump(seconds)
        withAnimation(.easeOut(duration: 0.15)) {
            if isLeft { leftSeekHUD = true } else { rightSeekHUD = true }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.65) {
            withAnimation(.easeIn(duration: 0.2)) {
                if isLeft { leftSeekHUD = false } else { rightSeekHUD = false }
            }
        }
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
        hudWorkItem?.cancel()
        let item = DispatchWorkItem {
            withAnimation(.easeOut(duration: 0.2)) {
                showBrightnessHUD = false
                showVolumeHUD = false
                centerHUDText = nil
            }
        }
        hudWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: item)
    }

    func showCenterHUD(_ text: String) {
        withAnimation(.easeOut(duration: 0.16)) {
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
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
    }

    func setPlayerLocked(_ value: Bool) {
        unlockHintID = nil
        rotationLocked = value
        updateOrientationPolicy(locked: value)
    }

    private func updateOrientationPolicy(locked: Bool) {
        guard locked else {
            applyOrientationMask([.portrait, .landscapeLeft, .landscapeRight], request: false)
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
        AppDelegate.orientationLock = mask
        guard let scene = playerScene else { return }
        var controller = scene.windows.first(where: { $0.isKeyWindow })?.rootViewController
        while let current = controller {
            current.setNeedsUpdateOfSupportedInterfaceOrientations()
            controller = current.presentedViewController
        }
        if request { scene.requestGeometryUpdate(.iOS(interfaceOrientations: mask)) }
    }

    func requestOrientation(landscape: Bool) {
        guard !rotationLocked, let scene = playerScene else { return }
        let mask: UIInterfaceOrientationMask = landscape ? .landscapeRight : .portrait
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: mask)) { _ in }
    }
}
