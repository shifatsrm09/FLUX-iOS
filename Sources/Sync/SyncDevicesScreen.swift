import SwiftUI
import CoreImage.CIFilterBuiltins

struct SyncDevicesScreen: View {
    @ObservedObject private var sync = DeviceSync.shared
    @State private var input = ""
    @State private var removing: SyncMember?

    var body: some View {
        List {
            if sync.pairing {
                Section("Pair devices") {
                    if !sync.comparison.isEmpty {
                        Text(sync.comparison).font(.title2.monospaced().bold())
                        Text(sync.pairStatus).foregroundStyle(.secondary)
                        Button("Codes match") { sync.approve() }.disabled(!sync.canApprove)
                    } else if !sync.code.isEmpty {
                        VStack(spacing: 16) {
                            if let image = qr(sync.code) {
                                Image(uiImage: image).interpolation(.none).resizable()
                                    .frame(width: 174, height: 174).padding(24).background(.white)
                                    .accessibilityHidden(true)
                            }
                            Text(sync.code).font(.title2.monospaced().bold()).textSelection(.enabled)
                        }
                        .frame(maxWidth: .infinity)
                        Text(sync.pairStatus).foregroundStyle(.secondary)
                    } else {
                        HStack { ProgressView(); Text(sync.pairStatus) }
                    }
                    Button("Cancel", role: .cancel) { sync.cancel() }
                }
            } else {
                Section {
                    Button { sync.start() } label: {
                        Label(sync.link == nil ? "Create pairing code" : "Link another device", systemImage: "qrcode")
                    }
                    if sync.link != nil {
                        Button("Sync now") { sync.exchange() }
                    }
                    if !sync.status.isEmpty { Text(sync.status).font(.subheadline).foregroundStyle(.secondary) }
                } footer: {
                    Text("Share bookmarks, watch history and playback progress with trusted devices. Downloads stay here.")
                }
                if let group = sync.link {
                    Section("Linked devices") {
                        ForEach(sync.members.isEmpty ? [SyncMember(id: group.id)] : sync.members) { member in
                            Button { removing = member } label: {
                                HStack {
                                    Text(member.id == group.id ? "This device" : "Device")
                                    Spacer()
                                    Text(member.id.prefix(8).uppercased()).monospaced().foregroundStyle(.secondary)
                                    Image(systemName: "minus.circle").foregroundStyle(.secondary)
                                }.foregroundStyle(.primary)
                            }
                        }
                    }
                } else {
                    Section {
                        TextField("10-digit code", text: $input)
                            .keyboardType(.numberPad).textContentType(.oneTimeCode)
                        Button("Join") {
                            sync.start(input)
                            input = ""
                        }.disabled(!DeviceSync.valid(input))
                    } header: {
                        Text("Join with a code")
                    } footer: {
                        Text("Or scan a FLUX pairing QR with Camera and tap the prompt. Confirm only when both screens match.")
                    }
                }
            }
        }
        .navigationTitle("Sync Devices")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Disconnect device?", isPresented: Binding(
            get: { removing != nil }, set: { if !$0 { removing = nil } }
        ), titleVisibility: .visible, presenting: removing) { member in
            Button("Disconnect", role: .destructive) { Task { await sync.remove(member.id) } }
        } message: { _ in
            Text("Local copies stay. Disconnecting the last device deletes the group’s cloud data.")
        }
    }

    private func qr(_ code: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(("flux://sync/pair?code=" + code).utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage,
              let image = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return UIImage(cgImage: image)
    }
}
