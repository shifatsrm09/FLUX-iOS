import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct HomeView: View {
    @ObservedObject private var party = TelepartySession.shared
    @ObservedObject private var sharedPlayback = Playback.shared
    @State private var showTeleparty = false
    @State private var miniPlayerItem: MediaItem?
    @AppStorage("bookmarkedMedia") private var bookmarkData = Data()
    @AppStorage("recentMedia") private var recentData = Data()
    @AppStorage("lastStreamAddress") private var lastAddress = ""
    @AppStorage("activeServer") private var serverName = MediaServer.dhaka.rawValue
    @State private var importing = false
    @State private var libraryQuery = ""
    @State private var libraryTarget: UUID?
    @Environment(\.scenePhase) private var libraryPhase
    @State private var stream: MediaItem?
    @State private var openingLink = false
    @State private var address = ""
    @State private var query = ""
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private static let revealDuration = 0.28
    @State private var searchPull = SearchPull()
    @State private var showSearch = false
    @State private var serverRowVisible = false
    @State private var requestSearchFocus = false
    @FocusState private var searchFocused: Bool
    @State private var selectedTab = 0
    @State private var browsePath = NavigationPath()
    @State private var showAllTopPicks = false
    @AppStorage("showContinueWatching") private var showRecent = true
    @AppStorage("showTopPicks") private var showPicks = true
    @AppStorage("saveWatchHistory") private var saveHistory = true
    @State private var error: String?
    @StateObject private var offline = OfflineLibrary.shared
    @StateObject private var searchStore = SearchStore()

    private var server: MediaServer { MediaServer(rawValue: serverName) ?? .dhaka }
    private var bookmarks: [MediaItem] { decode(bookmarkData) }
    private var recent: [MediaItem] { decode(recentData) }
    private var continueWatching: [MediaItem] {
        recent.filter { item in
            item.kind == .video && (!item.url.isFileURL || offline.items.contains { $0.url == item.url })
        }
    }

    var body: some View {
        TabView(selection: Binding(
            get: { selectedTab },
            set: { newTab in
                if searchFocused { dismissSearchKeyboard(); return }
                dismissSearchKeyboard()
                if newTab == 0 {
                    resetBrowseToInitialState()
                }
                selectedTab = newTab
            }
        )) {
            NavigationStack(path: $browsePath) {
                VStack(spacing: 0) {
                    HStack {
                        Text("FLUX")
                            .font(.title2.bold())
                            .foregroundStyle(.primary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                            .onTapGesture { dismissSearchKeyboard() }
                        Button {
                            dismissSearchKeyboard()
                            showTeleparty = true
                        } label: {
                            Image(systemName: party.active || party.connecting ? "person.2.fill" : "person.2")
                                .font(.body.weight(.semibold))
                                .foregroundStyle((party.active || party.connecting) ? Color.green : Color.primary)
                                .frame(width: 36, height: 36)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Teleparty")
                        Button {
                            if showSearch {
                                hideSearch()
                                query = ""
                            } else {
                                revealSearch()
                            }
                        } label: {
                            Image(systemName: showSearch ? "xmark" : "magnifyingglass")
                                .font(.body.weight(.semibold))
                                .frame(width: 36, height: 36)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(showSearch ? "Close search" : "Search")
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .overlay {
                        if searchFocused {
                            Color.clear.contentShape(Rectangle())
                                .onTapGesture { dismissSearchKeyboard() }
                        }
                    }
                    .background {
                        Color.clear.contentShape(Rectangle())
                            .onTapGesture { dismissSearchKeyboard() }
                    }

                    VStack(spacing: 0) {
                        HStack(spacing: 8) {
                            Image(systemName: "magnifyingglass")
                                .foregroundStyle(.secondary)
                            TextField("Search movies and shows", text: $query)
                                .focused($searchFocused)
                                .task(id: requestSearchFocus) {
                                    guard requestSearchFocus else { return }
                                    // Keep keyboard resizing out of the header animation.
                                    if !reduceMotion {
                                        try? await Task.sleep(for: .seconds(Self.revealDuration))
                                    }
                                    guard !Task.isCancelled, requestSearchFocus, showSearch else { return }
                                    searchFocused = true
                                    requestSearchFocus = false
                                }
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .submitLabel(.search)
                            if !query.isEmpty {
                                Button {
                                    query = ""
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
                        .contentShape(Rectangle())
                        .onTapGesture { searchFocused = true }
                        .padding(.horizontal, 16)
                        .padding(.bottom, 6)
                        .background {
                            Color.clear.contentShape(Rectangle())
                                .onTapGesture { dismissSearchKeyboard() }
                        }

                        SearchServerPicker(serverName: $serverName) { dismissSearchKeyboard() }
                            .padding(.horizontal, 16)
                            .padding(.bottom, 12)
                            // Reserve the row's full height throughout the pull. Only
                            // fade in once the expanding header can fit the whole menu.
                            .opacity(showSearch && serverRowVisible ? 1 : 0)
                            .transaction { transaction in
                                if !showSearch { transaction.animation = nil }
                            }
                            .task(id: showSearch) {
                                guard showSearch else {
                                    serverRowVisible = false
                                    return
                                }
                                if !reduceMotion {
                                    try? await Task.sleep(for: .seconds(Self.revealDuration))
                                }
                                guard !Task.isCancelled, showSearch else { return }
                                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.12)) {
                                    serverRowVisible = true
                                }
                            }
                            .overlay {
                                if searchFocused {
                                    Color.clear.contentShape(Rectangle())
                                        .onTapGesture { dismissSearchKeyboard() }
                                }
                            }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .modifier(SearchReveal(pull: searchPull, expanded: showSearch))
                    .allowsHitTesting(showSearch)
                    .accessibilityHidden(!showSearch)

                    // A List cell lifts all its children together during a context menu.
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 12) {
                            if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                if showRecent && !continueWatching.isEmpty {
                                    Section {
                                        ScrollView(.horizontal, showsIndicators: false) {
                                            LazyHStack(alignment: .top, spacing: 12) {
                                                ForEach(continueWatching) { item in
                                                    Button { play(item) } label: {
                                                        PosterCard(item: item)
                                                    }
                                                    .buttonStyle(.plain)
                                                    .posterMenu(item: item, actions: actions)
                                                }
                                            }
                                            .padding(.horizontal, 16)
                                            .padding(.vertical, 6)
                                        }
                                    } header: {
                                        Text("Continue Watching")
                                            .font(.headline.weight(.bold))
                                            .foregroundStyle(.white)
                                            .textCase(nil)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                            .padding(.horizontal, 16)
                                            .padding(.top, 8)
                                            .padding(.bottom, 2)
                                    }
                                }
                                let picks = showPicks ? Catalog.picks(for: server) : []
                                if !picks.isEmpty {
                                    let visiblePicks = showAllTopPicks ? picks : Array(picks.prefix(6))
                                    let columns = Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: 3)
                                    Section {
                                        VStack(alignment: .leading, spacing: 10) {
                                            LazyVGrid(columns: columns, spacing: 14) {
                                                ForEach(visiblePicks) { item in
                                                    Button {
                                                        if item.kind == .video { play(item) }
                                                        else { openBrowseFolder(item) }
                                                    } label: {
                                                        PosterCard(item: item, flexible: true)
                                                    }
                                                    .buttonStyle(.plain)
                                                    .posterMenu(item: item, actions: actions)
                                                }
                                            }

                                            if picks.count > 6 {
                                                Button {
                                                    withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                                                        showAllTopPicks.toggle()
                                                    }
                                                } label: {
                                                    HStack(spacing: 4) {
                                                        Text(showAllTopPicks ? "Show Less" : "Show More")
                                                        Image(systemName: showAllTopPicks ? "chevron.up" : "chevron.down")
                                                    }
                                                    .font(.caption.weight(.semibold))
                                                    .foregroundStyle(Color.fluxAccent)
                                                    .padding(.horizontal, 12)
                                                    .padding(.vertical, 6)
                                                    .background(Color.fluxAccent.opacity(0.14), in: Capsule())
                                                }
                                                .buttonStyle(.plain)
                                            }
                                        }
                                        .padding(.horizontal, 16)
                                        .padding(.vertical, 6)
                                    } header: {
                                        Text("Top Picks")
                                            .font(.headline.weight(.bold))
                                            .foregroundStyle(.white)
                                            .textCase(nil)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                            .padding(.horizontal, 16)
                                            .padding(.top, 8)
                                            .padding(.bottom, 2)
                                    }
                                }
                                categories(server.rawValue, server.categories, kind: server.kind)
                                    .padding(.horizontal, 16)
                            } else {
                                SearchResultsView(query: query, server: server, store: searchStore, play: play, actions: actions, openFolder: openBrowseFolder)
                                    .padding(.horizontal, 16)
                            }
                            }
                        .padding(.bottom, 16)
                        .background {
                            BrowsePanObserver(
                                canReveal: !searchFocused && !requestSearchFocus,
                                preview: showSearch || reduceMotion ? nil : searchPull
                            ) { downward in
                                if downward {
                                    revealSearch()
                                } else if showSearch {
                                    hideSearch()
                                }
                            }
                        }
                        // Keep scrolling available but prevent a dismissal tap from
                        // opening a result, a menu, or a server picker underneath.
                        .allowsHitTesting(!searchFocused)
                        }
                    .scrollDismissesKeyboard(.never)
                    .contentShape(Rectangle())
                    .simultaneousGesture(TapGesture().onEnded { dismissSearchKeyboard() })
                    .animation(.easeInOut(duration: 0.2), value: serverName)
                }
                .toolbar(.hidden, for: .navigationBar)
                .navigationDestination(for: MediaItem.self) { item in
                    CatalogFolder(item: item, play: play, actions: actions, openFolder: openBrowseFolder)
                }
            }
            .tabItem { Label("Browse", systemImage: "rectangle.grid.2x2") }
            .tag(0)

            NavigationStack {
                VStack(spacing: 0) {
                    HStack {
                        Text("Bookmarks")
                            .font(.title2.bold())
                            .foregroundStyle(.primary)
                        Spacer()
                    }
                    .frame(height: 36)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)

                    List { rows(bookmarks) }
                        .listStyle(.plain)
                        .overlay {
                            if bookmarks.isEmpty { Text("No bookmarks yet").foregroundStyle(.secondary) }
                        }
                }
                .toolbar(.hidden, for: .navigationBar)
            }
            .tabItem { Label("Bookmarks", systemImage: "bookmark") }
            .tag(1)

            NavigationStack {
                VStack(spacing: 0) {
                    HStack {
                        Text("Library").font(.title2.bold()).foregroundStyle(.primary)
                        Spacer()
                        Button {
                            address = lastAddress
                            openingLink = true
                        } label: {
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
            .tabItem { Label("Library", systemImage: "film.stack") }
            .tag(2)
            NavigationStack { SettingsScreen(offline: offline) }
                .tabItem { Label("Settings", systemImage: "gearshape") }
                .tag(3)
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.movie, .video, .data], allowsMultipleSelection: true) { result in
            do { offline.importFiles(try result.get()) }
            catch { self.error = error.localizedDescription }
        }
        .fullScreenCover(item: $stream) { PlayerScreen(item: $0) }
        .overlay(alignment: .bottom) {
            if let mini = miniPlayerItem, party.active, stream == nil {
                HStack(spacing: 12) {
                    Button {
                        stream = mini
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "person.2.fill")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.green)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(mini.title.withoutMediaExtension)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.white)
                                    .lineLimit(1)
                                Text(party.status)
                                    .font(.caption)
                                    .foregroundStyle(.white.opacity(0.7))
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 4)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    Button {
                        sharedPlayback.toggle()
                    } label: {
                        Image(systemName: sharedPlayback.playing ? "pause.fill" : "play.fill")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.white)
                            .frame(width: 36, height: 36)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    Button {
                        sharedPlayback.stop()
                        miniPlayerItem = nil
                    } label: {
                        Image(systemName: "xmark")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.white.opacity(0.75))
                            .frame(width: 32, height: 32)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(.ultraThinMaterial)
                .background(Color.black.opacity(0.8))
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .padding(.horizontal, 10)
                .padding(.bottom, 56)
                .overlay {
                    if searchFocused {
                        Color.clear.contentShape(Rectangle())
                            .onTapGesture { dismissSearchKeyboard() }
                    }
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .onChange(of: party.active) { active in
            if !active && stream == nil {
                sharedPlayback.stop()
                miniPlayerItem = nil
            }
        }
        .accessibilityHidden(showTeleparty)
        .overlay {
            GeometryReader { geometry in
                let isPortrait = geometry.size.height > geometry.size.width
                ZStack(alignment: .trailing) {
                    if showTeleparty {
                        Color.black.opacity(0.45)
                            .ignoresSafeArea()
                            .onTapGesture { showTeleparty = false }
                            .accessibilityHidden(true)
                            .transition(.opacity)

                        TelepartyScreen(onClose: { showTeleparty = false })
                            .padding(.top, isPortrait ? 8 : 0)
                            .frame(width: min(380, geometry.size.width * (isPortrait ? 0.85 : 0.5)))
                            .frame(maxHeight: .infinity)
                            .background(Color(white: 0.08).ignoresSafeArea())
                            .transition(.move(edge: .trailing))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
            }
            .allowsHitTesting(showTeleparty)
            .animation(.spring(response: 0.3, dampingFraction: 0.86), value: showTeleparty)
        }
        .onReceive(party.$requestedMedia) { item in
            guard let item, stream == nil else { return }
            showTeleparty = false
            miniPlayerItem = item
            stream = item
        }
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

    private func revealSearch() {
        guard !searchFocused, !requestSearchFocus else { return }
        if showSearch {
            searchFocused = true
            return
        }
        withAnimation(reduceMotion ? nil : .easeOut(duration: Self.revealDuration)) {
            showSearch = true
            searchPull.distance = 0
        }
        requestSearchFocus = true
    }

    private func hideSearch() {
        dismissSearchKeyboard()
        withAnimation(reduceMotion ? nil : .easeOut(duration: Self.revealDuration)) {
            showSearch = false
        }
    }

    private func dismissSearchKeyboard() {
        requestSearchFocus = false
        searchFocused = false
    }

    private func openBrowseFolder(_ item: MediaItem) {
        dismissSearchKeyboard()
        browsePath.append(item)
    }

    private func categories(_ title: String, _ categories: [Catalog.Category], kind: MediaItem.Kind) -> some View {
        Section(title) {
            ForEach(categories) { category in
                let item = MediaItem(title: category.name, url: category.url, kind: kind, detail: category.group)
                MediaRow(item: item, play: play, actions: actions, openFolder: openBrowseFolder)
            }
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
            if item.kind == .video && !item.url.isFileURL && item.url.pathExtension.lowercased() != "m3u8" {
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
        if saveHistory { lastAddress = url.absoluteString }
        play(MediaItem(title: url.lastPathComponent.isEmpty ? "Stream" : url.lastPathComponent, url: url))
    }

    private func play(_ item: MediaItem) {
        if saveHistory {
            let updated = [item] + continueWatching.filter { $0.id != item.id }
            recentData = encode(Array(updated.prefix(30)))
        }
        let resolved = party.active || item.url.isFileURL ? item : offline.cachedItem(item)
        miniPlayerItem = resolved
        stream = resolved
        if !item.url.isFileURL && UserDefaults.standard.bool(forKey: "viewingCache") { offline.download(item, cached: true) }
    }

    private func decode(_ data: Data) -> [MediaItem] {
        (try? JSONDecoder().decode([MediaItem].self, from: data)) ?? []
    }

    private func encode(_ items: [MediaItem]) -> Data {
        (try? JSONEncoder().encode(items)) ?? Data()
    }
}

// Only the header subscribes to finger movement. Keep the catalog and
// search results out of the per-frame SwiftUI update path.
private final class SearchPull: ObservableObject {
    @Published var distance: CGFloat = 0
}

private struct SearchReveal: ViewModifier {
    @ObservedObject var pull: SearchPull
    let expanded: Bool

    func body(content: Content) -> some View {
        let progress = expanded ? CGFloat(1) : min(0.7, pull.distance / 180)
        SearchHeight(progress: progress) {
            content
        }
        .clipped()
        .opacity(Double(min(1, progress * 3)))
    }
}

// Interpolate a numeric fraction of the intrinsic height. Switching between
// zero and an unspecified frame height can snap directly to full size.
private struct SearchHeight: Layout {
    var progress: CGFloat
    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let size = subviews[0].sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        return CGSize(width: size.width, height: size.height * progress)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews[0].place(at: bounds.origin, anchor: .topLeading,
                          proposal: ProposedViewSize(width: bounds.width, height: nil))
    }
}

// Observe the existing vertical scroll pan without competing with its recognition.
// Translation measures finger travel even when the scroll view barely rubber-bands.
private struct BrowsePanObserver: UIViewRepresentable {
    let canReveal: Bool
    let preview: SearchPull?
    let action: (Bool) -> Void

    func makeUIView(context: Context) -> Probe {
        let probe = Probe()
        probe.isUserInteractionEnabled = false
        probe.canReveal = canReveal
        probe.preview = preview
        probe.action = action
        return probe
    }

    func updateUIView(_ view: Probe, context: Context) {
        view.canReveal = canReveal
        view.preview = preview
        view.action = action
        view.attach()
    }

    static func dismantleUIView(_ view: Probe, coordinator: ()) { view.detach() }

    final class Probe: UIView {
        var action: ((Bool) -> Void)?
        private weak var scroll: UIScrollView?
        var canReveal = false
        weak var preview: SearchPull?
        private let feedback = UIImpactFeedbackGenerator(style: .medium)
        private var armed = false
        private var startedAtTop = false

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window == nil { detach() } else { attach() }
        }

        func attach() {
            guard window != nil else { return }
            var parent = superview
            while let ancestor = parent {
                if let candidate = ancestor as? UIScrollView {
                    guard candidate !== scroll else { return }
                    detach()
                    scroll = candidate
                    candidate.alwaysBounceVertical = true
                    candidate.panGestureRecognizer.addTarget(self, action: #selector(panned(_:)))
                    return
                }
                parent = ancestor.superview
            }
        }

        func detach() {
            if let preview, preview.distance > 0 {
                DispatchQueue.main.async { preview.distance = 0 }
            }
            scroll?.panGestureRecognizer.removeTarget(self, action: #selector(panned(_:)))
            scroll = nil
        }

        private func cancelPreview() {
            guard let preview, preview.distance > 0 else { return }
            withAnimation(.easeOut(duration: 0.2)) { preview.distance = 0 }
        }

        @objc private func panned(_ pan: UIPanGestureRecognizer) {
            guard let scroll else { return }
            let travel = pan.translation(in: scroll.window)
            switch pan.state {
            case .began:
                armed = false
                startedAtTop = scroll.contentOffset.y + scroll.adjustedContentInset.top <= 3
                if startedAtTop && canReveal { feedback.prepare() }
            case .changed, .ended:
                break
            default:
                armed = false
                cancelPreview()
                return
            }

            let vertical = abs(travel.y) > abs(travel.x)
            if !armed && startedAtTop && canReveal && vertical && travel.y >= 20 {
                armed = true
                feedback.impactOccurred(intensity: 0.85)
            }

            if pan.state != .ended {
                if let preview, startedAtTop && canReveal {
                    // The scroll view already contributes its own rubber-band travel.
                    let distance = max(0, min(travel.y, 2 * (travel.y - abs(travel.x))))
                    if preview.distance != distance { preview.distance = distance }
                }
                return
            }
            if vertical && armed && canReveal && travel.y >= 10 {
                action?(true)
            } else {
                cancelPreview()
                if vertical && travel.y <= -18 { action?(false) }
            }
        }
    }
}

private struct SearchServerPicker: View {
    @Binding var serverName: String
    let onSelect: () -> Void

    var body: some View {
        Menu {
            ForEach(MediaServer.allCases) { server in
                Button {
                    serverName = server.rawValue
                    onSelect()
                } label: {
                    if serverName == server.rawValue {
                        Label(server.rawValue, systemImage: "checkmark")
                    } else {
                        Text(server.rawValue)
                    }
                }
            }
        } label: {
            HStack(spacing: 8) {
                Text("Media server").foregroundStyle(.secondary)
                Spacer(minLength: 8)
                Text(serverName).foregroundStyle(.primary)
                Image(systemName: "chevron.down")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .font(.subheadline)
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Media server")
        .accessibilityValue(serverName)
    }
}

private extension View {
    func posterMenu(item: MediaItem, actions: @escaping (MediaItem) -> AnyView) -> some View {
        contentShape(.interaction, Rectangle())
            .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: 10))
            .contextMenu {
                actions(item)
            } preview: {
                PosterCard(item: item, flexible: true)
                    .frame(width: 200)
                    .padding(12)
                    .background(Color(white: 0.08))
            }
    }
}

private struct PosterCard: View {
    let item: MediaItem
    var flexible = false

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Group {
                if flexible {
                    Color.clear
                        .aspectRatio(2.0 / 3.0, contentMode: .fit)
                        .overlay {
                            posterImage
                        }
                        .clipped()
                } else {
                    posterImage
                        .frame(width: 116, height: 174)
                        .clipped()
                }
            }
            .clipShape(Rectangle())
            Text(item.title.withoutMediaExtension)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white)
                .lineLimit(2)
        }
        .frame(maxWidth: flexible ? .infinity : 116, alignment: .leading)
    }

    private var posterImage: some View {
        PosterArtwork(item: item)
    }
}

private extension HomeView {
    func resetBrowseToInitialState() {
        withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
            browsePath = NavigationPath()
            showSearch = false
            dismissSearchKeyboard()
            query = ""
            showAllTopPicks = false
        }
    }

    func libraryDetail(for item: MediaItem) -> String {
        let ext = item.url.pathExtension.uppercased()
        if let bytes = offline.fileSize(for: item) {
            let formatted = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
            return ext.isEmpty ? formatted : "\(formatted) • \(ext)"
        }
        return ext.isEmpty ? "Offline Video" : ext
    }
}

struct MediaRow: View {
    let item: MediaItem
    let play: (MediaItem) -> Void
    let actions: (MediaItem) -> AnyView
    var openFolder: ((MediaItem) -> Void)? = nil
    var showPoster = false

    var body: some View {
        Group {
            if item.kind == .video {
                Button { play(item) } label: { label }
            } else if let openFolder {
                Button { openFolder(item) } label: {
                    HStack {
                        label
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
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
        HStack(spacing: 12) {
            if showPoster {
                PosterArtwork(item: item)
                    .frame(width: 62, height: 93)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            } else {
                Image(systemName: item.kind == .video ? "play.rectangle" : "folder")
                    .foregroundStyle(Color.fluxAccent)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title)
                if let detail = item.detail, detail != item.title {
                    Text(detail).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }
}

struct CatalogFolder: View {
    let item: MediaItem
    let play: (MediaItem) -> Void
    let actions: (MediaItem) -> AnyView
    var openFolder: ((MediaItem) -> Void)? = nil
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
                            if selected.poster == nil { selected.poster = item.poster }
                            if item.kind == .icc || item.kind == .circlePost {
                                selected.posterTitle = item.title
                            }
                            selected.episodes = items.filter { $0.kind == .video }.map {
                                MediaItem.EpisodeReference(title: $0.title, url: $0.url, season: $0.detail)
                            }
                            play(selected)
                        }, actions: actions, openFolder: openFolder)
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
