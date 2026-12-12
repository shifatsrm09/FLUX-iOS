import SwiftUI
import UIKit
import VLCKit

extension PlayerScreen {
    var audioSubtitlePanel: some View {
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

}
