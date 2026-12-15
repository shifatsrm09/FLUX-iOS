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
    @State private var diagnostics: [MediaServer: String] = [:]
    @State private var tests: [MediaServer: Task<Void, Never>] = [:]

    var body: some View {
        Form {
            Section("Browse and search") {
                Picker("Media server", selection: $serverName) {
                    ForEach(MediaServer.allCases) { Text($0.rawValue).tag($0.rawValue) }
                }
                .pickerStyle(.inline)
            }
            Section {
                Button("Test connections") {
                    for server in MediaServer.allCases { testConnection(server) }
                }
                .disabled(!tests.isEmpty)
                ForEach(MediaServer.allCases) { server in
                    HStack {
                        Text(server.rawValue)
                        Spacer()
                        if tests[server] != nil {
                            LoadingIndicator(label: "Testing \(server.rawValue)", size: 20)
                        } else {
                            if let result = diagnostics[server] {
                                Text(result).foregroundStyle(.secondary).monospacedDigit()
                            }
                            Button("Test") { testConnection(server) }
                                .buttonStyle(.borderless)
                                .accessibilityLabel("Test \(server.rawValue)")
                        }
                    }
                }
            } footer: {
                Text("Server availability depends on your BDIX connection.")
            }
        }
        .navigationTitle("Media Servers")
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear {
            for task in tests.values { task.cancel() }
            tests.removeAll()
        }
    }

    private func testConnection(_ server: MediaServer) {
        guard tests[server] == nil else { return }
        tests[server] = Task { @MainActor in
            let result = await Self.probe(server)
            guard !Task.isCancelled else { return }
            diagnostics[server] = result
            tests[server] = nil
        }
    }

    private nonisolated static func probe(_ server: MediaServer) async -> String {
        // ICC's login page is the lightweight reachability check used on desktop.
        let endpoint = server == .icc ? URL(string: "http://10.16.100.244/login.php") : server.categories.first?.url
        guard let endpoint else { return "Unavailable" }
        let start = ProcessInfo.processInfo.systemUptime
        do {
            let request = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 4)
            _ = try await Catalog.request(request)
            let elapsed = ProcessInfo.processInfo.systemUptime - start
            return "\(Int(elapsed * 1000)) ms"
        } catch { return "Unavailable" }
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
            CatalogCards(items: page.items, play: play, actions: actions, openFolder: openFolder)
        }
    }
}

struct CatalogCards: View {
    let items: [MediaItem]
    let play: (MediaItem) -> Void
    let actions: (MediaItem) -> AnyView
    let openFolder: ((MediaItem) -> Void)?
    var useMediaTitle = false

    var body: some View {
        let folders = items.filter { $0.kind != .video }
        let videos = items.filter { $0.kind == .video }
        if !folders.isEmpty {
            Section {
                cardRows(folders)
            } header: { Label("Folders & Series", systemImage: "folder") }
        }
        if !videos.isEmpty {
            Section {
                cardRows(videos)
            } header: { Label("Movies & Episodes", systemImage: "play.rectangle") }
        }
    }

    private func cardRows(_ entries: [MediaItem]) -> some View {
        LazyVGrid(columns: PosterGrid.columns, spacing: 14) {
            ForEach(entries) { item in
                let folder = item.kind != .video
                Group {
                    if !folder {
                        Button { play(item) } label: { PosterCard(item: item, flexible: true, useMediaTitle: useMediaTitle) }
                    } else if let openFolder {
                        Button { openFolder(item) } label: { PosterCard(item: item, flexible: true, useMediaTitle: useMediaTitle) }
                    } else {
                        NavigationLink {
                            CatalogFolder(item: item, play: play, actions: actions, useMediaTitle: useMediaTitle)
                        } label: { PosterCard(item: item, flexible: true, useMediaTitle: useMediaTitle) }
                    }
                }
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity)
                .contentShape(.interaction, Rectangle())
                .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: 10))
                .contextMenu {
                    actions(item)
                } preview: {
                    PosterCard(item: item, flexible: true, useMediaTitle: useMediaTitle)
                        .frame(width: 200)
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
            Group {
                if compact { MediaTitle(item: item) }
                else { Text(item.title) }
            }
                .font((compact ? Font.caption : .subheadline).weight(.semibold))
                .lineLimit(compact ? 2 : 3, reservesSpace: true)
            Text(caption ?? item.detail ?? (folder ? "Folder" : item.url.pathExtension.uppercased()))
                .font(compact ? .caption2 : .caption).foregroundStyle(.secondary).lineLimit(1, reservesSpace: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
