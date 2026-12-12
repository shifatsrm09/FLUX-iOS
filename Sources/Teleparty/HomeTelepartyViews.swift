import SwiftUI

struct HomeTelepartyOverlay: View {
    @Binding var showTeleparty: Bool

    var body: some View {
        GeometryReader { geometry in
            let isPortrait = geometry.size.height > geometry.size.width
            ZStack(alignment: .trailing) {
                if showTeleparty {
                    Color.black.opacity(0.45)
                        .ignoresSafeArea()
                        .onTapGesture { showTeleparty = false }
                        .accessibilityHidden(true)
                        .transition(.opacity)

                    TelepartyScreen(onClose: { showTeleparty = false })
                        .padding(.top, isPortrait ? 8 : 0)
                        .frame(width: min(380, geometry.size.width * (isPortrait ? 0.85 : 0.5)))
                        .frame(maxHeight: .infinity)
                        .background(Color(white: 0.08).ignoresSafeArea())
                        .transition(.move(edge: .trailing))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
        }
        .allowsHitTesting(showTeleparty)
        .animation(.spring(response: 0.3, dampingFraction: 0.86), value: showTeleparty)
    }
}

struct TelepartyMiniPlayer: View {
    let mini: MediaItem
    let status: String
    @Binding var stream: MediaItem?
    @Binding var miniPlayerItem: MediaItem?
    let searchFocused: Bool
    let dismissSearchKeyboard: () -> Void
    private let sharedPlayback = Playback.shared
    @State private var playing = Playback.shared.playing

    var body: some View {
        HStack(spacing: 12) {
            Button {
                stream = mini
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "person.2.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.green)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(mini.title.withoutMediaExtension)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Text(status)
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.7))
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                sharedPlayback.toggle()
            } label: {
                Image(systemName: playing ? "pause.fill" : "play.fill")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                sharedPlayback.stop()
                miniPlayerItem = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white.opacity(0.75))
                    .frame(width: 32, height: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.ultraThinMaterial)
        .background(Color.black.opacity(0.8))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .padding(.horizontal, 10)
        .padding(.bottom, 56)
        .onReceive(sharedPlayback.$playing) { playing = $0 }
        .overlay {
            if searchFocused {
                Color.clear.contentShape(Rectangle())
                    .onTapGesture { dismissSearchKeyboard() }
            }
        }
    }
}
