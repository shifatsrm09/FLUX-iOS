import SwiftUI
import VLCKit

struct PlaybackOptionsSidebar: View {
    @ObservedObject var playback: Playback
    @Binding var speed: Float
    @Binding var lockRotationOnly: Bool
    let inParty: Bool
    let close: () -> Void
    @State private var page: Page?

    private enum Page: String {
        case speed = "Playback Speed"
        case equalizer = "Equalizer"
        case sleep = "Sleep Timer"
        case lockBehavior = "Lock Behavior"
    }

    var body: some View {
        GeometryReader { geo in
            let portrait = geo.size.height > geo.size.width
            ZStack(alignment: .trailing) {
                Color.black.opacity(0.45)
                    .ignoresSafeArea()
                    .onTapGesture(perform: close)
                    .accessibilityHidden(true)
                VStack(spacing: 0) {
                    HStack(spacing: 8) {
                        if page != nil {
                            Button { page = nil } label: {
                                Image(systemName: "chevron.left").frame(width: 36, height: 44)
                            }.accessibilityLabel("Back")
                        }
                        Text(page?.rawValue ?? "Playback Options")
                            .font(.headline.weight(.semibold))
                        Spacer()
                        Button(action: close) {
                            Image(systemName: "xmark").frame(width: 44, height: 44)
                        }.accessibilityLabel("Close playback options")
                    }
                    .padding(.top, portrait ? 8 : 12)
                    .padding(.horizontal, 14)
                    .padding(.bottom, 12)
                    Divider().background(Color.white.opacity(0.12))
                    ScrollView {
                        VStack(spacing: 2) { options }
                            .padding(.vertical, 6)
                    }
                    .id(page)
                    .padding(.bottom, geo.safeAreaInsets.bottom)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.white)
                .frame(width: min(380, geo.size.width * (portrait ? 0.85 : 0.5)))
                .frame(maxHeight: .infinity)
                .background(Color(white: 0.08).ignoresSafeArea())
                .transition(.move(edge: .trailing))
            }
        }
        .zIndex(20)
    }

    @ViewBuilder private var options: some View {
        switch page {
        case nil:
            menu(.speed, icon: "speedometer") { Text(inParty ? "1×" : "\(speed.formatted())×") }
            menu(.equalizer, icon: "slider.vertical.3") {
                Text(playback.equalizerPreset.map { VLCAudioEqualizer.presets[$0].name } ?? "Off")
            }
            menu(.sleep, icon: "moon.zzz") { timerStatus }
            menu(.lockBehavior, icon: "lock") {
                Text(lockRotationOnly ? "Only Rotation" : "Default")
            }
        case .lockBehavior:
            choice("Default", selected: !lockRotationOnly) { lockRotationOnly = false }
            choice("Only Rotation", selected: lockRotationOnly) { lockRotationOnly = true }
        case .speed:
            if inParty {
                Text("Teleparty keeps playback at 1× for everyone.")
                    .font(.footnote).foregroundStyle(.secondary).padding()
            }
            ForEach([Float(0.25), 0.5, 0.75, 1, 1.25, 1.5, 2, 3, 4], id: \.self) { rate in
                choice("\(rate.formatted())×", selected: (inParty ? 1 : speed) == rate) {
                    speed = rate
                    playback.player.rate = rate
                }.disabled(inParty)
            }
        case .equalizer:
            choice("Off", selected: playback.equalizerPreset == nil) { playback.setEqualizer(nil) }
            ForEach(Array(VLCAudioEqualizer.presets.enumerated()), id: \.offset) { entry in
                choice(entry.element.name, selected: playback.equalizerPreset == entry.offset) {
                    playback.setEqualizer(entry.offset)
                }
            }
        case .sleep:
            choice("Off", selected: playback.sleepTimer == .off) { playback.setSleepTimer(.off) }
            ForEach([10, 15, 30, 45], id: \.self) { minutes in
                choice("\(minutes) minutes", selected: selectedMinutes == minutes) {
                    playback.setSleepTimer(.minutes(minutes, until: Date().addingTimeInterval(Double(minutes * 60))))
                }
            }
            choice("End of Track", selected: playback.sleepTimer == .endOfTrack) {
                playback.setSleepTimer(.endOfTrack)
            }
        }
    }

    private var selectedMinutes: Int? {
        if case let .minutes(value, _) = playback.sleepTimer { return value }
        return nil
    }

    @ViewBuilder private var timerStatus: some View {
        switch playback.sleepTimer {
        case .off: Text("Off")
        case .endOfTrack: Text("End of Track")
        case .minutes(_, let end): Text(end, style: .timer).monospacedDigit().fixedSize()
        }
    }

    private func menu<Value: View>(_ destination: Page, icon: String, @ViewBuilder value: () -> Value) -> some View {
        Button { page = destination } label: {
            HStack(spacing: 10) {
                Image(systemName: icon).frame(width: 22)
                Text(destination.rawValue).layoutPriority(1)
                Spacer(minLength: 0)
                value().foregroundStyle(.secondary).lineLimit(1)
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
            }
            .font(.subheadline)
            .padding(.horizontal, 14)
            .frame(minHeight: 56)
            .contentShape(Rectangle())
        }
    }

    private func choice(_ title: String, selected: Bool, apply: @escaping () -> Void) -> some View {
        Button {
            apply()
            page = nil
        } label: {
            HStack {
                Text(title)
                Spacer()
                if selected { Image(systemName: "checkmark").foregroundStyle(Color.fluxAccent) }
            }
            .font(.subheadline.weight(selected ? .semibold : .regular))
            .padding(.horizontal, 16)
            .frame(minHeight: 48)
            .background(selected ? Color.white.opacity(0.07) : Color.clear)
            .contentShape(Rectangle())
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
