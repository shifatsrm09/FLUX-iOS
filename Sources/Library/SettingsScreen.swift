import SwiftUI

enum SettingsRoute: Hashable { case servers, sync }

struct SettingsScreen: View {
    @ObservedObject var offline: OfflineLibrary
    let play: (MediaItem) -> Void
    @AppStorage("mediaTitleNormalization") private var normalizeTitles = true
    @AppStorage("activeServer") private var server = MediaServer.dhaka.rawValue
    @AppStorage("subtitleLanguage") private var language = "en"

    var body: some View {
        VStack(spacing: 0) {
            Text("Settings")
                .font(.title2.bold())
                .foregroundStyle(.primary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: 36)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .accessibilityAddTraits(.isHeader)

            if #available(iOS 17, *) {
                settingsList.contentMargins(.top, 0, for: .scrollContent)
            } else {
                settingsList
            }
        }
        .navigationDestination(for: SettingsRoute.self) { route in
            switch route {
            case .servers: ServerSettings()
            case .sync: SyncDevicesScreen()
            }
        }
        .toolbar(.hidden, for: .navigationBar)
    }

    private var settingsList: some View {
        List {
            Section("Watching") {
                NavigationLink { PlaybackSettings() } label: {
                    row("Playback", "play")
                }
                Toggle(isOn: $normalizeTitles) {
                    row("Media Title Normalization", "textformat")
                }
                .accessibilityHint("Shortens media titles without changing filenames.")
                NavigationLink { SubtitleAudioSettings() } label: {
                    row("Subtitle & Audio", "captions.bubble", language.uppercased())
                }
                NavigationLink { BrowseSettings() } label: {
                    row("Browse", "rectangle.grid.2x2")
                }
            }
            Section("Media") {
                NavigationLink(value: SettingsRoute.servers) {
                    row("Media Servers", "server.rack", server)
                }
                NavigationLink { StorageSettings(offline: offline, play: play) } label: {
                    row("Downloads & Storage", "arrow.down.circle", fileSize(offline.storageBytes))
                }
                NavigationLink(value: SettingsRoute.sync) {
                    row("Sync Devices", "arrow.triangle.2.circlepath")
                }
                NavigationLink { HistorySettings() } label: {
                    row("Watch History", "clock.arrow.circlepath")
                }
            }
            Section {
                LabeledContent("FLUX", value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "iOS")
            } header: {
                Text("About")
            } footer: {
                Text("Playback powered by VideoLAN VLCKit")
            }
        }
        .listStyle(.insetGrouped)
    }

    private func row(_ title: String, _ icon: String, _ value: String = "") -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.body.weight(.medium))
                .symbolRenderingMode(.monochrome)
                .foregroundStyle(.secondary)
                .frame(width: 24, height: 32)
                .accessibilityHidden(true)
            ViewThatFits(in: .horizontal) {
                HStack {
                    Text(title).fixedSize()
                    Spacer()
                    Text(value).fixedSize().foregroundStyle(.secondary)
                }
                VStack(alignment: .leading) {
                    Text(title)
                    if !value.isEmpty { Text(value).font(.caption).foregroundStyle(.secondary) }
                }
            }
        }.padding(.vertical, 4)
    }
}

private struct PlaybackSettings: View {
    @AppStorage("backgroundPlay") private var backgroundPlay = true
    @AppStorage("autoplayNext") private var autoplay = true
    @AppStorage("resumePlayback") private var resume = true
    @AppStorage("defaultSpeed") private var speed = 1.0
    @AppStorage("skipSeconds") private var skip = 10
    @AppStorage("lockRotationOnly") var lockRotationOnly = false
    @AppStorage("controlsTimeout") private var timeout = 4
    @AppStorage("showRemainingTime") private var remaining = false

    var body: some View {
        Form {
            Section {
                Toggle("Background Play", isOn: $backgroundPlay)
            } footer: {
                Text("Keep audio playing when you lock your screen or switch apps. Picture in Picture works independently.")
            }
            Section {
                Toggle("Resume where I left off", isOn: $resume)
                Toggle("Autoplay next episode", isOn: $autoplay)
                Picker("Starting speed", selection: $speed) {
                    ForEach([0.5, 0.75, 1.0, 1.25, 1.5, 2.0], id: \.self) { rate in
                        Text("\(rate.formatted())×").tag(rate)
                    }
                }
            } footer: {
                Text("Teleparty uses the room’s position and plays at 1×.")
            }
            Section("Controls") {
                Picker("Lock Behavior", selection: $lockRotationOnly) {
                    Text("Default").tag(false)
                    Text("Only Rotation").tag(true)
                }
                Picker("Skip interval", selection: $skip) {
                    ForEach([5, 10, 15, 30], id: \.self) { Text("\($0) seconds").tag($0) }
                }
                Picker("Hide controls", selection: $timeout) {
                    ForEach([2, 4, 6, 10], id: \.self) { Text("After \($0)s").tag($0) }
                    Text("Never").tag(0)
                }
                Toggle("Show time remaining", isOn: $remaining)
            }
        }.navigationTitle("Playback").navigationBarTitleDisplayMode(.inline)
    }
}

private struct SubtitleAudioSettings: View {
    @AppStorage("preferEnglishAudio") private var englishAudio = true
    @AppStorage("preferDialogue") private var dialogue = true
    @AppStorage("subtitleLanguage") private var language = "en"
    @AppStorage("subtitleAPIKey") private var key = ""

