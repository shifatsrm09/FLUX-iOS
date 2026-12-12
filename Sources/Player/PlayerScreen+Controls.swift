import SwiftUI
import UIKit
import VLCKit

extension PlayerScreen {
    var topBar: some View {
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

    var controls: some View {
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
                        setPlayerLocked(true)
                        showUnlockHint = false
                        hideControlsWorkItem?.cancel()
                    } label: {
                        VLCLockIcon()
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Lock playback controls and rotation")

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
                                chooseAspect(next)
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
}
