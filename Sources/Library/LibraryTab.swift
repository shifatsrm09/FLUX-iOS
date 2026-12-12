import SwiftUI

struct LibraryTab: View {
    @ObservedObject var offline: OfflineLibrary
    let selectedTab: Int
    @Binding var importing: Bool
    let presentLink: () -> Void
    let play: (MediaItem) -> Void
    @State private var libraryQuery = ""
    @State private var libraryTarget: UUID?
    @Environment(\.scenePhase) private var libraryPhase

    var body: some View {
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
                                if offline.activeDownloadCount > 0 {
                                    Text(offline.activeDownloadCount > 99 ? "99+" : "\(offline.activeDownloadCount)")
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
                    .accessibilityValue(offline.activeDownloadCount == 0 ? "No active downloads" : "\(offline.activeDownloadCount) downloading")
                    Button { importing = true } label: {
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
