import SwiftUI

struct DownloadsScreen: View {
    @ObservedObject var offline: OfflineLibrary
    let showInLibrary: (UUID) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    var body: some View {
        ManagedFilesList(offline: offline, completedOnly: false, query: query, libraryTarget: .constant(nil), reveal: { id in
            showInLibrary(id)
            dismiss()
        })
            .navigationTitle("Downloads")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.visible, for: .navigationBar)
            .searchable(text: $query, prompt: "Search downloads")
    }
}

struct SettingsScreen: View {
    @ObservedObject var offline: OfflineLibrary
    @AppStorage("activeServer") private var serverName = MediaServer.dhaka.rawValue
    @AppStorage("cellularDownloads") private var cellular = false
    @AppStorage("viewingCache") private var cache = false
    @AppStorage("preferDialogue") private var preferDialogue = true
    @AppStorage("iccSession") private var iccSession = ""
    @AppStorage("autoplayNext") private var autoplay = true
    @State private var clearHistory = false
    @State private var clearCache = false
    @State private var diagnostics: [String: String] = [:]
    @State private var testing = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Settings").font(.title2.bold()).foregroundStyle(.primary)
                Spacer()
            }
            .frame(height: 36)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        List {
            Section("Media Sources") {
                Picker("Preferred server", selection: $serverName) {
                    ForEach(MediaServer.allCases) { Text($0.rawValue).tag($0.rawValue) }
                }
                SecureField("ICC session token, if required", text: $iccSession)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                Button(testing ? "Testing connections…" : "Test connections") {
                    Task { await testConnections() }
                }.disabled(testing)
                ForEach(MediaServer.allCases) { server in
                    if let result = diagnostics[server.rawValue] {
                        LabeledContent(server.rawValue, value: result)
                    }
                }
                Text("Connect to a network that can reach your BDIX media servers.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Section("Playback") {
                Toggle("Autoplay next episode", isOn: $autoplay)
                Toggle("Prefer English dialogue subtitles", isOn: $preferDialogue)
                Toggle("Cache videos while watching", isOn: $cache)
                Text("Viewing cache downloads a copy of the video and uses up to 10 GB. Older cached videos are removed as space is needed.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Section("Storage") {
                Toggle("Use cellular data for new downloads", isOn: $cellular)
                LabeledContent("Downloaded media", value: ByteCountFormatter.string(fromByteCount: offline.storageBytes, countStyle: .file))
                Button("Clear viewing cache", role: .destructive) { clearCache = true }
                Text("Import videos from Files in Library. Downloaded videos are available in the FLUX folder in Files.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Section("History") {
                Button("Clear watch history", role: .destructive) { clearHistory = true }
            }
            Section("About") {
                LabeledContent("FLUX", value: "iPhone")
                Text("Playback powered by VideoLAN VLCKit")
                Text("Install app updates through your distribution channel.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .listStyle(.plain)
        }
        .toolbar(.hidden, for: .navigationBar)
        .confirmationDialog("Clear watch history and saved positions?", isPresented: $clearHistory, titleVisibility: .visible) {
            Button("Clear History", role: .destructive) {
                UserDefaults.standard.removeObject(forKey: "recentMedia")
                UserDefaults.standard.removeObject(forKey: "playbackPositions")
                UserDefaults.standard.removeObject(forKey: "lastStreamAddress")
            }
        }
        .confirmationDialog("Delete cached videos?", isPresented: $clearCache, titleVisibility: .visible) {
            Button("Clear Cache", role: .destructive) { offline.clearCache() }
        }
    }

    private func testConnections() async {
        testing = true
        defer { testing = false }
        for server in MediaServer.allCases {
            // Probe ICC via login.php (matching FLUX desktop) so it responds quickly instead of hanging.
            let probeURL: URL? = server == .icc
                ? URL(string: "http://10.16.100.244/login.php")
                : server.categories.first?.url
            guard let url = probeURL else { continue }
            let start = Date()
            do {
                _ = try await Catalog.request(URLRequest(url: url, timeoutInterval: 4))
                diagnostics[server.rawValue] = "\(Int(Date().timeIntervalSince(start) * 1000)) ms"
            } catch { diagnostics[server.rawValue] = "Unavailable" }
        }
    }
}

struct SearchScreen: View {
    let query: String
    let server: MediaServer
    let play: (MediaItem) -> Void
    let actions: (MediaItem) -> AnyView
    @StateObject private var store = SearchStore()
    @State private var selectedFolder: MediaItem?
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                SearchResultsView(query: query, server: server, store: store, play: play, actions: actions,
                                  openFolder: { selectedFolder = $0 })
            }.padding(.horizontal, 16)
        }
        .navigationDestination(isPresented: Binding(get: { selectedFolder != nil }, set: { if !$0 { selectedFolder = nil } })) {
            if let selectedFolder {
                CatalogFolder(item: selectedFolder, play: play, actions: actions)
            }
        }
        .navigationTitle(query)
        .navigationBarTitleDisplayMode(.inline)
    }
}

