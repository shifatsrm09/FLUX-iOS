import SwiftUI
import UIKit
import VLCKit

extension PlayerScreen {
    var telepartySidebar: some View {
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

    var aspectRatioPanel: some View {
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

    var playerSettings: some View {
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
}
