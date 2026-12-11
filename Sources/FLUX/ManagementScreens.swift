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
        Form {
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
        .navigationTitle("Settings")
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
            guard let url = server.categories.first?.url else { continue }
            let start = Date()
            do {
                _ = try await Catalog.request(URLRequest(url: url, timeoutInterval: 8))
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
    var body: some View {
        List {
            SearchResultsView(query: query, server: server, play: play, actions: actions)
        }
        .navigationTitle(query)
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct SearchResultsView: View {
    let query: String
    let server: MediaServer
    let play: (MediaItem) -> Void
    let actions: (MediaItem) -> AnyView
    @State private var items: [MediaItem] = []
    @State private var loading = true
    @State private var message: String?

    var body: some View {
        Section {
            if loading { ProgressView("Searching " + server.rawValue) }
            if let message {
                Text(message).foregroundStyle(.secondary)
                Button("Retry") { Task { await search() } }
            }
            if !loading && items.isEmpty && message == nil { Text("No matching titles") }
            ForEach(items) { MediaRow(item: $0, play: play, actions: actions) }
        }
        .task(id: query + server.rawValue) {
            // Match desktop behavior: wait briefly for the user to finish typing,
            // then run one cancellable search for the complete query.
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            await search()
        }
    }

    private func search() async {
        loading = true
        message = nil
        items = []
        defer { if !Task.isCancelled { loading = false } }
        do {
            let results = try await Catalog.search(query, server: server, category: nil)
            try Task.checkCancellation()
            items = results
        } catch CatalogSearchError.partial(let results, let count) {
            guard !Task.isCancelled else { return }
            items = results
            message = "\(count) categories could not be reached. Results from available categories are shown."
        } catch {
            if !Task.isCancelled { message = error.localizedDescription }
        }
    }
}
