import SwiftUI
import UniformTypeIdentifiers

struct HomeView: View {
    @AppStorage("bookmarkedMedia") private var bookmarkData = Data()
    @AppStorage("recentMedia") private var recentData = Data()
    @AppStorage("lastStreamAddress") private var lastAddress = ""
    @AppStorage("activeServer") private var serverName = MediaServer.dhaka.rawValue
    @State private var importing = false
    @State private var libraryQuery = ""
    @State private var stream: MediaItem?
    @State private var openingLink = false
    @State private var address = ""
    @State private var query = ""
    @State private var error: String?
    @StateObject private var offline = OfflineLibrary.shared
    @StateObject private var searchStore = SearchStore()

    private var server: MediaServer { MediaServer(rawValue: serverName) ?? .dhaka }
    private var bookmarks: [MediaItem] { decode(bookmarkData) }
    private var recent: [MediaItem] { decode(recentData) }
    private var continueWatching: [MediaItem] { recent.filter { $0.kind == .video } }

    var body: some View {
        TabView {
            NavigationStack {
                List {
                    SearchServerPicker(serverName: $serverName, hasQuery: !query.isEmpty)
                    if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        if !continueWatching.isEmpty {
                            Section("Continue Watching") {
                                ScrollView(.horizontal, showsIndicators: false) {
                                    LazyHStack(alignment: .top, spacing: 12) {
                                        ForEach(continueWatching) { item in
                                            Button { play(item) } label: {
                                                PosterCard(item: item)
                                            }
                                            .buttonStyle(.plain)
                                            .contextMenu { actions(item) }
                                        }
                                    }
                                    .padding(.vertical, 4)
                                }
                                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                                .listRowBackground(Color.clear)
                                .listRowSeparator(.hidden)
                            }
                        }
                        if !Catalog.picks(for: server).isEmpty {
                            Section("Top Picks") {
                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(alignment: .top, spacing: 12) {
                                        ForEach(Catalog.picks(for: server)) { item in
                                            Group {
                                                if item.kind == .video {
                                                    Button { play(item) } label: { PosterCard(item: item) }
                                                } else {
                                                    NavigationLink { CatalogFolder(item: item, play: play, actions: actions) } label: { PosterCard(item: item) }
                                                }
                                            }
                                            .buttonStyle(.plain)
                                            .contextMenu { actions(item) }
                                        }
                                    }
                                }
                                .listRowInsets(EdgeInsets())
                                .listRowBackground(Color.clear)
                            }
                        }
                        categories(server.rawValue, server.categories, kind: server.kind)
                    } else {
                        SearchResultsView(query: query, server: server, store: searchStore, play: play, actions: actions)
                    }
                }
                .navigationTitle("FLUX")
                .searchable(text: $query, prompt: "Search movies and shows")
                .navigationDestination(for: MediaItem.self) { item in
                    CatalogFolder(item: item, play: play, actions: actions)
                }
                .toolbar {
                    ToolbarItem(placement: .primaryAction) {
                        Button {
                            address = lastAddress
                            openingLink = true
                        } label: {
                            Label("Open Link", systemImage: "link")
                        }
                    }
                }
            }
            .tabItem { Label("Browse", systemImage: "rectangle.grid.2x2") }

            NavigationStack {
                List { rows(bookmarks) }
                    .overlay {
                        if bookmarks.isEmpty { Text("No bookmarks yet").foregroundStyle(.secondary) }
                    }
                    .navigationTitle("Bookmarks")
            }
            .tabItem { Label("Bookmarks", systemImage: "bookmark") }

