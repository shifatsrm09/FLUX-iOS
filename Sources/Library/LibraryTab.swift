import SwiftUI

struct LibraryTab: View {
    @ObservedObject var offline: OfflineLibrary
    let selectedTab: Int
    @Binding var importing: Bool
    @Binding var choosingFolder: Bool
    let presentLink: () -> Void
    let play: (MediaItem) -> Void
    @State private var libraryQuery = ""
    @State private var libraryTarget: UUID?
    @Environment(\.scenePhase) private var libraryPhase

    var body: some View {
        let activeCount = offline.activeDownloadCount
        NavigationStack {
            VStack(spacing: 0) {
                HStack {
                    Text("Library").font(.title2.bold()).foregroundStyle(.primary)
                    Spacer()
                    Button(action: presentLink) {
                        Image(systemName: "link").frame(width: 36, height: 36)
                    }
                    .accessibilityLabel("Open Link")
                    NavigationLink {
                        DownloadsScreen(offline: offline) { id in
                            libraryQuery = ""
                            libraryTarget = id
                        }
                    } label: {
                        Image(systemName: "arrow.down.circle")
                            .frame(width: 36, height: 36)
                            .overlay(alignment: .topTrailing) {
                                if activeCount > 0 {
                                    Text(activeCount > 99 ? "99+" : "\(activeCount)")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 4)
                                        .frame(minWidth: 16, minHeight: 16)
                                        .background(Color.fluxAccent, in: Capsule())
                                        .offset(x: 4, y: -2)
                                        .accessibilityHidden(true)
                                }
                            }
                    }
                    .accessibilityLabel("Downloads")
                    .accessibilityValue(activeCount == 0 ? "No active downloads" : "\(activeCount) downloading")
                    Menu {
                        Button { importing = true } label: {
                            Label("Import Files", systemImage: "doc")
                        }
                        Button { choosingFolder = true } label: {
                            Label("Import Folder", systemImage: "folder")
                        }
                        .disabled(offline.importingFolder != nil)
                    } label: {
                        Image(systemName: "plus").frame(width: 36, height: 36)
                    }
                    .accessibilityLabel("Import")
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                HStack {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Search downloaded videos", text: $libraryQuery)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                .padding(10)
                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
                .padding(.horizontal, 16)
                .padding(.bottom, 6)
                if let name = offline.importingFolder {
                    HStack {
                        ProgressView()
                        Text("Importing " + name).lineLimit(1)
                        Spacer()
                        Button("Cancel") { offline.cancelFolderImport() }
                    }
                    .font(.subheadline)
                    .padding(.horizontal, 16)
                }
                ManagedFilesList(offline: offline, query: libraryQuery, play: play, libraryTarget: $libraryTarget)
                    .onAppear { offline.reloadLibrary() }
                    .onChange(of: libraryPhase) { phase in
                        if phase == .active && selectedTab == 2 { offline.reloadLibrary() }
                    }
            }
            .toolbar(.hidden, for: .navigationBar)
        }
    }
}

struct ImportPrompt: View {
    let choose: (Bool?) -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.4)
                .ignoresSafeArea()
                .onTapGesture { choose(nil) }
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Import into FLUX")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(.white)
                        .accessibilityAddTraits(.isHeader)
                    Text("Move removes the originals from their current location. Copy keeps them there.")
                        .font(.system(size: 13))
                        .foregroundStyle(Color(white: 0.65))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 18)
                .padding(.top, 18)
                .padding(.bottom, 10)
                Button("Move to FLUX") { choose(true) }
                Button("Copy to FLUX") { choose(false) }
                Button("Cancel", role: .cancel) { choose(nil) }
            }
            .buttonStyle(ImportRowStyle())
            .padding(.bottom, 6)
            .frame(maxWidth: 320)
            .background(Color(white: 18 / 255.0).opacity(0.96))
            .padding(.horizontal, 24)
            .accessibilityAction(.escape) { choose(nil) }
        }
    }

    private struct ImportRowStyle: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .font(.system(size: 15))
                .foregroundStyle(Color(white: configuration.isPressed ? 1 : 0.8))
                .padding(.horizontal, 18)
                .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
                .contentShape(Rectangle())
                .background(configuration.isPressed ? Color(white: 29 / 255.0) : Color.clear)
                .animation(.linear(duration: 0.12), value: configuration.isPressed)
        }
    }
}
