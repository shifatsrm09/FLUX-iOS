import SwiftUI

struct DownloadsScreen: View {
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject var offline: OfflineLibrary
    let showInLibrary: (UUID) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    var body: some View {
        ManagedFilesList(offline: offline, completedOnly: false, query: query, libraryTarget: .constant(nil), reveal: { id in
            showInLibrary(id)
            dismiss()
        })
            .onAppear { offline.reloadLibrary() }
            .onChange(of: scenePhase) { phase in
                if phase == .active { offline.reloadLibrary() }
            }
            .navigationTitle("Downloads")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.visible, for: .navigationBar)
            .searchable(text: $query, prompt: "Search downloads")
    }
}

struct ServerSettings: View {
    @AppStorage("activeServer") private var serverName = MediaServer.dhaka.rawValue
    @AppStorage("iccSession") private var iccSession = ""
    @State private var diagnostics: [String: String] = [:]
    @State private var testing = false

    var body: some View {
        Form {
            Section("Browse and search") {
                Picker("Media server", selection: $serverName) {
                    ForEach(MediaServer.allCases) { Text($0.rawValue).tag($0.rawValue) }
                }
                .pickerStyle(.inline)
            }
            Section("ICC FTP") {
                SecureField("Session token (optional)", text: $iccSession)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
            }
            Section {
                Button {
                    diagnostics.removeAll()
                    testing = true
                    Task { await testConnections() }
                } label: {
                    HStack {
                        Text(testing ? "Testing connections…" : "Test connections")
                        Spacer()
                        if testing { ProgressView() }
                    }
                }.disabled(testing)
                ForEach(MediaServer.allCases) { server in
                    if let result = diagnostics[server.rawValue] {
                        LabeledContent(server.rawValue, value: result)
                    }
                }
            } footer: {
                Text("Server availability depends on your BDIX connection.")
            }
        }
        .navigationTitle("Media Servers")
        .navigationBarTitleDisplayMode(.inline)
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

struct SearchRequest: Equatable {
    let query: String
    let server: MediaServer
}

@MainActor final class SearchStore: ObservableObject {
    struct ResultPage {
        let request: SearchRequest
        let items: [MediaItem]
        var message: String? = nil
    }

    @Published private var page: ResultPage?
    private var activeRequest: SearchRequest?
    private var task: Task<Void, Never>?

    // SwiftUI may render the new selection before the search task starts.
    func results(for request: SearchRequest) -> ResultPage? {
        page?.request == request ? page : nil
    }

    func search(_ request: SearchRequest?, retry: Bool = false) {
        guard retry || request != activeRequest else { return }
        task?.cancel()
        activeRequest = request
        page = nil
        guard let request else { return }
        task = Task { [weak self] in
            let result: ResultPage
            do {
                if !retry { try await Task.sleep(for: .milliseconds(request.query.count < 4 ? 550 : 300)) }
                let found = try await Catalog.search(request.query, server: request.server, category: nil)
                result = ResultPage(request: request, items: found)
            } catch CatalogSearchError.partial(let found, let count) {
                result = ResultPage(request: request, items: found,
                                    message: "\(count) categories could not be reached. Results from available categories are shown.")
            } catch {
                result = ResultPage(request: request, items: [], message: error.localizedDescription)
            }
            guard !Task.isCancelled, let self, self.activeRequest == request else { return }
            self.page = result
        }
    }
}

struct SearchResultsView: View {
    let request: SearchRequest
    @ObservedObject var store: SearchStore
    let play: (MediaItem) -> Void
    let actions: (MediaItem) -> AnyView
    let openFolder: (MediaItem) -> Void

    var body: some View {
        if let page = store.results(for: request) {
            if let message = page.message {
                Text(message).foregroundStyle(.secondary)
                Button("Retry") { store.search(request, retry: true) }
            } else if page.items.isEmpty {
                Text("No matching titles")
            }
            if request.server == .dhaka {
                DhakaSearchCards(items: page.items, play: play, actions: actions, openFolder: openFolder)
            } else {
                ForEach(page.items) { item in
                    MediaRow(item: item, play: play, actions: actions, openFolder: openFolder, showPoster: true)
                }
            }
        } else {
            ProgressView("Searching " + request.server.rawValue)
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

struct SearchCard: View {
    let item: MediaItem
    let folder: Bool
    var compact = false
    var caption: String? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            PosterArtwork(item: item)
                .aspectRatio(2.0 / 3.0, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 10))
            Text(compact ? item.title.withoutMediaExtension : item.title)
                .font((compact ? Font.caption : .subheadline).weight(.semibold))
                .lineLimit(compact ? 2 : 3, reservesSpace: true)
            Text(caption ?? item.detail ?? (folder ? "Folder" : item.url.pathExtension.uppercased()))
                .font(compact ? .caption2 : .caption).foregroundStyle(.secondary).lineLimit(1, reservesSpace: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
