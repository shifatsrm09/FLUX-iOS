import SwiftUI
import Combine
import UIKit
import AVFAudio
import AVKit
import MediaPlayer
import VLCKit
import UniformTypeIdentifiers

private let vlcOrange = Color.fluxAccent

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

struct PlayerScreen: View {
    @ObservedObject private var party = TelepartySession.shared
    let item: MediaItem
    @State private var episodes: [MediaItem] = []
    @State private var currentItem: MediaItem?
    @State private var searchSubtitle = false
    @State private var importSubtitle = false
    @State private var showPlaylist = false
    @State private var showTelepartySidebar = false
    @State private var showAudioSubSheet = false
    @State private var showAspectSheet = false
    @State private var showMoreSheet = false
    @State private var subtitleError: String?
    @State private var locked = false
    @State private var showUnlockHint = false
    @State private var speed = Float(UserDefaults.standard.object(forKey: "defaultSpeed") as? Double ?? 1)
    @AppStorage("skipSeconds") private var skipSeconds = 10
    @AppStorage("controlsTimeout") private var controlsTimeout = 4
    private var aspectOption: VLCAspectOption { playback.aspectOption }
    @State private var isLandscape = false
    @AppStorage("showRemainingTime") private var showRemainingTime = false
    @State private var brightness: Double = Double(UIScreen.main.brightness)
    @State private var volume: Double = Double(AVAudioSession.sharedInstance().outputVolume)
    @State private var showBrightnessHUD = false
    @State private var showVolumeHUD = false
    @State private var centerHUDText: String?
    @State private var leftSeekHUD = false
    @State private var rightSeekHUD = false
    @State private var hudWorkItem: DispatchWorkItem?
    @State private var hideControlsWorkItem: DispatchWorkItem?
    @AppStorage("autoplayNext") private var autoplayNext = true
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject private var playback = Playback.shared
    @State private var showControls = true
    @State private var scrubbing = false
    @State private var sliderPosition = 0.0
    private let clock = Timer.publish(every: 0.35, on: .main, in: .common).autoconnect()

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            VLCVideoSurface(playback: playback)
                .background {
                    GeometryReader { geometry in
                        Color.clear
                            .onChange(of: geometry.size) { size in
                                guard size.width > 0, size.height > 0, size.width != size.height else { return }
                                let landscape = size.width > size.height
                                if !landscape && isLandscape {
                                    playback.selectAspect(.original)
                                }
                                isLandscape = landscape
                            }
                            .onAppear {
                                isLandscape = geometry.size.width > geometry.size.height
                            }
                    }
                }
                .ignoresSafeArea()

