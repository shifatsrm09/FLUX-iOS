import SwiftUI
import UIKit
import CoreImage.CIFilterBuiltins

struct SyncDevicesScreen: View {
    @ObservedObject private var sync = DeviceSync.shared
    @State private var copied = false
    @State private var scanning = false
    @State private var scannedCode: String?
    @State private var input = ""
    @FocusState private var codeFocused: Bool
    @State private var inputFrame = CGRect.zero
    @State private var removing: SyncMember?

    var body: some View {
        Group {
            if sync.pairing {
                pairingPage
                    .navigationBarBackButtonHidden(true)
                    .toolbar {
                        ToolbarItem(placement: .navigationBarLeading) {
                            Button { sync.cancel() } label: {
                                Image(systemName: "chevron.left")
                                    .frame(width: 36, height: 44)
                                    .contentShape(Rectangle())
                            }
                            .accessibilityLabel("Back to Sync Devices")
                        }
                    }
            } else {
                devicesList
            }
        }
        .toolbar(.visible, for: .navigationBar)
    }

    private var devicesList: some View {
        List {
            Section {
                Button {
                    codeFocused = false
                    sync.start()
                } label: {
                    Label(sync.link == nil ? "Create pairing code" : "Link another device", systemImage: "qrcode")
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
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
                        .focused($codeFocused)
                        .onGeometryChange(for: CGRect.self) { geometry in
                            geometry.frame(in: .global)
                        } action: { inputFrame = $0 }
                    Button("Join") {
                        sync.start(input)
                        input = ""
                    }.disabled(!DeviceSync.valid(input))
                } header: {
                    Text("Join with a code")
                }
                Section {
                    Button { scanning = true } label: {
                        Label("Scan QR Code", systemImage: "qrcode.viewfinder")
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color(white: 0.8))
                    .listRowSeparator(.hidden)
                } footer: {
                    Text("Confirm only when the codes on both devices match.")
                }
            }
        }
        .scrollDismissesKeyboard(.immediately)
        .simultaneousGesture(SpatialTapGesture(coordinateSpace: .global).onEnded { tap in
            if !inputFrame.contains(tap.location) { codeFocused = false }
        }, including: codeFocused ? .all : .subviews)
        .navigationTitle("Sync Devices")
        .navigationBarTitleDisplayMode(.inline)
        .fullScreenCover(isPresented: $scanning, onDismiss: {
            guard let pin = scannedCode else { return }
            scannedCode = nil
            input = ""
            sync.start(pin)
        }) {
            PairingScanner { pin in
                scannedCode = pin
                scanning = false
            }
        }
        .confirmationDialog("Disconnect device?", isPresented: Binding(
            get: { removing != nil }, set: { if !$0 { removing = nil } }
        ), titleVisibility: .visible, presenting: removing) { member in
            Button("Disconnect", role: .destructive) { Task { await sync.remove(member.id) } }
        } message: { _ in
            Text("Local copies stay. Disconnecting the last device deletes the group’s cloud data.")
        }
    }

    private var pairingPage: some View {
        GeometryReader { viewport in
            // Count only the space between the navigation and tab bars.
            let insets = viewport.safeAreaInsets
            let available = max(0, viewport.size.height - insets.top - insets.bottom)
            ScrollView(showsIndicators: false) {
                VStack(spacing: 12) {
                    if !sync.comparison.isEmpty {
                        Text(sync.comparison).font(.title2.monospaced().bold())
                    } else if !sync.code.isEmpty {
                        if let image = qr(sync.code) {
                            let size = min(250, max(0, viewport.size.width - 40))
                            Image(uiImage: image).interpolation(.none).resizable()
                                .padding(20)
                                .frame(width: size, height: size)
                                .background(.white)
                                .accessibilityHidden(true)
                                .padding(.top, 50)
                        }
                        HStack(spacing: 0) {
                            Color.clear.frame(width: 44, height: 44)
                            Text(sync.code).font(.title2.monospaced().bold())
                                .lineLimit(1).minimumScaleFactor(0.75)
                            Button {
                                UIPasteboard.general.string = sync.code
                                copied = true
                            } label: {
                                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                                    .font(.system(size: 16))
                                    .foregroundStyle(Color(white: 0.8))
                                    .frame(width: 44, height: 44)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(copied ? "Code copied" : "Copy pairing code")
                            .task(id: copied) {
                                guard copied else { return }
                                do { try await Task.sleep(for: .seconds(1.5)) } catch { return }
                                copied = false
                            }
                            .onDisappear { copied = false }
                        }
                    } else {
                        ProgressView()
                    }
                    Text(sync.pairStatus).font(.subheadline).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    if !sync.comparison.isEmpty {
                        Button("Codes match") { sync.approve() }.disabled(!sync.canApprove)
                            .frame(minHeight: 46)
                    }
                    Button("Cancel", role: .cancel) { sync.cancel() }.frame(minHeight: 46)
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 16)
                .frame(maxWidth: .infinity, minHeight: available,
                       alignment: sync.comparison.isEmpty && !sync.code.isEmpty ? .top : .center)
            }
            .padding(.top, insets.top)
            .padding(.bottom, insets.bottom)
        }
        .navigationTitle(sync.hosting && sync.comparison.isEmpty ? "Create Pairing Code" : "Pair Devices")
        .navigationBarTitleDisplayMode(.inline)
        .background(Color.black)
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
