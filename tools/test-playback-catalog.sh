#!/usr/bin/env bash
# Linux source checks. Replace the network boundary with deterministic responses.
set -euo pipefail
cd "$(dirname "$0")/.."
source tools/env.sh
{
    sed -n '/^struct PosterInfo {/,/^}/p' Sources/Catalog/PosterArtwork.swift
    sed -n '/^extension String {/,/^}/p' Sources/FLUXApp.swift
    sed 's/URLSession.shared.data(for: request)/fixture(request)/g' Sources/Catalog/{Catalog,Providers}.swift
    cat Sources/Player/{EpisodePlaylist,PlaybackHistory}.swift
    sed -n '/^struct SearchRequest:/,/^struct SearchResultsView:/p' Sources/Library/ManagementScreens.swift | sed '$d'
    echo 'struct Preview { let durationMilliseconds: Double; let elapsed = "0:00"'
    sed -n '/    func scrubPreview(/,/^}/p' Sources/Player/Playback.swift
    cat <<'SWIFT'
protocol ObservableObject {}
@propertyWrapper struct Published<Value> { var wrappedValue: Value }
extension Bundle {
    static var module: Bundle { Bundle(path: FileManager.default.currentDirectoryPath + "/Sources")! }
}
func fixture(_ request: URLRequest) async throws -> (Data, URLResponse) {
    let url = request.url!
    let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
    let body = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
    if url.host!.hasPrefix("172.16.50.") {
        let fuzzy = body.contains("[a-z]")
        if !fuzzy && url == Catalog.dhaka.first!.url { throw URLError(.timedOut) }
        let found = fuzzy && url == Catalog.dhaka.first!.url
        return (Data((found ? #"{"search":[{"href":"Dexter.mkv","size":100}]}"# : #"{"search":[]}"#).utf8), response)
    }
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
func testPlayback() throws {
    let first = video("Dexter.S01E01",1), second = video("Dexter S1E2",2)
    let other = video("Dexter New Blood S01E03",3), movie = video("Dexter (2026)",4)
    let all = [other, second, movie, first, video("Dexter S02E01",5),video("Dexter S01E10",6)]
    let list = EpisodePlaylist.ordered(for: second, among: all)
    precondition(list.map(\.url) == [first, second, all[5], all[4]].map(\.url))
    precondition(EpisodePlaylist.ordered(for: movie, among: all) == [movie])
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
    let recovered = try await Catalog.search("dexterr",server:.dhaka,category:nil)
    precondition(recovered.count == 1)
    for server in [MediaServer.circle,.icc] {
        let hits = try await Catalog.search("spiderman",server:server,category:nil)
        precondition(hits.map(\.title) == ["Spider-Man"])
        let fuzzy = try await Catalog.search("spidermann",server:server,category:nil)
        precondition(fuzzy.contains { $0.title == "Spider-Man" })
    }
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
try testPlayback()
try await testSearch()
SWIFT
} | swift -
