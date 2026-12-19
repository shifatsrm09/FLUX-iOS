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
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    if scenePhase == .active && offline.records.contains(where: { $0.status == "Downloading" }) {
                        DownloadSpeedLabel(offline: offline)
                    }
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.visible, for: .navigationBar)
            .searchable(text: $query, prompt: "Search downloads")
    }
}

private struct DownloadSpeedLabel: View {
    let offline: OfflineLibrary
    @State private var speed: Double?

    var body: some View {
        Text(speed.map { String(format: "%.2f MB/s", $0) } ?? "— MB/s")
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
            .accessibilityLabel("Average download speed")
            .accessibilityValue(speed.map { String(format: "%.2f megabytes per second", $0) } ?? "Measuring")
            .task {
                var meter = DownloadSpeedMeter()
                var active = Set<UUID>()
                while !Task.isCancelled {
                    var totals: [UUID: Int64] = [:]
                    for record in offline.records where record.status == "Downloading" || active.contains(record.id) {
                        totals[record.id] = offline.transferBytes(record).received
                        if record.status == "Downloading" { active.insert(record.id) }
                        else { active.remove(record.id) }
                    }
                    speed = meter.sample(totals, at: ProcessInfo.processInfo.systemUptime)
                    do { try await Task.sleep(for: .seconds(1)) } catch { return }
                }
            }
    }
}

struct ServerSettings: View {
    @AppStorage("activeServer") private var serverName = MediaServer.dhaka.rawValue
    @EnvironmentObject private var connections: ServerConnections
    @AppStorage("showBDIXWarning") private var showWarning = true

    var body: some View {
        Form {
            Section {
                Toggle("Show BDIX warning", isOn: $showWarning)
            } footer: {
                Text("Show a message at launch if none of the media servers can be reached.")
            }
            Section("Browse and search") {
                Picker("Media server", selection: $serverName) {
                    ForEach(MediaServer.allCases) { Text($0.rawValue).tag($0.rawValue) }
                }
                .pickerStyle(.inline)
            }
            Section {
                Button("Test connections") {
                    connections.checkAll()
                }
                .disabled(!connections.testing.isEmpty)
                ForEach(MediaServer.allCases) { server in
                    HStack {
                        Text(server.rawValue)
                        Spacer()
                        if connections.testing.contains(server) {
                            LoadingIndicator(label: "Testing \(server.rawValue)", size: 20)
                        } else {
                            if let result = connections.results[server]?.label {
                                Text(result).foregroundStyle(.secondary).monospacedDigit()
                            }
                            Button("Test") { connections.check(server) }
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