    var body: some View {
        Form {
            Section("Embedded tracks") {
                Toggle("Prefer English subtitles", isOn: $dialogue)
                Toggle("Prefer English audio", isOn: $englishAudio)
            }
            Section {
                TextField("Language code", text: $language)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                SecureField("Application API key", text: $key)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
            } header: {
                Text("OpenSubtitles")
            } footer: {
                Text("Use a language code such as en for English or bn for Bengali. You can change it for an individual search in the player.")
            }
        }.navigationTitle("Subtitle & Audio").navigationBarTitleDisplayMode(.inline)
    }
}

private struct BrowseSettings: View {
    @AppStorage("showContinueWatching") private var recent = true
    @AppStorage("showTopPicks") private var picks = true
    @AppStorage("posterLookup") private var lookup = true

    var body: some View {
        Form {
            Section("Home screen") {
                Toggle("Continue Watching", isOn: $recent)
                Toggle("Popular on FLUX", isOn: $picks)
            }
            Section {
                Toggle("Find missing posters online", isOn: $lookup)
            } footer: {
                Text("FLUX sends cleaned titles to Cinemeta when artwork is missing. Turn this off to use fallback artwork instead.")
            }
        }.navigationTitle("Browse").navigationBarTitleDisplayMode(.inline)
    }
}

private func fileSize(_ bytes: Int64) -> String {
    ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
}

private struct StorageSettings: View {
    @ObservedObject var offline: OfflineLibrary
    let play: (MediaItem) -> Void
    @AppStorage("cellularDownloads") private var cellular = false
    @AppStorage("viewingCache") private var cache = false
    @AppStorage("cacheLimitGB") private var limit = 10
    @State private var clear = false

    private var cached: Int64 {
        offline.records.filter { $0.cached && $0.file != nil }.reduce(0) { $0 + $1.received }
    }

    var body: some View {
        Form {
            Section("On this device") {
                NavigationLink {
                    StorageFiles(offline: offline, includeCache: false, play: play)
                } label: {
                    LabeledContent("Library files", value: fileSize(offline.storageBytes - cached))
                }
                LabeledContent("Viewing cache", value: fileSize(cached))
                NavigationLink {
                    StorageFiles(offline: offline, includeCache: true, play: play)
                } label: {
                    LabeledContent("Total", value: fileSize(offline.storageBytes)).fontWeight(.semibold)
                }
            }
            Section("Downloads") {
                Toggle("Use cellular for new downloads", isOn: $cellular)
            }
            Section {
                Toggle("Cache videos while watching", isOn: $cache)
                Picker("Cache limit", selection: $limit) {
                    ForEach([1, 2, 5, 10, 20], id: \.self) { Text("\($0) GB").tag($0) }
                }
                ProgressView(value: min(1, Double(cached) / (Double(max(1, limit)) * 1_073_741_824)))
                    .accessibilityLabel("Cache usage")
                Button("Clear viewing cache", role: .destructive) { clear = true }
                    .disabled(!offline.records.contains { $0.cached })
            } header: {
                Text("Viewing cache")
            } footer: {
                Text("Streaming saves a full copy when caching is on. The oldest cached videos are removed on the next completed download if the limit is exceeded. Manual downloads and imports are kept.")
            }
        }
        .onAppear { offline.reloadLibrary() }
        .navigationTitle("Downloads & Storage").navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Remove cached videos and cancel cache transfers?", isPresented: $clear, titleVisibility: .visible) {
            Button("Clear viewing cache", role: .destructive) { offline.clearCache() }
        }
    }
}

private struct StorageFiles: View {
    @ObservedObject var offline: OfflineLibrary
    let includeCache: Bool
    let play: (MediaItem) -> Void
    @State private var query = ""
    @Environment(\.scenePhase) private var phase

    var body: some View {
        ManagedFilesList(offline: offline, includeCache: includeCache, query: query,
                         play: play, libraryTarget: .constant(nil))
            .navigationTitle(includeCache ? "All stored files" : "Library files")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, prompt: "Search files")
            .onAppear { offline.reloadLibrary() }
            .onChange(of: phase) { if $0 == .active { offline.reloadLibrary() } }
    }
}

private struct HistorySettings: View {
    @AppStorage("saveWatchHistory") private var save = true
    @State private var clear = false

    var body: some View {
        Form {
            Section {
                Toggle("Save watch history", isOn: $save)
                    .onChange(of: save) { DeviceSync.shared.historyPreferenceChanged($0) }
            } footer: {
                Text("Turn this off to stop saving new titles, stream links and playback positions. Existing history is kept.")
            }
            Section {
                Button("Clear watch history", role: .destructive) { clear = true }
            } footer: {
                Text("Clears Continue Watching and saved positions on linked devices, and the last stream link here. Bookmarks and Library files stay on this device.")
            }
        }
        .navigationTitle("Watch History").navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Clear watch history and saved positions?", isPresented: $clear, titleVisibility: .visible) {
            Button("Clear watch history", role: .destructive) {
                DeviceSync.shared.clearHistory()
                for key in ["recentMedia", "playbackPositions", "playbackDurations", "lastStreamAddress"] {
                    UserDefaults.standard.removeObject(forKey: key)
                }
            }
        }
    }
}