            // Native UIKit gesture layer for exact VLC touch handling:
            // 1-finger tap (controls/unlock), 1-finger double tap left/right (seek),
            // 2-finger tap (play/pause), left/right vertical pan (brightness/volume).
            VLCGestureSurface(
                isLocked: locked,
                brightness: $brightness,
                volume: $volume,
                onSingleTap: handleSingleTap,
                onDoubleTapLeft: { handleDoubleTapSeek(-Double(skipSeconds), isLeft: true) },
                onDoubleTapRight: { handleDoubleTapSeek(Double(skipSeconds), isLeft: false) },
                onTwoFingerTap: handleTwoFingerTap,
                onBrightnessDrag: { value in
                    brightness = value
                    UIScreen.main.brightness = CGFloat(value)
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
            if (showControls || playback.failed) && !locked {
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
            if !locked && !playback.failed {
                HStack {
                    if showControls || showBrightnessHUD {
                        VLCVerticalBar(
                            icon: "sun.max.fill",
                            value: Binding(
                                get: { brightness },
                                set: {
                                    brightness = $0
                                    UIScreen.main.brightness = CGFloat($0)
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

            if locked && showUnlockHint {
                VStack {
                    HStack {
                        Button {
                            locked = false
                            showUnlockHint = false
                            showControls = true
                            scheduleControlsAutoHide()
                        } label: {
                            VLCLockIcon()
                                .frame(width: 40, height: 40)
                                .background(.black.opacity(0.55), in: Circle())
                        }
                        .accessibilityLabel("Unlock playback controls")
                        Spacer()
                    }
                    Spacer()
                }
                .padding(16)
            }

            if showPlaylist {
                GeometryReader { geo in
                    let isPortrait = geo.size.height > geo.size.width
                    ZStack(alignment: .trailing) {
                        Color.black.opacity(0.45)
                            .ignoresSafeArea()
                            .onTapGesture {
                                withAnimation(.spring(response: 0.3, dampingFraction: 0.86)) {
                                    showPlaylist = false
                                }
                                scheduleControlsAutoHide()
                            }

                        VStack(spacing: 0) {
                            HStack {
                                Text("Episodes")
                                    .font(.headline.weight(.semibold))
                                    .foregroundStyle(.white)
                                Spacer()
                                Button {
                                    withAnimation(.spring(response: 0.3, dampingFraction: 0.86)) {
                                        showPlaylist = false
                                    }
                                    scheduleControlsAutoHide()
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.white.opacity(0.85))
                                        .frame(width: 44, height: 44)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.top, isPortrait ? 8 : 12)
                            .padding(.horizontal, 14)
                            .padding(.bottom, 12)
                            

                            Divider().background(Color.white.opacity(0.12))

                            ScrollView {
                                LazyVStack(spacing: 2) {
                                    let list = sortedEpisodes.isEmpty ? [currentItem ?? item] : sortedEpisodes
                                    ForEach(list) { ep in
                                        let isCurrent = ep.url == (currentItem ?? item).url
                                        Button {
                                            currentItem = ep
                                            playback.start(ep.url)
                                            withAnimation(.spring(response: 0.3, dampingFraction: 0.86)) {
                                                showPlaylist = false
                                            }
                                            scheduleControlsAutoHide()
                                        } label: {
                                            HStack(spacing: 10) {
                                                Text(ep.title.withoutMediaExtension)
                                                    .font(.subheadline)
                                                    .fontWeight(isCurrent ? .medium : .regular)
                                                    .foregroundStyle(.white.opacity(isCurrent ? 1 : 0.75))
                                                    .lineLimit(3)
                                                    .multilineTextAlignment(.leading)
                                                Spacer()
                                                if isCurrent {
                                                    Image(systemName: "speaker.wave.2.fill")
                                                        .font(.caption.weight(.semibold))
                                                        .foregroundStyle(.white.opacity(0.7))
                                                }
                                            }
                                            .padding(.horizontal, 14)
                                            .padding(.vertical, 10)
                                            .frame(minHeight: 52)
                                            .background(isCurrent ? Color.white.opacity(0.07) : Color.clear)
                                            .contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                                .padding(.vertical, 6)
                            }
                            .padding(.bottom, geo.safeAreaInsets.bottom)
                        }
                        .frame(width: min(380, geo.size.width * (isPortrait ? 0.85 : 0.5)))
                        .frame(maxHeight: .infinity)
                        
                        .background(Color(white: 0.08).ignoresSafeArea())
                        .transition(.move(edge: .trailing))
                    }
                }
                .zIndex(20)
            }
            if showTelepartySidebar {
                GeometryReader { geo in
                    let isPortrait = geo.size.height > geo.size.width
                    ZStack(alignment: .trailing) {
                        Color.black.opacity(0.45)
                            .ignoresSafeArea()
                            .onTapGesture {
                                withAnimation(.spring(response: 0.3, dampingFraction: 0.86)) {
                                    showTelepartySidebar = false
                                }
                                scheduleControlsAutoHide()
                            }

                        TelepartyScreen(onClose: {
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.86)) {
                                showTelepartySidebar = false
                            }
                            scheduleControlsAutoHide()
                        })
                        .padding(.top, isPortrait ? 8 : 0)
                            .frame(width: min(380, geo.size.width * (isPortrait ? 0.85 : 0.5)))
                            .frame(maxHeight: .infinity)
                            
                            .background(Color(white: 0.08).ignoresSafeArea())
                            .transition(.move(edge: .trailing))
                    }
                }
                .zIndex(20)
            }

            if showAudioSubSheet {
                GeometryReader { geo in
                    let isPortrait = geo.size.height > geo.size.width
                    ZStack(alignment: isPortrait ? .bottom : .leading) {
                        Color.black.opacity(0.45)
                            .ignoresSafeArea()
                            .onTapGesture {
                                withAnimation(.spring(response: 0.3, dampingFraction: 0.86)) {
                                    showAudioSubSheet = false
                                }
                                scheduleControlsAutoHide()
                            }

                        VStack(spacing: 0) {
                            HStack {
                                Text("Audio & subtitles")
                                    .font(.headline.weight(.semibold))
                                    .foregroundStyle(.white)
                                Spacer()
                                Button {
                                    withAnimation(.spring(response: 0.3, dampingFraction: 0.86)) {
                                        showAudioSubSheet = false
                                    }
                                    scheduleControlsAutoHide()
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.white.opacity(0.85))
                                        .frame(width: 44, height: 44)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 12)


                            Divider().background(Color.white.opacity(0.12))

                            ScrollView {
                                VStack(alignment: .leading, spacing: 14) {
                                    if !playback.audioTracks.isEmpty {
                                        VStack(alignment: .leading, spacing: 6) {
                                            Text("Audio tracks")
                                                .font(.subheadline.weight(.medium))
                                                .foregroundStyle(.white.opacity(0.7))
                                            VStack(spacing: 2) {
                                                ForEach(Array(playback.audioTracks.enumerated()), id: \.offset) { entry in
                                                    Button {
                                                        entry.element.isSelectedExclusively = true
                                                        playback.refresh()
                                                    } label: {
                                                        HStack {
                                                            Text(entry.element.trackName)
                                                                .font(.subheadline)
                                                                .foregroundStyle(.white.opacity(entry.element.isSelected ? 1 : 0.75))
                                                                .lineLimit(2)
                                                                .multilineTextAlignment(.leading)
                                                            Spacer()
                                                            if entry.element.isSelected {
                                                                Image(systemName: "checkmark")
                                                                    .font(.subheadline.weight(.medium))
                                                                    .foregroundStyle(.white.opacity(0.7))
                                                            }
                                                        }
                                                        .padding(.horizontal, 12)
                                                        .padding(.vertical, 10)
                                                    .frame(minHeight: 44)
                                                        .background(entry.element.isSelected ? Color.white.opacity(0.07) : Color.clear)
                                                        .contentShape(Rectangle())
                                                    }
                                                    .buttonStyle(.plain)
                                                }
                                            }

                                        }
                                    }

                                    VStack(alignment: .leading, spacing: 6) {
                                        Text("Subtitles")
                                            .font(.subheadline.weight(.medium))
                                            .foregroundStyle(.white.opacity(0.7))
                                        let subOff = playback.subtitleTracks.allSatisfy { !$0.isSelected }
                                        VStack(spacing: 2) {
                                            Button {
                                                playback.player.deselectAllTextTracks()
                                                playback.refresh()
                                            } label: {
                                                HStack {
                                                    Text("Off")
                                                        .font(.subheadline)
                                                        .foregroundStyle(.white.opacity(subOff ? 1 : 0.75))
                                                    Spacer()
                                                    if subOff {
                                                        Image(systemName: "checkmark")
                                                            .font(.subheadline.weight(.medium))
                                                            .foregroundStyle(.white.opacity(0.7))
                                                    }
                                                }
                                                .padding(.horizontal, 12)
                                                .padding(.vertical, 10)
                                                    .frame(minHeight: 44)
                                                .background(subOff ? Color.white.opacity(0.07) : Color.clear)
                                                .contentShape(Rectangle())
                                            }
                                            .buttonStyle(.plain)

                                            ForEach(Array(playback.subtitleTracks.enumerated()), id: \.offset) { entry in
                                                Button {
                                                    entry.element.isSelectedExclusively = true
                                                    playback.refresh()
                                                } label: {
                                                    HStack {
                                                        Text(entry.element.trackName)
                                                            .font(.subheadline)
                                                            .foregroundStyle(.white.opacity(entry.element.isSelected ? 1 : 0.75))
                                                            .lineLimit(2)
                                                            .multilineTextAlignment(.leading)
                                                        Spacer()
                                                        if entry.element.isSelected {
                                                            Image(systemName: "checkmark")
                                                                .font(.subheadline.weight(.medium))
                                                                .foregroundStyle(.white.opacity(0.7))
                                                        }
                                                    }
                                                    .padding(.horizontal, 12)
                                                    .padding(.vertical, 10)
                                                    .frame(minHeight: 44)
                                                    .background(entry.element.isSelected ? Color.white.opacity(0.07) : Color.clear)
                                                    .contentShape(Rectangle())
                                                }
                                                .buttonStyle(.plain)
                                            }
                                        }

                                    }

                                    VStack(alignment: .leading, spacing: 6) {
                                        Text("Subtitle tools")
                                            .font(.subheadline.weight(.medium))
                                            .foregroundStyle(.white.opacity(0.7))
                                        VStack(spacing: 6) {
                                            Button {
                                                withAnimation(.spring(response: 0.3, dampingFraction: 0.86)) {
                                                    showAudioSubSheet = false
                                                }
                                                searchSubtitle = true
                                            } label: {
                                                Label("Find subtitles", systemImage: "magnifyingglass")
                                                    .font(.subheadline)
                                                    .foregroundStyle(.white)
                                                    .frame(maxWidth: .infinity, alignment: .leading)
                                                    .padding(.horizontal, 12)
                                                    .padding(.vertical, 10)
                                                    .frame(minHeight: 44)
                                            }
                                            .buttonStyle(.plain)

                                            Button {
                                                withAnimation(.spring(response: 0.3, dampingFraction: 0.86)) {
                                                    showAudioSubSheet = false
                                                }
                                                importSubtitle = true
                                            } label: {
                                                Label("Import subtitle", systemImage: "doc.badge.plus")
                                                    .font(.subheadline)
                                                    .foregroundStyle(.white)
                                                    .frame(maxWidth: .infinity, alignment: .leading)
                                                    .padding(.horizontal, 12)
                                                    .padding(.vertical, 10)
                                                    .frame(minHeight: 44)
                                            }
                                            .buttonStyle(.plain)

                                            HStack(spacing: 8) {
                                                Button("-0.5s") { playback.player.currentVideoSubTitleDelay -= 500_000 }
                                                    .buttonStyle(.bordered)
                                                Button("Reset") { playback.player.currentVideoSubTitleDelay = 0 }
                                                    .buttonStyle(.bordered)
                                                Button("+0.5s") { playback.player.currentVideoSubTitleDelay += 500_000 }
                                                    .buttonStyle(.bordered)
                                            }
                                            .font(.caption.weight(.semibold))
                                            .padding(.horizontal, 12)
                                            .padding(.bottom, 8)
                                        }

                                    }
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 12)
                            }
                            .padding(.bottom, geo.safeAreaInsets.bottom)
                        }

                        .frame(
                            width: isPortrait ? geo.size.width : min(380, geo.size.width * 0.5),
                            height: isPortrait ? geo.size.height * 0.5 : geo.size.height
                        )
                        .tint(.white)
                        .background(Color(white: 0.08).ignoresSafeArea())
                        .transition(.move(edge: isPortrait ? .bottom : .leading))
                    }
                }
                .zIndex(20)
            }

            if showAspectSheet {
                GeometryReader { geo in
                    let isPortrait = geo.size.height > geo.size.width
                    ZStack(alignment: isPortrait ? .bottom : .trailing) {
                        Color.black.opacity(0.45)
                            .ignoresSafeArea()
                            .onTapGesture {
                                withAnimation(.spring(response: 0.3, dampingFraction: 0.86)) {
                                    showAspectSheet = false
                                }
                                scheduleControlsAutoHide()
                            }

                        VStack(spacing: 0) {
                            HStack {
                                Text("Aspect ratio")
                                    .font(.headline.weight(.semibold))
                                    .foregroundStyle(.white)
                                Spacer()
                                Button {
                                    withAnimation(.spring(response: 0.3, dampingFraction: 0.86)) {
                                        showAspectSheet = false
                                    }
                                    scheduleControlsAutoHide()
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.white.opacity(0.85))
                                        .frame(width: 44, height: 44)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 12)


                            Divider().background(Color.white.opacity(0.12))

                            ScrollView {
                                LazyVStack(spacing: 2) {
                                    ForEach(VLCAspectOption.allCases) { option in
                                        let isSelected = aspectOption == option
                                        Button {
                                            playback.selectAspect(option)
                                            showCenterHUD(option.rawValue)
                                            withAnimation(.spring(response: 0.3, dampingFraction: 0.86)) {
                                                showAspectSheet = false
                                            }
                                            scheduleControlsAutoHide()
                                        } label: {
                                            HStack {
                                                Text(option.rawValue)
                                                    .font(.subheadline)
                                                    .foregroundStyle(.white.opacity(isSelected ? 1 : 0.75))
                                                Spacer()
                                                if isSelected {
                                                    Image(systemName: "checkmark")
                                                        .font(.subheadline.weight(.medium))
                                                        .foregroundStyle(.white.opacity(0.7))
                                                }
                                            }
                                            .padding(.horizontal, 14)
                                            .padding(.vertical, 10)
                                            .frame(minHeight: 44)
                                            .background(isSelected ? Color.white.opacity(0.07) : Color.clear)
                                            .contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                                .padding(.vertical, 6)
                            }
                            .padding(.bottom, geo.safeAreaInsets.bottom)
                        }
                        .frame(
                            width: isPortrait ? geo.size.width : min(380, geo.size.width * 0.5),
                            height: isPortrait ? geo.size.height * 0.5 : geo.size.height
                        )

                        .background(Color(white: 0.08).ignoresSafeArea())
                        .transition(.move(edge: isPortrait ? .bottom : .trailing))
                    }
                }
                .ignoresSafeArea()
                .zIndex(20)
            }
        }
        .animation(.spring(response: 0.3, dampingFraction: 0.86), value: showPlaylist)
        .animation(.spring(response: 0.3, dampingFraction: 0.86), value: showTelepartySidebar)
        .animation(.spring(response: 0.3, dampingFraction: 0.86), value: showAudioSubSheet)
        .animation(.spring(response: 0.3, dampingFraction: 0.86), value: showAspectSheet)
        .sheet(isPresented: $searchSubtitle) {
            SubtitleSearchScreen(title: (currentItem ?? item).title) { url in
                if playback.player.addPlaybackSlave(url, type: .subtitle, enforce: true) != 0 {
                    subtitleError = "Couldn’t load the downloaded subtitle."
                }
            }
        }
        .sheet(isPresented: $showMoreSheet, onDismiss: { scheduleControlsAutoHide() }) {
            NavigationStack {
                List {
                    Section("Playback speed") {
                        if party.active {
                            Text("Teleparty keeps playback at 1× for everyone.")
                                .foregroundStyle(.secondary)
                        }
                        ForEach([Float(0.25), 0.5, 0.75, 1, 1.25, 1.5, 2, 3, 4], id: \.self) { rate in
                            Button {
                                speed = rate
                                playback.player.rate = rate
                                showCenterHUD("\(rate.formatted())×")
                            } label: {
                                HStack {
                                    Text("\(rate.formatted())×")
                                        .foregroundStyle(.primary)
                                    Spacer()
                                    if speed == rate {
                                        Image(systemName: "checkmark")
                                            .foregroundStyle(.white.opacity(0.7))
                                    }
                                }
                            }
                            .disabled(party.active)
                            .listRowBackground(speed == rate ? Color.white.opacity(0.07) : Color.clear)
                        }
                    }
                    Section("Seek") {
                        Button("Back \(skipSeconds) seconds") {
                            playback.jump(-Double(skipSeconds))
                            showMoreSheet = false
                        }
                        .disabled(!playback.seekable)
                        Button("Forward \(skipSeconds) seconds") {
                            playback.jump(Double(skipSeconds))
                            showMoreSheet = false
                        }
                        .disabled(!playback.seekable)
                    }
                    .listRowBackground(Color.clear)
                    Section("Equalizer") {
                        Button("Off") { playback.player.equalizer = nil }
                        ForEach(Array(VLCAudioEqualizer.presets.enumerated()), id: \.offset) { entry in
                            Button(entry.element.name) {
                                playback.player.equalizer = VLCAudioEqualizer(preset: entry.element)
                            }
                        }
                    }
                    .listRowBackground(Color.clear)
                }
                .listStyle(.plain)
                .textCase(nil)
                .scrollContentBackground(.hidden)
                .environment(\.defaultMinListRowHeight, 44)
                .background(Color(white: 0.08))
                .tint(.white)
                .navigationTitle("Player settings")
                .toolbarBackground(Color(white: 0.08), for: .navigationBar)
                .toolbarBackground(.visible, for: .navigationBar)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Done") { showMoreSheet = false }
                    }
                }
            }
            .preferredColorScheme(.dark)
            .tint(.white)
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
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
        .onAppear {
            AppDelegate.orientationLock = [.portrait, .landscapeLeft, .landscapeRight]
            playback.attachParty()
            if playback.currentURL != item.url {
                playback.start(item.url)
            }
            scheduleControlsAutoHide()
        }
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
        .onDisappear {
            if !playback.preservesBackgroundVideo {
                AppDelegate.orientationLock = .portrait
                requestOrientation(landscape: false)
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
        .onChange(of: scenePhase) { phase in
            if phase == .active {
                party.resumeConnection()
            }
        }
        .onChange(of: playback.playing) { _ in scheduleControlsAutoHide() }
        .onReceive(clock) { _ in
            playback.refresh()
            if playback.playing { playback.player.rate = party.active ? 1 : speed }
            if autoplayNext && (!party.active || party.isHost) && playback.finished, let next = nextEpisode {
                currentItem = next
                playback.start(next.url)
            }
        }
        .onReceive(party.$requestedMedia) { media in
            guard let media, media.url != (currentItem ?? item).url else { return }
            currentItem = media
            playback.start(media.url)
        }
    }

    private var topBar: some View {
        HStack(spacing: 12) {
            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 19, weight: .regular))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close player")

            Text((currentItem ?? item).title.withoutMediaExtension)
                .font(.system(size: 15, weight: .regular))
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 8) {
                Button {
                    requestOrientation(landscape: !isLandscape)
                    scheduleControlsAutoHide()
                } label: {
                    VLCRotateIcon()
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Rotate screen")

                Button {
                    hideControlsWorkItem?.cancel()
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.86)) {
                        showPlaylist.toggle()
                    }
                } label: {
                    VLCPlaylistIcon()
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Playlist")

                Button {
                    hideControlsWorkItem?.cancel()
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.86)) {
                        showTelepartySidebar.toggle()
                    }
                } label: {
                    let isPartyActive = party.active || party.connecting
                    Image(systemName: isPartyActive ? "person.2.fill" : "person.2")
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(party.active ? Color.green : Color.white)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Teleparty")
            }
        }
        .foregroundStyle(.white)
    }

    private var controls: some View {
        VStack(spacing: 6) {
            HStack {
                Text(scrubbing ? Playback.formatTime(fromFraction: sliderPosition, elapsedText: playback.elapsed, currentPosition: playback.position) : playback.elapsed)
                    .font(.system(size: 13, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(vlcOrange)

                Spacer()

                Button {
                    showRemainingTime.toggle()
                    scheduleControlsAutoHide()
                } label: {
                    Text(showRemainingTime ? playback.remainingText : playback.durationText)
                        .font(.system(size: 13, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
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
                        hideControlsWorkItem?.cancel()
                    } else {
                        playback.seek(sliderPosition)
                        scheduleControlsAutoHide()
                    }
                    scrubbing = editing
                }
            )
            .accessibilityLabel("Playback position")

            HStack {
                HStack(spacing: 10) {
                    Button {
                        locked = true
                        showUnlockHint = false
                        hideControlsWorkItem?.cancel()
                    } label: {
                        VLCLockIcon()
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Lock playback controls")

                    Button {
                        hideControlsWorkItem?.cancel()
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.86)) {
                            showAudioSubSheet = true
                        }
                    } label: {
                        VLCSpeechBubbleIcon()
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Audio and subtitles")
                }

                Spacer()

                HStack(spacing: 16) {
                    Button {
                        if let prev = previousEpisode {
                            currentItem = prev
                            playback.start(prev.url)
                        } else {
                            playback.jump(-Double(skipSeconds))
                        }
                        scheduleControlsAutoHide()
                    } label: {
                        Image(systemName: "backward.end.fill")
                            .font(.system(size: 18, weight: .semibold))
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(previousEpisode != nil ? "Previous episode" : "Back \(skipSeconds) seconds")

                    Button {
                        playback.toggle()
                        scheduleControlsAutoHide()
                    } label: {
                        ZStack {
                            Circle()
                                .stroke(.white, lineWidth: 1.8)
                                .frame(width: 44, height: 44)
                            Image(systemName: playback.playing ? "pause.fill" : "play.fill")
                                .font(.system(size: 16, weight: .bold))
                                .offset(x: playback.playing ? 0 : 1)
                        }
                        .frame(width: 48, height: 48)
                        .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(playback.playing ? "Pause" : "Play")

                    Button {
                        if let next = nextEpisode {
                            currentItem = next
                            playback.start(next.url)
                        } else {
                            playback.jump(Double(skipSeconds))
                        }
                        scheduleControlsAutoHide()
                    } label: {
                        Image(systemName: "forward.end.fill")
                            .font(.system(size: 18, weight: .semibold))
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(nextEpisode != nil ? "Next episode" : "Forward \(skipSeconds) seconds")
                }

                Spacer()

                HStack(spacing: 10) {
                    VLCAspectRatioIcon()
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            let all = VLCAspectOption.allCases
                            if let idx = all.firstIndex(of: aspectOption) {
                                let next = all[(idx + 1) % all.count]
                                playback.selectAspect(next)
                                showCenterHUD(next.rawValue)
                            }
                            scheduleControlsAutoHide()
                        }
                        .onLongPressGesture(minimumDuration: 0.3) {
                            hideControlsWorkItem?.cancel()
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.86)) {
                                showAspectSheet = true
                            }
                        }
                        .accessibilityLabel("Aspect ratio")
                        .accessibilityHint("Tap to cycle aspect ratio, hold for all options")

                    Button {
                        hideControlsWorkItem?.cancel()
                        showMoreSheet = true
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 19, weight: .semibold))
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("More playback options")
                }
            }
            .foregroundStyle(.white)
            .padding(.top, 2)
        }
    }

    private func handleSingleTap() {
        if locked {
            withAnimation(.easeInOut(duration: 0.2)) { showUnlockHint.toggle() }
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
        guard !locked, playback.seekable else { return }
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
        guard !locked else { return }
        playback.toggle()
        showCenterHUD(playback.playing ? "Paused" : "Playing")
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

    private func showCenterHUD(_ text: String) {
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

    private func scheduleControlsAutoHide() {
        hideControlsWorkItem?.cancel()
        let anySheetOpen = showPlaylist || showTelepartySidebar || showAudioSubSheet || showAspectSheet || showMoreSheet || searchSubtitle || importSubtitle
        guard controlsTimeout > 0, playback.playing, !scrubbing, !locked, !anySheetOpen else { return }
        let item = DispatchWorkItem {
            withAnimation(.easeInOut(duration: 0.25)) {
                showControls = false
            }
        }
        hideControlsWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(controlsTimeout), execute: item)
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

final class Playback: NSObject, ObservableObject, VLCMediaPlayerDelegate {
    static let shared = Playback()
    @Published private(set) var aspectOption: VLCAspectOption = .original

    func selectAspect(_ option: VLCAspectOption) {
        aspectOption = option
        option.apply(to: player)
        videoView.updateVideoGeometry(size: player.videoSize, aspectRatio: player.videoAspectRatio,
                                      fillsContainer: player.videoFitMode == .larger)
        videoView.stabilizeInlineLayout()
    }
    // VLC retains its rendering target while the full-screen SwiftUI host is recreated.
    // Moving this same view avoids replacing an active video output on mini-player resume.
    lazy var videoView = VLCPictureInPictureView(playback: self)
    @Published private(set) var pictureInPictureActive = false
    private var pictureInPictureController: (any VLCPictureInPictureWindowControlling)?
    private(set) var pictureInPictureGeneration = UUID()
    private var backgroundPause: DispatchWorkItem?
    private var pipSeekCompletion: (() -> Void)?
    private var pipSeekTimeout: DispatchWorkItem?

    var preservesBackgroundVideo: Bool {
        pictureInPictureActive || (UIApplication.shared.applicationState != .active && pictureInPictureController != nil && player.isPlaying)
    }

    func preparePictureInPicture(_ controller: any VLCPictureInPictureWindowControlling) {
        guard currentURL != nil, AVPictureInPictureController.isPictureInPictureSupported() else { return }
        pictureInPictureController?.stateChangeEventHandler = nil
        pictureInPictureController = controller
        let generation = pictureInPictureGeneration
        controller.stateChangeEventHandler = { [weak self] active in
            DispatchQueue.main.async {
                guard let self, self.pictureInPictureGeneration == generation else { return }
                self.pictureInPictureActive = active
                if active {
                    self.videoView.holdInlineLayout()
                    self.backgroundPause?.cancel()
                } else {
                    if UIApplication.shared.applicationState == .active {
                        self.videoView.restoreInlineLayout()
                    }
                    if UIApplication.shared.applicationState == .background { self.pause() }
                }
            }
        }
        controller.invalidatePlaybackState()
    }

    func applicationPhaseChanged(_ phase: ScenePhase) {
        backgroundPause?.cancel()
        if phase == .active && !pictureInPictureActive {
            if videoView.holdsInlineLayout {
                videoView.restoreInlineLayout()
            } else {
                videoView.stabilizeInlineLayout()
            }
        }
        guard phase == .background, currentURL != nil else { return }
        storePosition()
        // Let iOS complete automatic PiP before applying the non-PiP pause policy.
        let generation = pictureInPictureGeneration
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.pictureInPictureGeneration == generation,
                  UIApplication.shared.applicationState == .background, !self.pictureInPictureActive else { return }
            self.pause()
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
    var currentURL: URL? { url }
    private var applyingParty = false
    // VLC can keep reporting advancing timestamps after a remote pause.
    private var partyPausedTime: Double?
    private var milliseconds: Double { partyPausedTime ?? Double(player.time.intValue) }
    private var isRunning: Bool { partyPausedTime == nil && player.isPlaying }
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
            self.partyPausedTime = playing ? nil : target
            if !playing {
                self.player.pause()
                self.playing = false
                self.updatePausedProgress()
                self.updateTimeLabels()
            }
            if self.player.isSeekable { self.player.time = VLCTime(int: Int32(target)) }
            if playing { self.player.play() }
            self.applyingParty = false
        }
    }
    private func partyControl(_ name: String, time: Double? = nil, playing: Bool? = nil) {
        guard !applyingParty else { return }
        TelepartySession.shared.localControl(name, position: time ?? milliseconds, playing: playing ?? isRunning)
    }
    let player = VLCMediaPlayer()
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
    private var url: URL?
    private var pendingPosition = 0.0
    private var seekTarget: Double?
    private var seekIssuedAt: Date?
    private var durationMilliseconds = 0.0
    private var lastPosition = 0.0
    private var selectedDialogue = false
    private var bufferProgress = 1.0
    private var previousIdleTimer: Bool?
    private var openingSince = Date()

    func start(_ url: URL) {
        if self.url != nil { storePosition() }
        resetPictureInPicture()
        self.url = url
        partyPausedTime = nil
        finished = false
        selectedDialogue = false
        player.delegate = self
        if previousIdleTimer == nil { previousIdleTimer = UIApplication.shared.isIdleTimerDisabled }
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        try? AVAudioSession.sharedInstance().setActive(true)
        pendingPosition = TelepartySession.shared.active ? 0 : savedPosition(for: url)
        seekTarget = nil
        seekIssuedAt = nil
        durationMilliseconds = (UserDefaults.standard.dictionary(forKey: "playbackDurations") as? [String: Double])?[url.absoluteString] ?? 0
        if !durationMilliseconds.isFinite || durationMilliseconds < 0 { durationMilliseconds = 0 }
        lastPosition = pendingPosition
        position = pendingPosition
        bufferProgress = 1
        openingSince = Date()
        elapsed = "0:00"
        durationText = "--:--"
        remainingText = "--:--"
        playing = false
        seekable = false
        updateTimeLabels(initial: true)
        failed = false
        loading = true
        player.media = VLCMedia(url: url)
        aspectOption.apply(to: player)
        player.play()
        TelepartySession.shared.opened(MediaItem(title: url.lastPathComponent, url: url))
    }

    func pause() {
        partyControl("pause", playing: false)
        player.pause()
        UIApplication.shared.isIdleTimerDisabled = previousIdleTimer ?? false
        storePosition()
    }

    func toggle() {
        if isRunning {
            pause()
        } else if player.state == .stopped, let url {
            start(url)
        } else {
            let resumeTime = milliseconds
            partyPausedTime = nil
            player.play()
            partyControl("play", time: resumeTime, playing: true)
        }
    }

    func jump(_ seconds: Double) {
        guard player.isSeekable else { return }
        if durationMilliseconds > 0 {
            seek((milliseconds + seconds * 1000) / durationMilliseconds)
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
    }

    private func updatePausedProgress() {
        guard let time = partyPausedTime, durationMilliseconds > 0 else { return }
        position = min(time / durationMilliseconds, 1)
        lastPosition = position
    }

    private func updateTimeLabels(initial: Bool = false) {
        let waitingForSeek = pendingPosition > 0 || seekTarget != nil
        let time = waitingForSeek || initial ? position * durationMilliseconds : max(0, milliseconds)
        elapsed = Self.formatSeconds(time / 1000)
        if durationMilliseconds > 0 {
            durationText = Self.formatSeconds(durationMilliseconds / 1000)
            remainingText = "-" + Self.formatSeconds(max(0, durationMilliseconds - time) / 1000)
        }
    }

    func setSoftwareVolumeBoost(_ level: Double) {
        // 0...1 uses iOS system volume; 1...2 boosts VLC software gain (100...200%).
        let vlcVolume = level > 1.0 ? Int32((min(level, 2.0) * 100.0).rounded()) : 100
        player.audio?.volume = vlcVolume
    }

    func refresh() {
        guard url != nil else { return }
        let state = player.state
        videoView.updateVideoGeometry(size: player.videoSize, aspectRatio: player.videoAspectRatio,
                                      fillsContainer: player.videoFitMode == .larger)
        let length = Double(player.media?.length.intValue ?? 0)
        if length > 0 { durationMilliseconds = length }
        if !failed && (state == .error || (loading && Date().timeIntervalSince(openingSince) > 45 && !player.isPlaying)) {
            failed = true
            loading = false
            player.stop()
        } else if !failed {
            loading = state == .opening || (state == .playing && bufferProgress < 1)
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
                position = min(max(player.position, 0), 1)
                lastPosition = position
            }
            if state == .stopped && lastPosition >= 0.97 { finished = true; lastPosition = 0 }
        }
        playing = isRunning
        seekable = player.isSeekable
        updateTimeLabels()
        if seekTarget == nil { finishPictureInPictureSeek() }
        pictureInPictureController?.invalidatePlaybackState()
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
        TelepartySession.shared.ready(!loading && !failed && seekable)
    }

    func mediaPlayerBufferingChanged(_ progress: Float) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.url != nil else { return }
            if self.bufferProgress == 1 && progress < 1 { self.openingSince = Date() }
            self.bufferProgress = Double(progress)
            self.refresh()
        }
    }

    func mediaPlayerTimeChanged(_ notification: Notification) {
        DispatchQueue.main.async { [weak self] in self?.refresh() }
    }

    func mediaPlayerStateChanged(_ newState: VLCMediaPlayerState) {
        DispatchQueue.main.async { [weak self] in self?.refresh() }
    }

    func mediaPlayerLengthChanged(_ length: Int64) {
        DispatchQueue.main.async { [weak self] in self?.refresh() }
    }

    func stop() {
        guard url != nil else { return }
        resetPictureInPicture()
        storePosition()
        url = nil
        seekTarget = nil
        seekIssuedAt = nil
        pendingPosition = 0
        player.delegate = nil
        player.stop()
        UIApplication.shared.isIdleTimerDisabled = previousIdleTimer ?? false
        previousIdleTimer = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func savedPosition(for url: URL) -> Double {
        guard UserDefaults.standard.object(forKey: "resumePlayback") as? Bool ?? true else { return 0 }
        let positions = UserDefaults.standard.dictionary(forKey: "playbackPositions") as? [String: Double] ?? [:]
        let position = positions[url.absoluteString] ?? 0
        return (0.001..<0.97).contains(position) ? position : 0
    }

    private func storePosition() {
        guard let url, UserDefaults.standard.object(forKey: "saveWatchHistory") as? Bool ?? true else { return }
        var positions = UserDefaults.standard.dictionary(forKey: "playbackPositions") as? [String: Double] ?? [:]
        positions[url.absoluteString] = lastPosition > 0.001 && lastPosition < 0.97 ? lastPosition : nil
        UserDefaults.standard.set(positions, forKey: "playbackPositions")
        if durationMilliseconds > 0 {
            var durations = UserDefaults.standard.dictionary(forKey: "playbackDurations") as? [String: Double] ?? [:]
            durations[url.absoluteString] = durationMilliseconds
            UserDefaults.standard.set(durations, forKey: "playbackDurations")
        }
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

private struct VLCVideoSurface: UIViewRepresentable {
    let playback: Playback

    func makeCoordinator() -> Playback { playback }

    func makeUIView(context: Context) -> UIView {
        let view = VLCVideoContainer(videoView: playback.videoView)
        if (playback.player.drawable as? UIView) !== playback.videoView {
            playback.player.drawable = playback.videoView
        }
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        guard playback.videoView.superview === view else { return }
        playback.videoView.stabilizeInlineLayout()
    }

    static func dismantleUIView(_ view: UIView, coordinator: Playback) {
        // A previous host can be dismantled after the next host has already mounted.
        guard coordinator.videoView.superview === view else { return }
        coordinator.videoView.removeFromSuperview()
        if !TelepartySession.shared.active && !coordinator.preservesBackgroundVideo {
            coordinator.stop()
            coordinator.player.drawable = nil
        }
    }
}

private struct VLCGestureSurface: UIViewRepresentable {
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
        .frame(height: 24)
        .opacity(enabled ? 1 : 0.45)
    }
}

private struct VLCVerticalBar: View {
    let icon: String
    @Binding var value: Double
    var maxValue: Double = 1.0

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white)
            if maxValue > 1.0 {
                Text("\(Int((min(max(value, 0), maxValue) * 100).rounded()))%")
                    .font(.system(size: 10, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(value > 1.0 ? vlcOrange : .white.opacity(0.85))
            }
            GeometryReader { geo in
                let height = max(geo.size.height, 1)
                let clamped = min(max(value, 0), maxValue)
                let normalized = clamped / maxValue
                ZStack(alignment: .bottom) {
                    Capsule()
                        .fill(Color.white.opacity(0.28))
                        .frame(width: 3)
                    Capsule()
                        .fill(value > 1.0 ? vlcOrange : .white)
                        .frame(width: 3, height: height * normalized)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { drag in
                            let progress = 1.0 - Double(drag.location.y / height)
                            value = min(max(progress * maxValue, 0), maxValue)
                        }
                )
            }
            .frame(width: 28, height: 145)
        }
    }
}

private struct VLCRotateIcon: View {
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 2.5)
                .stroke(.white, lineWidth: 1.5)
                .frame(width: 15, height: 11)
            Image(systemName: "arrow.triangle.2.circlepath")
                .font(.system(size: 18, weight: .regular))
                .foregroundStyle(.white)
                .opacity(0.001)
            Path { path in
                // Top-right curved arrow
                path.move(to: CGPoint(x: 13, y: 2))
                path.addQuadCurve(to: CGPoint(x: 19, y: 7), control: CGPoint(x: 18, y: 2))
                path.move(to: CGPoint(x: 17, y: 5.5))
                path.addLine(to: CGPoint(x: 19, y: 7.5))
                path.addLine(to: CGPoint(x: 20.5, y: 5))
                // Bottom-left curved arrow
                path.move(to: CGPoint(x: 8, y: 18))
                path.addQuadCurve(to: CGPoint(x: 2, y: 13), control: CGPoint(x: 3, y: 18))
                path.move(to: CGPoint(x: 0.5, y: 15))
                path.addLine(to: CGPoint(x: 2, y: 12.5))
                path.addLine(to: CGPoint(x: 4, y: 14.5))
            }
            .stroke(.white, style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round))
            .frame(width: 21, height: 20)
        }
    }
}

private struct VLCPlaylistIcon: View {
    var body: some View {
        ZStack(alignment: .topTrailing) {
            VStack(alignment: .leading, spacing: 3.5) {
                Rectangle().frame(width: 11, height: 1.7)
                Rectangle().frame(width: 18, height: 1.7)
                Rectangle().frame(width: 18, height: 1.7)
            }
            .frame(width: 18, height: 14, alignment: .bottomLeading)
            Image(systemName: "play.fill")
                .font(.system(size: 6.5, weight: .bold))
                .offset(x: 1, y: -1)
        }
        .foregroundStyle(.white)
    }
}

private struct VLCCastIcon: View {
    var body: some View {
        ZStack(alignment: .bottomLeading) {
            RoundedRectangle(cornerRadius: 2)
                .stroke(.white, lineWidth: 1.5)
                .frame(width: 19, height: 14)
            Path { path in
                path.addArc(center: CGPoint(x: 2, y: 12), radius: 2, startAngle: .degrees(-90), endAngle: .degrees(0), clockwise: false)
                path.addArc(center: CGPoint(x: 2, y: 12), radius: 5, startAngle: .degrees(-90), endAngle: .degrees(0), clockwise: false)
            }
            .stroke(.white, style: StrokeStyle(lineWidth: 1.4, lineCap: .round))
            .frame(width: 19, height: 14)
        }
    }
}

private struct VLCLockIcon: View {
    var body: some View {
        ZStack {
            Circle()
                .trim(from: 0.12, to: 0.92)
                .stroke(.white, style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
                .frame(width: 21, height: 21)
                .rotationEffect(.degrees(-25))
            Image(systemName: "lock.fill")
                .font(.system(size: 9.5, weight: .bold))
                .foregroundStyle(.white)
        }
    }
}

private struct VLCSpeechBubbleIcon: View {
    var body: some View {
        Image(systemName: "bubble.right")
            .font(.system(size: 18, weight: .regular))
            .foregroundStyle(.white)
    }
}

private struct VLCAspectRatioIcon: View {
    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            RoundedRectangle(cornerRadius: 2)
                .stroke(.white, lineWidth: 1.5)
                .frame(width: 20, height: 14)
            RoundedRectangle(cornerRadius: 1)
                .stroke(.white, lineWidth: 1.2)
                .frame(width: 9, height: 7)
                .padding(2)
        }
    }
}

private struct VLCAirPlayButton: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.tintColor = .white
        picker.activeTintColor = UIColor(red: 88 / 255, green: 101 / 255, blue: 242 / 255, alpha: 1.0)
        picker.prioritizesVideoDevices = true
        return picker
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}

private struct SystemVolumeBridge: UIViewRepresentable {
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
