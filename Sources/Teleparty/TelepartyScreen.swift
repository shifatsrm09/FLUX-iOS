import SwiftUI

struct TelepartyScreen: View {
    var onClose: (() -> Void)? = nil
    @ObservedObject private var party = TelepartySession.shared
    @State private var code = ""
    @Environment(\.dismiss) private var dismiss

    private func close() {
        if let onClose { onClose() } else { dismiss() }
    }
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Teleparty")
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(.white)
                Spacer()
                Button { close() } label: {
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
                    VStack(alignment: .leading, spacing: 8) {
                        Label(party.status, systemImage: (party.active || party.connecting) ? "person.2.fill" : "person.2")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white.opacity(0.65))

                        if !party.code.isEmpty {
                            HStack {
                                Text(party.code)
                                    .font(.title2.monospacedDigit().weight(.medium))
                                    .foregroundStyle(.white)
                                Spacer()
                                Button("Copy") { UIPasteboard.general.string = party.code }
                                    .buttonStyle(.plain)
                                    .frame(minWidth: 44, minHeight: 44)
                            }
                        }
                        if party.active {
                            Text("\(party.memberCount) members • \(party.isHost ? "Host" : "Guest")")
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.75))
                        }
                        if let error = party.error {
                            Text(error)
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.75))
                        }
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    

                    if !party.active && !party.connecting {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Create a room")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(.white.opacity(0.7))
                            Button {
                                party.host()
                            } label: {
                                Text("Create room")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.white)
                                    .frame(maxWidth: .infinity)
                                    .frame(minHeight: 44)
                                    .background(Color.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 6))
                            }
                            .buttonStyle(.plain)
                        }

                        VStack(alignment: .leading, spacing: 8) {
                            Text("Join a room")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(.white.opacity(0.7))
                            TextField("Five-digit room code", text: $code)
                                .keyboardType(.numberPad)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 9)
                                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                                .foregroundStyle(.white)
                            Button {
                                party.join(code)
                            } label: {
                                Text("Join")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.white)
                                    .frame(maxWidth: .infinity)
                                    .frame(minHeight: 44)
                                    .background(code.count == 5 ? Color.white.opacity(0.10) : Color.white.opacity(0.15), in: RoundedRectangle(cornerRadius: 6))
                            }
                            .buttonStyle(.plain)
                            .disabled(code.count != 5)
                        }
                    } else {
                        VStack(spacing: 8) {
                            if let item = party.currentMedia, item.kind == .video {
                                Button {
                                    party.requestedMedia = item
                                    close()
                                } label: {
                                    Text("Watch together")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.white)
                                        .frame(maxWidth: .infinity)
                                        .frame(minHeight: 44)
                                        .background(Color.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 6))
                                }
                                .buttonStyle(.plain)
                            }
                            Button(role: .destructive) {
                                party.leave()
                            } label: {
                                Text(party.connecting ? "Cancel" : "Leave room")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.white.opacity(0.75))
                                    .frame(maxWidth: .infinity)
                                    .frame(minHeight: 44)
                                    .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 6))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(14)
            }
        }
        .tint(.white)
        .background(Color(white: 0.08).ignoresSafeArea())
    }
}
