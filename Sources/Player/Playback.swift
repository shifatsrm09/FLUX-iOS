import SwiftUI
import Combine
import UIKit
import AVFAudio
import AVKit
import VLCKit

enum VLCAspectOption: String, CaseIterable, Identifiable {
    case original = "Original"
    case bestFit = "Best Fit"
    case fillScreen = "Fill Screen"
    case ratio16x9 = "16:9"
    case ratio4x3 = "4:3"
    case ratio16x10 = "16:10"
    case ratio221 = "2.21:1"
    case ratio235 = "2.35:1"
    case ratio1x1 = "1:1"
    case ratio5x4 = "5:4"

    var id: String { rawValue }

    func apply(to player: VLCMediaPlayer) {
        player.scaleFactor = 0
        switch self {
        case .original:
            player.videoAspectRatio = nil
            player.videoFitMode = .smaller
        case .bestFit:
            player.videoAspectRatio = nil
            player.videoFitMode = .smaller
        case .fillScreen:
            player.videoAspectRatio = nil
            player.videoFitMode = .larger
        case .ratio16x9, .ratio4x3, .ratio16x10, .ratio221, .ratio235, .ratio1x1, .ratio5x4:
            player.videoFitMode = .smaller
            player.videoAspectRatio = rawValue
        }
    }
}

final class Playback: NSObject, ObservableObject, VLCMediaPlayerDelegate {
    static let shared = Playback()
    @Published private(set) var equalizerPreset: Int?
    @Published private(set) var sleepTimer: SleepTimer = .off
    private var sleepWork: DispatchWorkItem?
    private(set) var sleepStopped = false

    enum SleepTimer: Equatable {
        case off
        case minutes(Int, until: Date)
        case endOfTrack
    }

    func setEqualizer(_ index: Int?) {
        let presets = VLCAudioEqualizer.presets
        if let index {
            guard presets.indices.contains(index) else { return }
            player.equalizer = VLCAudioEqualizer(preset: presets[index])
        } else {
            player.equalizer = nil
        }
        equalizerPreset = index
    }

