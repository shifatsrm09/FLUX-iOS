import SwiftUI

struct DownloadsScreen: View {
    @ObservedObject var offline: OfflineLibrary

    var body: some View {
        List {
            if offline.collecting {
                ProgressView("Finding videos in folder")
                Button("Stop finding videos") { offline.stopFolderCollection() }
            }
            if offline.records.isEmpty { Text("Downloads will appear here.") }
            ForEach(offline.records) { record in
                VStack(alignment: .leading, spacing: 10) {
                    Text(record.item.title).font(.headline)
                    HStack {
                        Text(record.status)
                        Spacer()
                        Text(ByteCountFormatter.string(fromByteCount: record.received, countStyle: .file))
                    }
                    .font(.caption).foregroundStyle(.secondary)
                    if record.status == "Downloading" {
                        if record.expected > 0 {
                            ProgressView(value: Double(record.received), total: Double(record.expected))
                        } else { ProgressView() }
                        Button("Pause") { offline.pause(record.id) }
                    } else if record.status == "Paused" || record.status == "Failed" {
                        Button(record.resumeData == nil ? "Restart" : "Resume") { offline.resume(record.id) }
                    }
                }
                .padding(.vertical, 6)
                .swipeActions {
                    Button("Delete", role: .destructive) { offline.remove(record.id) }
                }
            }
        }
        .navigationTitle("Downloads")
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
    var body: some View {
        List {
            SearchResultsView(query: query, server: server, store: store, play: play, actions: actions)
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
    var body: some View {
        Group {
            if store.loading { ProgressView("Searching " + server.rawValue) }
            if let message = store.message {
                Text(message).foregroundStyle(.secondary)
                Button("Retry") { store.search(query: query, server: server, retry: true) }
            }
            if !store.loading && store.items.isEmpty && store.message == nil { Text("No matching titles") }
            if server == .dhaka {
                DhakaSearchCards(items: store.items, play: play, actions: actions)
            } else {
                ForEach(store.items) { MediaRow(item: $0, play: play, actions: actions) }
            }
        }
        .task(id: query + server.rawValue) {
            store.search(query: query, server: server)
        }
    }
}

private struct DhakaSearchCards: View {
    @State private var selectedFolder: MediaItem?
    let items: [MediaItem]
    let play: (MediaItem) -> Void
    let actions: (MediaItem) -> AnyView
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
        .navigationDestination(isPresented: Binding(get: { selectedFolder != nil }, set: { if !$0 { selectedFolder = nil } })) {
            if let selectedFolder {
                CatalogFolder(item: selectedFolder, play: play, actions: actions).id(selectedFolder.url)
            }
        }
    }

    private func cardRows(_ entries: [MediaItem], folder: Bool) -> some View {
        // Let List measure and recycle individual rows, rather than one enormous
        // self-sizing cell containing a lazy grid.
        ForEach(Array(stride(from: 0, to: entries.count, by: 2)), id: \.self) { index in
            HStack(alignment: .top, spacing: 14) {
                ForEach(entries[index..<min(index + 2, entries.count)]) { item in
                    Button {
                        if folder { selectedFolder = item } else { play(item) }
                    } label: { SearchCard(item: item, folder: folder) }
                    .buttonStyle(.plain)
                    .contextMenu { actions(item) }
                    .frame(maxWidth: .infinity)
                }
                if index + 1 == entries.count {
                    Color.clear.frame(maxWidth: .infinity, maxHeight: 1)
                }
            }
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
        }
    }
}

private struct SearchCard: View {
    let item: MediaItem
    let folder: Bool
    @State private var poster: URL?
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack {
                if let poster {
                    AsyncImage(url: poster) { image in image.resizable().scaledToFill() } placeholder: { Color.gray.opacity(0.22) }
                } else {
                    Rectangle().fill(folder ? Color.gray.opacity(0.22) : Color.fluxAccent.opacity(0.22))
                    Image(systemName: folder ? "folder.fill" : "play.rectangle.fill")
                        .font(.system(size: 34)).foregroundStyle(folder ? Color.secondary : Color.fluxAccent)
                }
            }
            .frame(height: 150).clipShape(RoundedRectangle(cornerRadius: 10))
            Text(item.title).font(.subheadline.weight(.semibold)).lineLimit(3, reservesSpace: true)
            Text(item.detail ?? (folder ? "Folder" : item.url.pathExtension.uppercased()))
                .font(.caption).foregroundStyle(.secondary).lineLimit(1, reservesSpace: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: item.id) { poster = await Catalog.poster(for: item) }
    }
}