            NavigationStack {
                List {
                    Section {
                        NavigationLink("Downloads") { DownloadsScreen(offline: offline) }
                    }
                    Section("On This iPhone") {
                        if offline.items.isEmpty { Text("No offline videos yet").foregroundStyle(.secondary) }
                        ForEach(offline.items.filter { libraryQuery.isEmpty || $0.title.localizedCaseInsensitiveContains(libraryQuery) }) { item in
                            Button { play(item) } label: { Label(item.title, systemImage: "play.rectangle") }
                                .swipeActions {
                                    Button("Delete", role: .destructive) { offline.delete(item) }
                                }
                        }
                    }
                }
                .navigationTitle("Library")
                .searchable(text: $libraryQuery, prompt: "Search downloaded videos")
                .toolbar {
                    Button { importing = true } label: { Label("Import", systemImage: "plus") }
                }
            }
            .tabItem { Label("Library", systemImage: "film.stack") }
            NavigationStack { SettingsScreen(offline: offline) }
                .tabItem { Label("Settings", systemImage: "gearshape") }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.movie, .video, .data], allowsMultipleSelection: true) { result in
            do { offline.importFiles(try result.get()) }
            catch { self.error = error.localizedDescription }
        }
        .fullScreenCover(item: $stream) { PlayerScreen(item: $0) }
        .alert("Open Link", isPresented: $openingLink) {
            TextField("https://server/video.mkv", text: $address)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("Play") { openLink() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Enter a direct video URL.")
        }
        .alert("FLUX", isPresented: Binding(
            get: { error != nil || offline.error != nil },
            set: { if !$0 { error = nil; offline.error = nil } }
        )) {
            Button("OK", role: .cancel) { error = nil; offline.error = nil }
        } message: {
            Text(error ?? offline.error ?? "")
        }
    }

    private static let circleEndpoint = URL(string: "http://new.circleftp.net:5000/api/posts")!

    private var circleSearch: MediaItem {
        var components = URLComponents(url: Self.circleEndpoint, resolvingAgainstBaseURL: false) ?? URLComponents()
        components.queryItems = [URLQueryItem(name: "searchTerm", value: query)]
        return MediaItem(title: "Circle FTP Results", url: components.url ?? Self.circleEndpoint,
                         kind: .circleCategory)
    }

    private func categories(_ title: String, _ categories: [Catalog.Category], kind: MediaItem.Kind) -> some View {
        Section(title) {
            rows(categories.map { MediaItem(title: $0.name, url: $0.url, kind: kind, detail: $0.group) })
        }
    }

    private func rows(_ items: [MediaItem]) -> some View {
        ForEach(items) { item in
            MediaRow(item: item, play: play, actions: actions)
        }
    }

    private func actions(_ item: MediaItem) -> AnyView {
        let saved = bookmarks.contains { $0.id == item.id }
        return AnyView(Group {
            Button {
                var updated = bookmarks.filter { $0.id != item.id }
                if !saved { updated.insert(item, at: 0) }
                bookmarkData = encode(updated)
            } label: {
                Label(saved ? "Remove Bookmark" : "Bookmark", systemImage: saved ? "bookmark.slash" : "bookmark")
            }
            if item.kind == .video && item.url.pathExtension.lowercased() != "m3u8" {
                Button {
                    offline.download(item)
                } label: {
                    Label("Download", systemImage: "arrow.down.circle")
                }

            }
            if item.kind != .video {
                Button("Download Folder") { Task { await offline.downloadFolder(item) } }
                    .disabled(offline.collecting)
            }
            ShareLink(item: item.url)
        })
    }

    private func openLink() {
        guard let url = MediaItem.webURL(address) else {
            error = "Enter a complete HTTP or HTTPS URL without embedded credentials."
            return
        }
        lastAddress = url.absoluteString
        play(MediaItem(title: url.lastPathComponent.isEmpty ? "Stream" : url.lastPathComponent, url: url))
    }

    private func play(_ item: MediaItem) {
        if !item.url.isFileURL {
            let updated = [item] + recent.filter { $0.id != item.id }
            recentData = encode(Array(updated.prefix(30)))
        }
        stream = offline.cachedItem(item)
        if UserDefaults.standard.bool(forKey: "viewingCache") { offline.download(item, cached: true) }
    }

    private func decode(_ data: Data) -> [MediaItem] {
        (try? JSONDecoder().decode([MediaItem].self, from: data)) ?? []
    }

    private func encode(_ items: [MediaItem]) -> Data {
        (try? JSONEncoder().encode(items)) ?? Data()
    }
}

private struct SearchServerPicker: View {
    @Environment(\.isSearching) private var isSearching
    @Binding var serverName: String
    let hasQuery: Bool

    var body: some View {
        if isSearching || hasQuery {
            Picker("Media server", selection: $serverName) {
                ForEach(MediaServer.allCases) { Text($0.rawValue).tag($0.rawValue) }
            }
        }
    }
}

private struct PosterCard: View {
    let item: MediaItem

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            AsyncImage(url: item.poster) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                Rectangle().fill(.thinMaterial)
                    .overlay(Image(systemName: "film").font(.title))
            }
            .frame(width: 116, height: 174)
            .clipped()
            .clipShape(RoundedRectangle(cornerRadius: 10))
            Text(item.title).font(.caption.weight(.semibold)).lineLimit(2)
        }
        .frame(width: 116, alignment: .leading)
    }
}

struct MediaRow: View {
    let item: MediaItem
    let play: (MediaItem) -> Void
    let actions: (MediaItem) -> AnyView

    var body: some View {
        Group {
            if item.kind == .video {
                Button { play(item) } label: { label }
            } else {
                NavigationLink {
                    CatalogFolder(item: item, play: play, actions: actions)
                } label: { label }
            }
        }
        .foregroundStyle(.primary)
        .contextMenu { actions(item) }
    }

    private var label: some View {
        Label {
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title)
                if let detail = item.detail, detail != item.title {
                    Text(detail).font(.caption).foregroundStyle(.secondary)
                }
            }
        } icon: {
            Image(systemName: item.kind == .video ? "play.rectangle" : "folder")
                .foregroundStyle(Color.accentColor)
        }
    }
}

struct CatalogFolder: View {
    let item: MediaItem
    let play: (MediaItem) -> Void
    let actions: (MediaItem) -> AnyView
    @State private var items: [MediaItem]?
    @State private var error = false
    @State private var query = ""

    var body: some View {
        Group {
            if error {
                VStack(spacing: 12) {
                    Text("Couldn’t load this listing. Check your connection to the media server.")
                        .multilineTextAlignment(.center)
                    Button("Retry") { Task { await load() } }
                }
                .padding()
            } else if let items {
                List {
                    let matches = query.isEmpty ? items : items.filter { $0.title.localizedCaseInsensitiveContains(query) }
                    if matches.isEmpty {
                        Text(query.isEmpty ? "No videos or folders found" : "No matching videos or folders")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(matches) { row in
                        MediaRow(item: row, play: { selected in
                            var selected = selected
                            selected.episodes = items.filter { $0.kind == .video }.map {
                                MediaItem.EpisodeReference(title: $0.title, url: $0.url, season: $0.detail)
                            }
                            play(selected)
                        }, actions: actions)
                    }
                }
                .searchable(text: $query, prompt: "Filter this listing")
                .refreshable { await load() }
            } else {
                ProgressView("Loading")
            }
        }
        .navigationTitle(item.title)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: item.url) { if items == nil { await load() } }
    }

    private func load() async {
        error = false
        do {
            items = try await Catalog.listing(item)
        } catch {
            if !Task.isCancelled { self.error = true }
        }
    }
}