@MainActor final class SearchStore: ObservableObject {
    @Published var items: [MediaItem] = []
    @Published var loading = false
    @Published var message: String?
    private var activeKey = ""
    private var task: Task<Void, Never>?

    func search(query: String, server: MediaServer, retry: Bool = false) {
        let key = server.rawValue + "\u{1f}" + query
        guard retry || key != activeKey else { return }
        activeKey = key
        task?.cancel()
        task = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled, let self else { return }
            self.loading = true
            self.message = nil
            do {
                let found = try await Catalog.search(query, server: server, category: nil)
                guard !Task.isCancelled else { return }
                self.items = found
            } catch CatalogSearchError.partial(let found, let count) {
                guard !Task.isCancelled else { return }
                self.items = found
                self.message = "\(count) categories could not be reached. Results from available categories are shown."
            } catch {
                if !Task.isCancelled { self.message = error.localizedDescription }
            }
            if !Task.isCancelled { self.loading = false }
        }
    }
}

struct SearchResultsView: View {
    let query: String
    let server: MediaServer
    @ObservedObject var store: SearchStore
    let play: (MediaItem) -> Void
    let actions: (MediaItem) -> AnyView
    let openFolder: (MediaItem) -> Void
    var body: some View {
        Group {
            if store.loading { ProgressView("Searching " + server.rawValue) }
            if let message = store.message {
                Text(message).foregroundStyle(.secondary)
                Button("Retry") { store.search(query: query, server: server, retry: true) }
            }
            if !store.loading && store.items.isEmpty && store.message == nil { Text("No matching titles") }
            if server == .dhaka {
                DhakaSearchCards(items: store.items, play: play, actions: actions, openFolder: openFolder)
            } else {
                ForEach(store.items) { item in
                    MediaRow(item: item, play: play, actions: actions, openFolder: openFolder, showPoster: true)
                }
            }
        }
        .task(id: query + server.rawValue) {
            store.search(query: query, server: server)
        }
    }
}

private struct DhakaSearchCards: View {
    let items: [MediaItem]
    let play: (MediaItem) -> Void
    let actions: (MediaItem) -> AnyView
    let openFolder: (MediaItem) -> Void
    private var folders: [MediaItem] { items.filter { $0.kind != .video } }
    private var videos: [MediaItem] { items.filter { $0.kind == .video } }

    var body: some View {
        Group {
        if !folders.isEmpty {
            Section {
                cardRows(folders, folder: true)
            } header: { Label("Folders & Series", systemImage: "folder") }
        }
        if !videos.isEmpty {
            Section {
                cardRows(videos, folder: false)
            } header: { Label("Movies & Episodes", systemImage: "play.rectangle") }
        }
        }
    }

    private func cardRows(_ entries: [MediaItem], folder: Bool) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14, alignment: .top), count: 2), spacing: 14) {
            ForEach(entries) { item in
                Button {
                    if folder { openFolder(item) } else { play(item) }
                } label: {
                    SearchCard(item: item, folder: folder)
                        .contentShape(.interaction, Rectangle())
                        .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity)
                .contextMenu {
                    actions(item)
                } preview: {
                    SearchCard(item: item, folder: folder)
                        .frame(width: 220)
                        .padding(12)
                        .background(Color(white: 0.08))
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                }
            }
        }
    }
}

private struct SearchCard: View {
    let item: MediaItem
    let folder: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            PosterArtwork(item: item)
                .aspectRatio(2.0 / 3.0, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 10))
            Text(item.title).font(.subheadline.weight(.semibold)).lineLimit(3, reservesSpace: true)
            Text(item.detail ?? (folder ? "Folder" : item.url.pathExtension.uppercased()))
                .font(.caption).foregroundStyle(.secondary).lineLimit(1, reservesSpace: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
