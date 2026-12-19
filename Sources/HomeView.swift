import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct HomeView: View {
    @StateObject var connections = ServerConnections()
    @AppStorage("showBDIXWarning") private var showWarning = true
    @State private var settingsPath: [SettingsRoute] = []
    @StateObject var updates = HomeUpdates(library: .shared)
    var party: TelepartySession { updates.party }
    var offline: OfflineLibrary { updates.library }

    @State private var showTeleparty = false
    @State var miniPlayerItem: MediaItem?
    @AppStorage("bookmarkedMedia") var bookmarkData = Data()
    @AppStorage("recentMedia") var recentData = Data()
    @AppStorage("lastStreamAddress") var lastAddress = ""
    @State private var importing = false
    @State var stream: MediaItem?
    @State private var openingLink = false
    @State var address = ""
    @State private var query = ""
    @State private var showSearch = false
    @State private var requestSearchFocus = false
    @FocusState private var searchFocused: Bool
    @State private var selectedTab = 0
    @State private var browsePath = NavigationPath()
    @State private var showAllTopPicks = false
    @AppStorage("saveWatchHistory") var saveHistory = true
    @State var error: String?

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
            BrowseTab(
                browsePath: $browsePath, showTeleparty: $showTeleparty,
                query: $query, showSearch: $showSearch, requestSearchFocus: $requestSearchFocus,
                showAllTopPicks: $showAllTopPicks, searchFocused: $searchFocused,
                dismissSearchKeyboard: dismissSearchKeyboard, continueWatching: continueWatching,
                play: play, actions: actions, partyConnected: party.active || party.connecting
            )
                .tabItem { Label("Browse", systemImage: "rectangle.grid.2x2") }
                .tag(0)

            BookmarksTab(bookmarks: bookmarks, play: play, actions: actions)
                .tabItem { Label("Bookmarks", systemImage: "bookmark") }
                .tag(1)

            LibraryTab(offline: offline, selectedTab: selectedTab, importing: $importing, presentLink: {
                address = lastAddress
                openingLink = true
            }, play: play)
                .tabItem { Label("Library", systemImage: "film.stack") }
                .tag(2)

            NavigationStack(path: $settingsPath) { SettingsScreen(offline: offline, play: play) }
                .tabItem { Label("Settings", systemImage: "gearshape") }
                .tag(3)
        }
        .environmentObject(connections)
        .onAppear { connections.startOnce() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in
            // iOS can suspend path delivery while FLUX is in the background.
            connections.scheduleRefresh()
        }
        .onChange(of: connections.offline) { offline in
            if offline {
                dismissSearchKeyboard()
                showSearch = false
                query = ""
                // A stream may have been opened during the optimistic launch window.
                if (Playback.shared.currentURL ?? stream?.url)?.isFileURL == false {
                    Playback.shared.stop()
                    AppDelegate.restorePortrait()
                    stream = nil
                    miniPlayerItem = nil
                }
            }
        }
        .onChange(of: connections.warning) { requested in
            if requested && !showWarning { connections.warning = false }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.movie, .video, .data], allowsMultipleSelection: true) { result in
            do { offline.importFiles(try result.get()) }
            catch { self.error = error.localizedDescription }
        }
        .fullScreenCover(item: $stream, onDismiss: {
            if stream == nil && AppDelegate.orientationLock != .portrait { AppDelegate.restorePortrait() }
        }) { item in
            PlayerScreen(item: item) { episode in
                // Keep the current cover mounted while VLC switches episodes.
                miniPlayerItem = episode
                recordPlayback(episode)
            }
            .environmentObject(connections)
        }
        .overlay(alignment: .bottom) {
            if let mini = miniPlayerItem, party.active, stream == nil {
                TelepartyMiniPlayer(
                    mini: mini, status: party.status, stream: $stream, miniPlayerItem: $miniPlayerItem,
                    searchFocused: searchFocused, dismissSearchKeyboard: dismissSearchKeyboard
                )
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .onChange(of: party.active) { active in
            if !active && stream == nil {
                Playback.shared.stop()
                miniPlayerItem = nil
            }
        }
        .accessibilityHidden(showTeleparty)
        .overlay {
            HomeTelepartyOverlay(showTeleparty: $showTeleparty)
        }
        .onReceive(party.$requestedMedia) { item in
            guard !connections.offline, let item, stream == nil else { return }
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
        .overlay {
            if showWarning && connections.warning {
                OfflineNotice(connections: connections) {
                    connections.warning = false
                    showTeleparty = false
                    selectedTab = 3
                    settingsPath = [.servers]
                }
            }
        }
    }

    private func dismissSearchKeyboard() {
        requestSearchFocus = false
        searchFocused = false
    }

    private func resetBrowseToInitialState() {
        withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
            browsePath = NavigationPath()
            showSearch = false
            dismissSearchKeyboard()
            query = ""
            showAllTopPicks = false
        }
    }
}
