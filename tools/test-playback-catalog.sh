#!/usr/bin/env bash
# Linux source checks. Replace the network boundary with deterministic responses.
set -euo pipefail
cd "$(dirname "$0")/.."
source tools/env.sh
{
    sed -n '/^struct PosterInfo {/,/^}/p' Sources/Catalog/PosterArtwork.swift
    sed -n '/^extension String {/,/^}/p' Sources/FLUXApp.swift
    sed 's/URLSession.shared.data(for: request)/fixture(request)/g' Sources/Catalog/{Catalog,Providers}.swift
    sed -n '/^enum MediaTitleFormatter {/,/^}/p' Sources/Catalog/MediaTitle.swift
    cat Sources/Player/{EpisodePlaylist,PlaybackHistory,RefreshThrottle,EnglishTrack}.swift Sources/HomeMediaCache.swift
    sed -n '/^struct SearchRequest:/,/^struct SearchResultsView:/p' Sources/Library/ManagementScreens.swift | sed '$d'
    echo 'struct Preview { let durationMilliseconds: Double; let elapsed = "0:00"'
    sed -n '/    func scrubPreview(/,/^}/p' Sources/Player/Playback.swift
    cat Sources/Catalog/{PosterFamily,PosterResolver}.swift
    cat <<'SWIFT'
protocol ObservableObject {}
@propertyWrapper struct Published<Value> { var wrappedValue: Value }
extension Bundle {
    static var module: Bundle { Bundle(path: FileManager.default.currentDirectoryPath + "/Sources")! }
}
actor Counts {
    var dhaka = 0, posters = 0, active = 0, peak = 0, probes = 0
    func poster() { posters += 1 }
    func probe() { probes += 1 }
    func delay() async throws {
        dhaka += 1
        active += 1
        peak = max(peak, active)
        defer { active -= 1 }
        try await Task.sleep(for: .milliseconds(10))
    }
}
let counts = Counts()
func fixture(_ request: URLRequest) async throws -> (Data, URLResponse) {
    let url = request.url!
    let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
    let body = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
    if url.host!.hasPrefix("172.16.50.") {
        try await counts.delay()
        let fuzzy = body.contains("[a-z]")
        if !fuzzy && url == Catalog.dhaka.first!.url { throw URLError(.timedOut) }
        let found = fuzzy && url == Catalog.dhaka.first!.url
        return (Data((found ? #"{"search":[{"href":"Dexter.mkv","size":100}]}"# : #"{"search":[]}"#).utf8), response)
    }
    if url.host == "v3-cinemeta.strem.io" {
        await counts.poster()
        try await Task.sleep(for: .milliseconds(15))
        let json = url.path.contains("KnownShow") ? #"{"metas":[{"name":"KnownShow","poster":"https://example.com/poster.jpg"}]}"# : #"{"metas":[]}"#
        return (Data(json.utf8), response)
    }
    await counts.probe()
    let term = url.host == "10.16.100.244" ? String(body.dropFirst(8)) :
        URLComponents(url: url, resolvingAgainstBaseURL: false)!.queryItems!.first!.value!
    if term == "slow" { try await Task.sleep(for: .seconds(1)) }
    let rows = term == "spid" ? ["Spider-Man", "Spider-Men"] : []
    let key = url.host == "10.16.100.244" ? "name" : "title"
    let data: [[String: Any]] = rows.enumerated().map { ["id": $0.offset + 1, key: $0.element] }
    if key == "name" { return (try JSONSerialization.data(withJSONObject: data), response) }
    return (try JSONSerialization.data(withJSONObject: ["posts": data]), response)
}
func video(_ name: String, _ id: Int, _ season: String? = nil, _ series: String? = nil) -> MediaItem {
    MediaItem(title: name, url: URL(fileURLWithPath: "/FLUX Downloads/\(id).mkv"), posterTitle: series, detail: season)
}
func testTitles() throws {
    let picks = Catalog.picks(for: .dhaka)
    precondition(picks.count == 44)
    for pick in picks {
        let title = MediaTitleFormatter.normalized(pick)?.title ?? ""
        precondition(!title.isEmpty && !title.contains("1080p"), pick.title)
    }
    precondition(MediaTitleFormatter.normalized(picks[0])?.title == "The Shawshank Redemption (1994)")
    let show = MediaItem(title: "Dexter (TV Series 2006–2013) 1080p", url: URL(string:"https://example.org/show/")!, kind: .directory)
    let season = MediaItem(title: "Season.02",url: URL(string:"https://example.org/s/")!,kind:.directory).withPosterParent(show)
    let episode = MediaItem(title:"EP01.1080p.mkv", url:URL(string:"https://example.org/1.mkv")!).withPosterParent(season)
    let saved = try JSONEncoder().encode([show,season,episode])
    let bookmarks = HomeMediaCache().bookmarks(saved)
    precondition(bookmarks.compactMap { MediaTitleFormatter.normalized($0)?.title } == ["Dexter (2006)", "Season 2", "Dexter · S02E01"])
    precondition(bookmarks == [show,season,episode])
    for name in ["Dexter.S1.Episode:1", "Dexter Season: 1 Episode: 01.mkv", "Dexter.S01.Ep%3A1.1080p.mkv"] {
        let item = video(name, 1)
        precondition(MediaTitleFormatter.normalized(item)?.title == "Dexter · S01E01", name)
        precondition(item.title == name)
    }
    precondition(MediaTitleFormatter.normalized(video("Dexter.S1.Episode:1-Episode:2", 1)) == nil)
    print("PASS: Dexter.S1.Episode:1 → Dexter · S01E01, encoded colon and combined episodes")
    precondition(MediaTitleFormatter.normalized(video("2001 A Space Odyssey",1)) == nil)
    print("PASS: all 44 Top Picks, saved series, season and episode labels, original bookmark data")
}
try testTitles()
func testPlayback() throws {
    func track(_ name: String, _ language: String? = nil, selected: Bool = false) -> EnglishTrack {
        EnglishTrack(name: name, language: language, selected: selected)
    }
    let original = track("Original", "ja", selected: true)
    let forced = track("English Signs & Songs", "eng", selected: true)
    let commentary = track("Director Commentary", "en-US")
    let full = track("Track 3", "ENG")
    precondition(EnglishTrack.preferred(in: [original, commentary, full]) == 2)
    precondition(EnglishTrack.preferred(in: [forced, track("English", "und")]) == 1)
    precondition(EnglishTrack.preferred(in: [original, track("[EN] 5.1")]) == 1)
    precondition(EnglishTrack.preferred(in: [original, track("English commentary", "de")]) == nil)
    precondition(EnglishTrack.preferred(in: [original, forced]) == 1)
    precondition(EnglishTrack.preferred(in: [original, track("Bengali")]) == nil)
    print("PASS: English language tags, track labels, commentary, partial captions and missing English")
    let first = video("Dexter.S01E01",1), second = video("Dexter S1E2",2)
    let other = video("Dexter New Blood S01E03",3), movie = video("Dexter (2026)",4)
    let all = [other, second, movie, first, video("Dexter S02E01",5),video("Dexter S01E10",6)]
    let list = EpisodePlaylist.ordered(for: second, among: all)
    precondition(list.map(\.url) == [first, second, all[5], all[4]].map(\.url))
    precondition(EpisodePlaylist.ordered(for: movie, among: all) == [movie])
    precondition(EpisodeQueue(list).indices[second.url] == 1)
    let cache = HomeMediaCache()
    let data = try JSONEncoder().encode([first,second])
    precondition(cache.contains(first.url, in: data) && !cache.contains(first.url, in: Data()))
    precondition(cache.history(data, revision: 1, local: [second.url]) == [second])
    precondition(cache.history(data, revision: 2, local: [first.url]) == [first])
    precondition(cache.history(Data(), revision: 2, local: [first.url]).isEmpty)
    var throttle = RefreshThrottle()
    let accepted = (0..<1000).filter { throttle.accept(Double($0)/1000, immediate: false) }.count
    precondition(accepted == 5 && throttle.accept(0.999, immediate: true))
    print("PASS: 1000 periodic events in one second → 5 refreshes, immediate override, history and bookmark invalidation")
    let a = video("Episode 1",7,"Season 2","Series"), b = video("Episode 1",8,"Season 10","Series")
    precondition(EpisodePlaylist.ordered(for: b, among: [b, a, video("Episode 2",9,"Season 2","Other")]) == [a,b])
    precondition(Preview(durationMilliseconds: 7200000).scrubPreview(0.0025) == "0:18")
    precondition(Preview(durationMilliseconds: 7200000).scrubPreview(0.75) == "1:30:00")
    let suite = "flux-test-" + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let remote = MediaItem(title: "Dexter", url: URL(string:"http://index.circleftp.net/E01.mkv")!)
    let history = PlaybackHistory(source: remote.url, local: first.url)
    defaults.set([first.url.absoluteString: 0.25], forKey:"playbackPositions")
    precondition(history.value("playbackPositions",defaults: defaults) == 0.25)
    history.save(position: 0.55, duration: 50000, finished: false, defaults: defaults)
    let online = PlaybackHistory(source: Catalog.circleStreamURL(remote.url))
    precondition(online.value("playbackPositions",defaults: defaults) == 0.55)
    precondition(online.value("playbackDurations",defaults: defaults) == 50000)
    defaults.set(try JSONEncoder().encode([first,remote,other]),forKey:"recentMedia")
    history.save(position: 0, duration: 50000, finished: true, defaults: defaults)
    let recent = try JSONDecoder().decode([MediaItem].self,from:defaults.data(forKey:"recentMedia")!)
    precondition(recent == [other] && history.value("playbackPositions",defaults: defaults) == 0)
    print("PASS: episode isolation, numeric ordering, scrub preview, legacy resume, cache continuity, completion")
}
@MainActor func testSearch() async throws {
    let base = URL(string: "http://172.16.50.7/TV/Dexter/")!
    let html = #"<a href="../"><a href="S01/"><a href="S01/nested.mkv"><a href="E01.mkv"><a href="http://example.org/TV/Dexter/wrong.mp4">"#
    precondition(Catalog.directoryItems(html, base: base).map(\.title) == ["S01","E01.mkv"])
    let picks = Catalog.picks(for:.circle)
    precondition(picks.count == 44 && !picks.contains { $0.url.host == "index.circleftp.net" })
    let cancelled = Task { try await Catalog.search("unfinished", server: .dhaka, category: nil) }
    while await counts.dhaka == 0 { await Task.yield() }
    cancelled.cancel()
    do {
        _ = try await cancelled.value
        preconditionFailure("Cancelled search unexpectedly returned results")
    } catch is CancellationError {}
    let stopped = await counts.dhaka
    precondition(stopped <= 4)
    let recovered = try await Catalog.search("dexterr",server:.dhaka,category:nil)
    precondition(recovered.count == 1)
    for server in [MediaServer.circle,.icc] {
        let hits = try await Catalog.search("spiderman",server:server,category:nil)
        precondition(hits.map(\.title) == ["Spider-Man"])
        let fuzzy = try await Catalog.search("spidermann",server:server,category:nil)
        precondition(fuzzy.contains { $0.title == "Spider-Man" })
    }
    let peak = await counts.peak
    precondition(peak == 4)
    for server in [MediaServer.circle,.icc] {
        let before = await counts.probes
        _ = try await Catalog.search("unmatchedtitle", server: server, category: nil)
        let total = await counts.probes - before
        precondition((1...12).contains(total))
        _ = try await Catalog.search("unmatchedtitle", server: server, category: nil)
        let repeated = await counts.probes - before - total
        precondition(repeated == 1)
        print("PASS: \(server) miss \(total) requests, repeat \(repeated)")
    }
    for title in ["KnownShow","MissingShow"] {
        await withTaskGroup(of: Bool.self) { group in
            for i in 1...30 {
                group.addTask {
                    let item = video("\(title) S01E\(i)", i)
                    let result = await Catalog.poster(for: item, info: PosterInfo(item))
                    return (result != nil) == (title == "KnownShow")
                }
            }
            for await success in group { precondition(success) }
        }
        let replay = video("\(title) S01E02",2)
        _ = await Catalog.poster(for: replay, info: PosterInfo(replay))
    }
    let posters = await counts.posters
    precondition(posters == 3)
    print("PASS: Dhaka peak \(peak), 30 episodes each for two series → 1 poster hit request + 2 miss requests")
    let store = SearchStore()
    let request = SearchRequest(query:"spiderman",server:.icc)
    store.search(request)
    precondition(store.results(for:request) == nil)
    try await Task.sleep(for: .milliseconds(500))
    precondition(store.results(for:request)?.items.count == 1)
    store.search(nil)
    precondition(store.results(for:request) == nil)
    store.search(request)
    precondition(store.results(for:request) == nil)
    try await Task.sleep(for: .milliseconds(500))
    precondition(store.results(for:request)?.items.count == 1)
    let slow = SearchRequest(query:"slow",server:.circle)
    store.search(slow)
    try await Task.sleep(for: .milliseconds(360))
    store.search(nil)
    try await Task.sleep(for: .milliseconds(100))
    precondition(store.results(for:slow) == nil)
    print("PASS: direct children, Circle picks, Dhaka retry, exact and fuzzy search, debounce, clear, repeat")
}
func testArtwork() async throws {
    let base = URL(string: "https://example.org/Dexter/")!
    let root = MediaItem(title: "Dexter (TV Series 2006–2013) 1080p", url: base, kind: .directory)
    let season = MediaItem(title: "Season 2", url: base.appendingPathComponent("Season 2", isDirectory: true), kind: .directory).withPosterParent(root)
    let episode = MediaItem(title: "EP1.mkv", url: season.url.appendingPathComponent("EP1.mkv")).withPosterParent(season)
    let info = PosterInfo(root)
    precondition(info.name == "Dexter" && info.year == "2006" && info.series)
    let file = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent(".poster-test-" + UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    let first = PosterIndex(file: file)
    func result(_ item: MediaItem, _ index: PosterIndex) async -> URL? {
        await PosterResolver.resolve(item, lookup: true, index: index) { url -> URL? in
            url.lastPathComponent == "broken" ? nil : url
        }?.image
    }
    var special = episode
    special.poster = base.appendingPathComponent("episode.jpg")
    let direct = await result(special, first)
    precondition(direct == special.poster)
    await first.save()
    let restored = PosterIndex(file: file)
    let upward = await result(root, restored)
    let upwardSeason = await result(season, restored)
    precondition(upward == special.poster && upwardSeason == special.poster)
    var parent = root
    parent.poster = base.appendingPathComponent("show.jpg")
    let own = await result(parent, restored)
    precondition(own == parent.poster)
    let second = PosterIndex()
    _ = await result(parent, second)
    var broken = episode
    broken.poster = base.appendingPathComponent("broken")
    let fallback = await result(broken, second)
    precondition(fallback == parent.poster)
    let override = await result(special, second)
    precondition(override == special.poster)
    let other = MediaItem(title: "Dexter New Blood", url: URL(string: "https://example.org/another/")!, kind: .directory)
    let unrelated = await result(other, second)
    precondition(unrelated == nil)
    var local = MediaItem(title: "EP1.mkv", url: URL(fileURLWithPath: "/downloads/uuid.mkv"))
    local.artworkSource = episode.url
    local.artworkParents = episode.artworkParents
    let saved = try JSONDecoder().decode(MediaItem.self, from: JSONEncoder().encode(local))
    let localPoster = await result(saved, restored)
    precondition(localPoster == special.poster)
    print("PASS: poster priority, broken image, parent and child fallback, restart, saved copy and unrelated series")
}
try testPlayback()
try await testSearch()
try await testArtwork()
SWIFT
} | swift -