    func setSleepTimer(_ timer: SleepTimer) {
        sleepWork?.cancel()
        sleepWork = nil
        sleepTimer = timer
        guard case let .minutes(_, deadline) = timer else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.sleepTimer == timer else { return }
            self.setSleepTimer(.off)
            guard self.currentURL != nil else { return }
            self.sleepStopped = true
            if !self.finished { self.pauseForBackground() }
        }
        sleepWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, deadline.timeIntervalSinceNow), execute: work)
    }
    @Published private(set) var aspectOption: VLCAspectOption = .original

    private var preferenceKeys: (scope: String, video: String)?
    private var pendingExternalSubtitle: URL?
    private var preferences = PlaybackPreferences()
    private var landscapeMode = false

    private func savePreferences() {
        if let preferenceKeys { preferences.save(preferenceKeys.scope) }
    }

    func chooseAspect(_ option: VLCAspectOption, landscape: Bool) {
        if landscape { preferences.landscape = option.rawValue }
        else { preferences.portrait = option.rawValue }
        savePreferences()
        restoreAspect(landscape: landscape)
    }

    private func savedAspect(landscape: Bool) -> VLCAspectOption {
        let raw = landscape ? preferences.landscape : preferences.portrait
        return raw.flatMap(VLCAspectOption.init(rawValue:)) ?? .original
    }

    func restoreAspect(landscape: Bool) {
        landscapeMode = landscape
        let option = savedAspect(landscape: landscape)
        guard option != aspectOption else { return }
        aspectOption = option
        option.apply(to: player)
        videoView.updateVideoGeometry(size: player.videoSize, aspectRatio: player.videoAspectRatio,
                                      fillsContainer: player.videoFitMode == .larger)
        videoView.stabilizeInlineLayout()
    }

    // MARK: - Picture in Picture

    // VLC retains its rendering target while the full-screen SwiftUI host is recreated.
    // Moving this same view avoids replacing an active video output on mini-player resume.
    lazy var videoView = VLCPictureInPictureView(playback: self)
    @Published private(set) var pictureInPictureActive = false
    private var pictureInPictureController: (any VLCPictureInPictureWindowControlling)?
    private(set) var pictureInPictureGeneration = UUID()
    private var backgroundPause: DispatchWorkItem?
    private var pipSeekCompletion: (() -> Void)?
    private var pipSeekTimeout: DispatchWorkItem?

    private var backgroundPlayEnabled: Bool {
        UserDefaults.standard.object(forKey: "backgroundPlay") as? Bool ?? true
    }

    var preservesBackgroundVideo: Bool {
        if pictureInPictureActive { return true }
        guard UIApplication.shared.applicationState != .active, currentURL != nil else { return false }
        return (backgroundPlayEnabled && !pauseRequested && (playing || player.isPlaying || loading))
            || (pictureInPictureController != nil && player.isPlaying)
    }

    func preparePictureInPicture(_ controller: any VLCPictureInPictureWindowControlling) {
        guard currentURL != nil, AVPictureInPictureController.isPictureInPictureSupported() else { return }
        pictureInPictureController?.stateChangeEventHandler = nil
        pictureInPictureController = controller
        updateScreenAwake(rescan: true)
        let generation = pictureInPictureGeneration
        controller.stateChangeEventHandler = { [weak self] active in
            DispatchQueue.main.async {
                guard let self, self.pictureInPictureGeneration == generation else { return }
                guard self.pictureInPictureActive != active else { return }
                self.pictureInPictureActive = active
                self.updateScreenAwake(rescan: true)
                if active {
                    self.videoView.holdInlineLayout(forPiP: true)
                    self.backgroundPause?.cancel()
                } else {
                    if UIApplication.shared.applicationState == .active {
                        self.videoView.restoreInlineLayout()
                    }
                    if UIApplication.shared.applicationState == .background && !self.backgroundPlayEnabled {
                        self.pauseForBackground()
                    }
                }
            }
        }
        controller.invalidatePlaybackState()
    }

    func applicationPhaseChanged(_ phase: ScenePhase) {
        backgroundPause?.cancel()
        if currentURL != nil { updateScreenAwake(rescan: true) }
        if phase == .active, TelepartySession.shared.active, !sleepStopped {
            TelepartySession.shared.resumeConnection()
            // The mini-player has no full-screen timer to trigger alignment.
            refresh()
        }
        if currentURL != nil {
            if phase == .inactive, pictureInPictureController != nil {
                videoView.holdInlineLayout()
            } else if phase == .active {
                videoView.stabilizeInlineLayout()
                videoView.restoreInlineLayout()
            }
        }
        guard phase == .background, currentURL != nil else { return }
        storePosition()
        guard !backgroundPlayEnabled else { return }
        // Let iOS complete automatic PiP before applying the non-PiP pause policy.
        let generation = pictureInPictureGeneration
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.pictureInPictureGeneration == generation,
                  UIApplication.shared.applicationState == .background, !self.pictureInPictureActive,
                  !self.backgroundPlayEnabled else { return }
            self.pauseForBackground()
        }
        backgroundPause = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: work)
    }

    private func resetPictureInPicture() {
        videoView.resetInlineLayout()
        pictureInPictureGeneration = UUID()
        backgroundPause?.cancel()
        finishPictureInPictureSeek()
        pictureInPictureController?.stateChangeEventHandler = nil
        pictureInPictureController?.stopPictureInPicture()
        pictureInPictureController = nil
        pictureInPictureActive = false
    }

    private func finishPictureInPictureSeek() {
        pipSeekTimeout?.cancel()
        let completion = pipSeekCompletion
        pipSeekCompletion = nil
        completion?()
    }

    // MARK: - Teleparty synchronization

    var currentURL: URL? { url }
    private var applyingParty = false
    // VLC can keep reporting advancing timestamps after a remote pause.
    private var partyPausedTime: Double?
    private var milliseconds: Double { partyPausedTime ?? Double(player.time.intValue) }
    private var isRunning: Bool { !pauseRequested && partyPausedTime == nil && player.isPlaying }
    private var totalMilliseconds: Double {
        durationMilliseconds
    }
    func attachParty() {
        TelepartySession.shared.snapshot = { [weak self] in
            guard let self else { return (0, 0, false) }
            return (self.milliseconds, self.totalMilliseconds, self.isRunning)
        }
        TelepartySession.shared.applyPlayback = { [weak self] time, playing in
            guard let self, self.currentURL != nil, time.isFinite,
                  !playing || self.player.isSeekable else { return }
            self.applyingParty = true
            self.pendingPosition = 0
            self.seekTarget = nil
            self.seekIssuedAt = nil
            let target = min(Double(Int32.max), max(0, time))
            self.pauseRequested = !playing
            self.partyPausedTime = playing ? nil : target
            if !playing {
                self.player.pause()
                self.updateScreenAwake(rescan: true)
                self.playing = false
                self.pictureInPictureController?.invalidatePlaybackState()
                self.updatePausedProgress()
                self.updateTimeLabels()
            }
            if self.player.isSeekable { self.player.time = VLCTime(int: Int32(target)) }
            if playing { self.player.play() }
            self.updateNowPlaying(force: true)
            self.applyingParty = false
        }
    }
    private func partyControl(_ name: String, time: Double? = nil, playing: Bool? = nil) {
        guard !applyingParty else { return }
        TelepartySession.shared.localControl(name, position: time ?? milliseconds, playing: playing ?? isRunning)
    }

    // MARK: - VLC state and transport controls

    // VLC 4's UIKit inhibitor also writes UIApplication.isIdleTimerDisabled.
    // Use its "Never" setting so FLUX is the only owner of the idle timer.
    let player = VLCMediaPlayer(options: ["--disable-screensaver=0"])
    @Published private(set) var loading = true
    @Published private(set) var failed = false
    @Published private(set) var playing = false
    @Published private(set) var seekable = false
    @Published private(set) var position = 0.0
    @Published private(set) var elapsed = "0:00"
    @Published private(set) var durationText = "--:--"
    @Published private(set) var remainingText = "--:--"
    @Published private(set) var audioTracks: [VLCMediaPlayer.Track] = []
    @Published private(set) var subtitleTracks: [VLCMediaPlayer.Track] = []

    private(set) var finished = false
    private var mediaItem: MediaItem?
    private var url: URL? { mediaItem?.url }
    private var nowPlaying: NowPlaying?
    private var remoteEpisodes = (previous: false, next: false)

    func setRemoteEpisodes(previous: Bool, next: Bool) {
        remoteEpisodes = (previous, next)
        nowPlaying?.episodes(previous: previous, next: next)
    }

    let remoteEpisode = PassthroughSubject<Int, Never>()

    private func updateNowPlaying(force: Bool = false) {
        guard let mediaItem, !failed, !finished, backgroundPlayEnabled else {
            nowPlaying?.end()
            self.nowPlaying = nil
            return
        }
        if nowPlaying == nil {
            nowPlaying = NowPlaying(item: mediaItem, playback: self)
            nowPlaying?.episodes(previous: remoteEpisodes.previous, next: remoteEpisodes.next)
        }
        let target = seekTarget ?? (pendingPosition > 0 ? pendingPosition : nil)
        let time = target.map { $0 * durationMilliseconds } ?? milliseconds
        nowPlaying?.update(seconds: time / 1000, length: durationMilliseconds / 1000,
                          speed: playing && !loading ? Double(player.rate) : 0,
                          canSeek: seekable, force: force)
    }

    private var history: PlaybackHistory?
    private var pendingPosition = 0.0
    private var seekTarget: Double?
    private var seekIssuedAt: Date?
    private var durationMilliseconds = 0.0
    private var lastPosition = 0.0
    private var savedCheckpoint: (position: Double, duration: Double, complete: Bool)?
    private var audioChoiceMade = false
    private var subtitleChoiceMade = false
    private var bufferProgress = 1.0
    // VLC can still report playback for a few callbacks after a pause request.
    private var pauseRequested = false

    private func updateScreenAwake(rescan: Bool = false) {
        let running = url != nil && !failed && isRunning && player.state == .playing
        let app = UIApplication.shared
        let inline = running && app.applicationState == .active && !pictureInPictureActive
        if app.isIdleTimerDisabled != inline {
            app.isIdleTimerDisabled = inline
        }
        videoView.setDisplayAwake(inline || (running && pictureInPictureActive), rescan: rescan)
    }

    private var openingSince = Date()
    private var packageBackups: ArraySlice<URL>?
    private var sourceStarted = 0.0
    private var lastAdvance = 0.0
    private var sourceTime = -1

    private func openSource(_ source: URL) {
        sourceStarted = ProcessInfo.processInfo.systemUptime
        lastAdvance = sourceStarted
        sourceTime = -1
        bufferProgress = 1
        openingSince = Date()
        // Pass the native path to libVLC for Files names containing %, #, spaces or Unicode.
        if source.isFileURL {
            let file = source.standardizedFileURL
            guard FileManager.default.isReadableFile(atPath: file.path),
                  let media = VLCMedia(path: file.path) else {
                player.stop()
                loading = false
                failed = true
                return
            }
            player.media = media
        } else {
            player.media = VLCMedia(url: source)
        }
        if let equalizerPreset { setEqualizer(equalizerPreset) }
        aspectOption.apply(to: player)
        player.play()
    }

    private func packageStalled(_ state: VLCMediaPlayerState, now: Double) -> Bool {
        guard packageBackups != nil, !finished else { return false }
        let time = Int(player.time.intValue)
        if pauseRequested || partyPausedTime != nil || state == .paused {
            lastAdvance = now
            return false
        }
        if state == .playing && time > 0 && time != sourceTime {
            sourceTime = time
            lastAdvance = now
        }
        // Ignore the old source's stop event during a handoff and normal EOF.
        if state == .stopped && sourceTime > 0 && lastPosition >= 0.97 { return false }
        if state == .stopped && now - lastAdvance > 1 { return true }
        return now - lastAdvance > 15
    }

    private func resetSourceTracks() {
        audioTracks = []
        subtitleTracks = []
        audioSignature = []
        subtitleSignature = []
        audioChoiceMade = false
        subtitleChoiceMade = false
        if let keys = preferenceKeys {
            pendingExternalSubtitle = preferences.externalSubtitles?[keys.video].map {
                PlaybackPreferences.subtitleDirectory.appendingPathComponent($0)
            }
        }
    }

    private func tryBackup() -> Bool {
        guard let next = packageBackups?.popFirst() else { return false }
        pendingPosition = seekTarget ?? lastPosition
        seekTarget = nil
        seekIssuedAt = nil
        playing = false
        seekable = false
        loading = true
        resetSourceTracks()
        updateNowPlaying(force: true)
        openSource(next)
        return true
    }

    func start(_ media: MediaItem, history: PlaybackHistory, keys: (scope: String, video: String), landscape: Bool) {
        let url = media.url
        if self.url != url && sleepTimer == .endOfTrack { setSleepTimer(.off) }
        if sleepStopped && TelepartySession.shared.active { TelepartySession.shared.resumeConnection() }
        sleepStopped = false
        if self.url != nil { storePosition() }
        resetPictureInPicture()
        nowPlaying?.end()
        nowPlaying = nil
        mediaItem = media
        self.history = history
        savedCheckpoint = nil
        preferenceKeys = keys
        preferences = PlaybackPreferences.load(keys.scope)
        landscapeMode = landscape
        aspectOption = savedAspect(landscape: landscape)
        partyPausedTime = nil
        finished = false
        resetSourceTracks()
        player.delegate = self
        pauseRequested = false
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        try? AVAudioSession.sharedInstance().setActive(true)
        pendingPosition = TelepartySession.shared.active ? 0 : savedPosition(for: history)
        seekTarget = nil
        seekIssuedAt = nil
        durationMilliseconds = history.value("playbackDurations")
        if !durationMilliseconds.isFinite || durationMilliseconds < 0 { durationMilliseconds = 0 }
        lastPosition = pendingPosition
        position = pendingPosition
        packageBackups = MediaPackage.sources[url]?.dropFirst()
        elapsed = "0:00"
        durationText = "--:--"
        remainingText = "--:--"
        playing = false
        seekable = false
        updateTimeLabels(initial: true)
        failed = false
        loading = true
        openSource(url)
        updateNowPlaying(force: true)
        TelepartySession.shared.opened(MediaItem(title: url.lastPathComponent, url: url))
    }

    private func pauseForBackground() {
        guard currentURL != nil else { return }
        TelepartySession.shared.suspendLocalPlayback()
        pauseLocally()
    }

    func pause() {
        partyControl("pause", playing: false)
        pauseLocally()
    }

    private func pauseLocally() {
        pauseRequested = true
        player.pause()
        if playing { playing = false }
        updateNowPlaying(force: true)
        updateScreenAwake(rescan: true)
        pictureInPictureController?.invalidatePlaybackState()
        storePosition()
    }

    func toggle() {
        if sleepStopped && !finished {
            sleepStopped = false
            if TelepartySession.shared.active {
                TelepartySession.shared.resumeConnection()
                refresh()
                return
            }
        }
        if isRunning {
            pause()
        } else if player.state == .stopped, let mediaItem, let history, let preferenceKeys {
            start(mediaItem, history: history, keys: preferenceKeys, landscape: landscapeMode)
        } else {
            let resumeTime = milliseconds
            partyPausedTime = nil
            pauseRequested = false
            player.play()
            partyControl("play", time: resumeTime, playing: true)
        }
    }

    func jump(_ seconds: Double) {
        guard player.isSeekable else { return }
        if durationMilliseconds > 0 {
            // VLC may still report the old time during rapid double taps.
            let base = seekTarget.map { $0 * durationMilliseconds } ?? milliseconds
            seek((base + seconds * 1000) / durationMilliseconds)
            return
        }
        let target = max(0, milliseconds + seconds * 1000)
        partyControl("seek", time: target)
        if partyPausedTime != nil { partyPausedTime = target }
        if seconds > 0 { player.jumpForward(seconds) }
        else { player.jumpBackward(-seconds) }
    }

    func seek(_ value: Double) {
        guard player.isSeekable, value.isFinite else { return }
        let target = min(max(value, 0), 1)
        pendingPosition = 0
        partyControl("seek", time: totalMilliseconds * target)
        if partyPausedTime != nil && totalMilliseconds > 0 {
            partyPausedTime = totalMilliseconds * target
        }
        issueSeek(target)
    }

    private func issueSeek(_ target: Double) {
        seekTarget = target
        seekIssuedAt = Date()
        position = target
        lastPosition = target
        updateTimeLabels()
        player.position = target
        updateNowPlaying(force: true)
    }

    private func updatePausedProgress() {
        guard let time = partyPausedTime, durationMilliseconds > 0 else { return }
        let nextPosition = min(time / durationMilliseconds, 1)
        if position != nextPosition { position = nextPosition }
        lastPosition = position
    }

    private func updateTimeLabels(initial: Bool = false) {
        let waitingForSeek = pendingPosition > 0 || seekTarget != nil
        let time = waitingForSeek || initial ? position * durationMilliseconds : max(0, milliseconds)
        let nextElapsed = Self.formatSeconds(time / 1000)
        if elapsed != nextElapsed { elapsed = nextElapsed }
        if durationMilliseconds > 0 {
            let nextDurationText = Self.formatSeconds(durationMilliseconds / 1000)
            if durationText != nextDurationText { durationText = nextDurationText }
            let nextRemainingText = "-" + Self.formatSeconds(max(0, durationMilliseconds - time) / 1000)
            if remainingText != nextRemainingText { remainingText = nextRemainingText }
        }
    }

    func selectAudio(_ index: Int) {
        guard audioTracks.indices.contains(index),
              let choice = TrackChoice(index: index, tracks: audioSignature) else { return }
        preferences.audio = choice
        savePreferences()
        audioChoiceMade = true
        audioTracks[index].isSelectedExclusively = true
        refresh()
    }

    func selectSubtitle(_ index: Int?) {
        if let index {
            guard subtitleTracks.indices.contains(index),
                  let choice = TrackChoice(index: index, tracks: subtitleSignature) else { return }
            preferences.subtitle = choice
        } else {
            preferences.subtitle = nil
        }
        preferences.subtitlesOff = index == nil
        pendingExternalSubtitle = nil
        replaceExternalSubtitle(with: nil)
        savePreferences()
        subtitleChoiceMade = true
        if let index { subtitleTracks[index].isSelectedExclusively = true }
        else { player.deselectAllTextTracks() }
        refresh()
    }

    private func replaceExternalSubtitle(with filename: String?) {
        guard let id = preferenceKeys?.video else { return }
        var files = preferences.externalSubtitles ?? [:]
        if let previous = files[id], previous != filename {
            try? FileManager.default.removeItem(at: PlaybackPreferences.subtitleDirectory.appendingPathComponent(previous))
        }
        files[id] = filename
        preferences.externalSubtitles = files
    }

    func attachSubtitle(_ url: URL) -> Bool {
        guard preferenceKeys != nil else { return false }
        let folder = PlaybackPreferences.subtitleDirectory
        let copy = folder.appendingPathComponent(UUID().uuidString).appendingPathExtension(url.pathExtension)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: url, to: copy)
        } catch { return false }
        guard player.addPlaybackSlave(copy, type: .subtitle, enforce: true) == 0 else {
            try? FileManager.default.removeItem(at: copy)
            return false
        }
        pendingExternalSubtitle = nil
        replaceExternalSubtitle(with: copy.lastPathComponent)
        savePreferences()
        subtitleChoiceMade = true
        return true
    }

    func setSoftwareVolumeBoost(_ level: Double) {
        // 0...1 uses iOS system volume; 1...2 boosts VLC software gain (100...200%).
        let vlcVolume = level > 1.0 ? Int32((min(level, 2.0) * 100.0).rounded()) : 100
        player.audio?.volume = vlcVolume
    }

    // MARK: - Playback updates and delegate callbacks

    private var updates = RefreshThrottle()
    private var lastTracks = -Double.infinity
    private var audioSignature: [EnglishTrack] = []
    private var subtitleSignature: [EnglishTrack] = []

    func refresh(periodic: Bool = false) {
        let now = ProcessInfo.processInfo.systemUptime
        guard url != nil, updates.accept(now, immediate: !periodic) else { return }
        let previousDuration = durationMilliseconds
        let state = player.state
        videoView.updateVideoGeometry(size: player.videoSize, aspectRatio: player.videoAspectRatio,
                                      fillsContainer: player.videoFitMode == .larger)
        let length = Double(player.media?.length.intValue ?? 0)
        if length > 0 { durationMilliseconds = length }
        let timedOut = packageBackups == nil
            ? loading && Date().timeIntervalSince(openingSince) > 45 && !player.isPlaying
            : packageStalled(state, now: now)
        // VLC can still expose the previous error just after changing media.
        let error = state == .error && (packageBackups == nil || now - sourceStarted > 0.4)
        if !failed && (error || timedOut) && (packageBackups == nil || (!pauseRequested && partyPausedTime == nil && !finished)) {
            if tryBackup() { return }
            failed = true
            loading = false
            player.stop()
        } else if !failed {
            let nextLoading = (packageBackups != nil && sourceTime < 0 && !pauseRequested && !finished) || state == .opening || (state == .playing && bufferProgress < 1)
            if loading != nextLoading { loading = nextLoading }
            if state == .playing && player.isSeekable && pendingPosition > 0 {
                let target = pendingPosition
                pendingPosition = 0
                issueSeek(target)
            }
            if let target = seekTarget, let issued = seekIssuedAt {
                let tolerance = durationMilliseconds > 0 ? min(0.005, 1500 / durationMilliseconds) : 0.002
                let timeArrived = durationMilliseconds <= 0 || abs(Double(player.time.intValue) - target * durationMilliseconds) <= 1500
                let arrived = timeArrived && player.position.isFinite && abs(player.position - target) <= tolerance
                if arrived || Date().timeIntervalSince(issued) > 8 {
                    seekTarget = nil
                    seekIssuedAt = nil
                }
            }
            if partyPausedTime != nil {
                updatePausedProgress()
            } else if pendingPosition == 0 && seekTarget == nil && (state == .playing || state == .paused) && player.isSeekable && player.position.isFinite {
                let nextPosition = min(max(player.position, 0), 1)
                if position != nextPosition { position = nextPosition }
                lastPosition = position
            }
            if state == .stopped && lastPosition >= 0.97 && !finished {
                if sleepTimer == .endOfTrack {
                    sleepStopped = true
                    setSleepTimer(.off)
                }
                finished = true
                storePosition()
                lastPosition = 0
            }
        }
        let running = isRunning
        let canSeek = player.isSeekable
        let changed = playing != running || seekable != canSeek || previousDuration != durationMilliseconds
        if playing != running { playing = running }
        if seekable != canSeek { seekable = canSeek }
        updateTimeLabels()
        updateNowPlaying()
        if seekTarget == nil { finishPictureInPictureSeek() }
        if changed || !periodic || (pictureInPictureActive && running) {
            pictureInPictureController?.invalidatePlaybackState()
        }
        if !periodic || now - lastTracks >= 1 {
            lastTracks = now
            refreshTracks()
        }
        updateScreenAwake(rescan: !periodic)
        TelepartySession.shared.ready(!loading && !failed && seekable)
    }

    private func refreshTracks() {
        if let external = pendingExternalSubtitle, player.state == .playing || player.state == .paused {
            pendingExternalSubtitle = nil
            if FileManager.default.fileExists(atPath: external.path),
               player.addPlaybackSlave(external, type: .subtitle, enforce: true) == 0 {
                subtitleChoiceMade = true
            }
        }
        let audio = player.audioTracks
        let subtitles = player.textTracks
        func describe(_ track: VLCMediaPlayer.Track) -> EnglishTrack {
            EnglishTrack(name: track.trackName, language: track.language, selected: track.isSelected)
        }
        // Reconsider automatic choices as VLC discovers tracks or language tags.
        // A manual override applies only to its own track type for this video.
        let audioState = audio.map(describe)
        let subtitleState = subtitles.map(describe)
        if audioSignature != audioState {
            audioSignature = audioState
            audioTracks = audio
            if !audioChoiceMade, audio.count > 1 {
                let automatic = UserDefaults.standard.object(forKey: "preferEnglishAudio") as? Bool ?? true
                let target = preferences.audio?.match(in: audioState)
                    ?? (automatic ? EnglishTrack.preferred(in: audioState) : nil)
                if let target, !audioState[target].selected {
                    audio[target].isSelectedExclusively = true
                }
            }
        }
        if subtitleSignature != subtitleState {
            subtitleSignature = subtitleState
            subtitleTracks = subtitles
            if !subtitleChoiceMade {
                if preferences.subtitlesOff {
                    if subtitleState.contains(where: { $0.selected }) { player.deselectAllTextTracks() }
                } else {
                    let automatic = UserDefaults.standard.object(forKey: "preferDialogue") as? Bool ?? true
                    let target = preferences.subtitle?.match(in: subtitleState)
                        ?? (automatic ? EnglishTrack.preferred(in: subtitleState) : nil)
                    if let target, !subtitleState[target].selected {
                        subtitles[target].isSelectedExclusively = true
                    }
                }
            }
        }
    }

    func mediaPlayerBufferingChanged(_ progress: Float) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.url != nil else { return }
            guard (self.bufferProgress < 1) != (progress < 1) else { return }
            if progress < 1 { self.openingSince = Date() }
            self.bufferProgress = Double(progress)
            self.refresh()
        }
    }

    func mediaPlayerTimeChanged(_ notification: Notification) {
        DispatchQueue.main.async { [weak self] in self?.refresh(periodic: true) }
    }

    func mediaPlayerStateChanged(_ newState: VLCMediaPlayerState) {
        DispatchQueue.main.async { [weak self] in self?.refresh() }
    }

    func mediaPlayerLengthChanged(_ length: Int64) {
        DispatchQueue.main.async { [weak self] in self?.refresh() }
    }

    func stop() {
        setSleepTimer(.off)
        sleepStopped = false
        guard url != nil else { return }
        resetPictureInPicture()
        storePosition()
        nowPlaying?.end()
        nowPlaying = nil
        remoteEpisodes = (false, false)
        mediaItem = nil
        history = nil
        seekTarget = nil
        seekIssuedAt = nil
        pendingPosition = 0
        player.delegate = nil
        player.stop()
        updateScreenAwake(rescan: true)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    // MARK: - Resume position and duration

    private func savedPosition(for history: PlaybackHistory) -> Double {
        guard UserDefaults.standard.object(forKey: "resumePlayback") as? Bool ?? true else { return 0 }
        let position = history.value("playbackPositions")
        return (0.001..<1.0).contains(position) ? position : 0
    }

    private func storePosition() {
        guard let history else { return }
        // A second stop after a pause must not overwrite progress from another device.
        let complete = finished || lastPosition >= 1
        if let saved = savedCheckpoint, saved.complete == complete,
           complete || (saved.position == lastPosition && saved.duration == durationMilliseconds) { return }
        guard UserDefaults.standard.object(forKey: "saveWatchHistory") as? Bool ?? true else { return }
        savedCheckpoint = (lastPosition, durationMilliseconds, complete)
        history.save(position: lastPosition, duration: durationMilliseconds, finished: finished)
        let title = mediaItem?.title ?? history.source.lastPathComponent
        Task { @MainActor [lastPosition, durationMilliseconds, finished] in
            DeviceSync.shared.checkpoint(history, title: title, position: lastPosition,
                                         duration: durationMilliseconds, finished: finished)
        }
    }

    // MARK: - Time formatting

    func scrubPreview(_ fraction: Double) -> String {
        guard durationMilliseconds > 0, fraction.isFinite else { return elapsed }
        return Self.formatSeconds(durationMilliseconds * min(max(fraction, 0), 1) / 1000)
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

extension Playback: VLCPictureInPictureMediaControlling {
    func play() {
        guard currentURL != nil else { return }
        if !isRunning { toggle() }
    }

    func seek(by offset: Int64, completion: (() -> Void)!) {
        finishPictureInPictureSeek()
        guard player.isSeekable, durationMilliseconds > 0 else { completion?(); return }
        seek((milliseconds + Double(offset)) / durationMilliseconds)
        pipSeekCompletion = completion
        let timeout = DispatchWorkItem { [weak self] in self?.finishPictureInPictureSeek() }
        pipSeekTimeout = timeout
        DispatchQueue.main.asyncAfter(deadline: .now() + 8, execute: timeout)
    }

    func mediaLength() -> Int64 { Int64(max(0, durationMilliseconds)) }
    func mediaTime() -> Int64 { Int64(max(0, milliseconds)) }
    func isMediaSeekable() -> Bool { player.isSeekable }
    func isMediaPlaying() -> Bool { isRunning }
}
