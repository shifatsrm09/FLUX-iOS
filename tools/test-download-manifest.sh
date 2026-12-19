#!/usr/bin/env bash
# Run the production manifest and model definitions without UIKit or an iOS build.
set -euo pipefail
cd "$(dirname "$0")/.."
source tools/env.sh
{
    sed '/^enum Catalog {/,$d' Sources/Catalog/Catalog.swift
    cat Sources/Library/{DownloadManifest,DownloadFolders,LibraryFiles,MediaStorage,DownloadRanges}.swift
    cat Sources/Catalog/PosterFamily.swift Sources/Player/EpisodePlaylist.swift Sources/Library/DownloadedEpisodes.swift
    cat <<'SWIFT'
enum Catalog {
    static let videoExtensions: Set<String> = ["mp4", "mkv", "mov"]
    static func circleStreamURL(_ url: URL) -> URL { url }
    static let root = MediaItem(title: "Moon Knight", url: URL(string: "https://example.org/moon")!, kind: .directory)
    static func listing(_ item: MediaItem) async throws -> [MediaItem] {
        if item.url == root.url {
            return ["S01", "S02"].map { MediaItem(title: $0, url: root.url.appendingPathComponent($0), kind: .directory) }
        }
        return [root] + ["E01", "E02"].map { MediaItem(title: $0, url: item.url.appendingPathComponent($0 + ".mkv")) }
    }
}
// Exercise the production resume and queue paths with an in-memory transport.
final class TransferFixture {
    final class URLSessionDownloadTask {
        var taskDescription: String?
        var started = false
        func resume() { started = true }
    }
    struct Session {
        func downloadTask(with request: URLRequest) -> URLSessionDownloadTask { .init() }
        func downloadTask(withResumeData data: Data) -> URLSessionDownloadTask { .init() }
    }
    let session = Session()
    let probes: [UUID: Task<Void, Never>] = [:]
    func startRanges(at index: Int, plan: DownloadRanges) {}
    var records = (1...12).map { DownloadRecord(id: UUID(), item: MediaItem(title: "Episode " + String($0),
        url: Catalog.root.url.appendingPathComponent(String($0)))) }
    var restoringTasks = true
    var tasks: [UUID: URLSessionDownloadTask] = [:]
    func save() {}
    func check() {
        startQueued()
        precondition(tasks.isEmpty)
        restoringTasks = false
        startQueued()
        precondition(tasks.count == 12 && records.allSatisfy {
            tasks[$0.id]?.taskDescription == $0.id.uuidString && tasks[$0.id]?.started == true
        })
        print("PASS: all 12 queued tasks submitted without waiting for a completion callback")
    }
SWIFT
    sed -n '/^    func resume(/,/^    }$/p; /^    private func startQueued(/,/^    }$/p' Sources/Library/OfflineLibrary.swift
    cat <<'SWIFT'
}
TransferFixture().check()
final class CollectionFixture {
    var collecting = false, stopCollecting = false, canModifyLibrary = true
    var collectingFolder: DownloadFolder?
    var error: String?
    var queued: [[String]] = []
    var saved: FolderDiscovery?
    var interrupt = false
    func restart(_ plan: FolderDiscovery) async { await collect(plan) }
    func beginDiscoveryTime() {}
    func endDiscoveryTime() {}
    func checkpoint(_ plan: FolderDiscovery?) throws {
        saved = try plan.map { try JSONDecoder().decode(FolderDiscovery.self, from: JSONEncoder().encode($0)) }
        if interrupt && queued.count == 1 { throw URLError(.cancelled) }
    }
    func download(_ item: MediaItem, folders: [DownloadFolder]) {
        precondition(collectingFolder?.id == Catalog.root.url)
        queued.append(folders.map(\.title) + [item.title])
    }
SWIFT
    sed -n '/^    func downloadFolder(/,/^    }$/p; /^    private func collect(/,/^    }$/p' Sources/Library/OfflineLibrary.swift
    cat <<'SWIFT'
}
let collection = CollectionFixture()
await collection.downloadFolder(Catalog.root)
precondition(!collection.collecting && collection.collectingFolder == nil && collection.error == nil)
precondition(collection.queued == [["Moon Knight","S01","E01"],["Moon Knight","S01","E02"],
                                   ["Moon Knight","S02","E01"],["Moon Knight","S02","E02"]])
let interrupted = CollectionFixture()
interrupted.interrupt = true
await interrupted.downloadFolder(Catalog.root)
let relaunched = CollectionFixture()
await relaunched.restart(interrupted.saved!)
precondition(interrupted.queued + relaunched.queued == collection.queued)
precondition(relaunched.saved == nil)
print("PASS: folder queue preserves seasons, skips cycles and restores remaining discovery after interruption")
func testFolderGroups() throws {
    func folder(_ name: String, _ path: String) -> DownloadFolder {
        DownloadFolder(MediaItem(title: name, url: URL(string: "https://example.org/" + path)!, kind: .directory))
    }
    let moon = folder("Moon Knight", "moon")
    let other = folder("Moon Knight", "other")
    let season = folder("Season 1", "moon/s1")
    let second = folder("Season 2", "moon/s2")
    func record(_ name: String, _ path: [DownloadFolder]?, _ status: String) -> DownloadRecord {
        let id = UUID()
        return DownloadRecord(id: id, item: MediaItem(title: name, url: URL(string: "https://example.org/" + id.uuidString)!),
                              status: status, file: status == "Complete" ? id.uuidString + ".mkv" : nil, folders: path)
    }
    let dexter = folder("Dexter (TV Series 2006–2013)", "dexter")
    let s4 = folder("Season 4", "dexter/s4")
    let s5 = folder("Season 5", "dexter/s5")
    let downloaded = (1...12).map { record("Episode " + String($0), [dexter,s4], "Complete") }
        + [record("Episode 1", [dexter,s5], "Complete"), record("Episode 2", [other,second], "Complete"),
           record("Episode 2", [dexter,s5], "Paused")]
    var local: [UUID: MediaItem] = [:]
    for row in downloaded where row.file != nil {
        local[row.id] = MediaItem(title: row.item.title, url: URL(fileURLWithPath: "/tmp/" + row.file!))
    }
    var resumed = local[downloaded[3].id]!
    resumed.posterTitle = "Dexter"
    resumed.episodes = [.init(title: "Dexter S4E4", url: downloaded[3].item.url, season: "Season 4")]
    let expected = downloaded.prefix(13).map { local[$0.id]!.url }
    for saved in [resumed, local[downloaded[3].id]!] {
        let queue = EpisodeContext(saved, records: downloaded.reversed(), local: local).resolve()
        precondition(queue.map(\.url) == expected)
        precondition(EpisodeQueue(queue).indices[saved.url] == 3)
    }
    let onlySeason = downloaded.prefix(12).map { row in
        var copy = row
        copy.folders = [s4]
        return copy
    }
    precondition(EpisodeContext(resumed, records: onlySeason, local: local).resolve().map(\.url) == Array(expected.prefix(12)))
    let flat = onlySeason.map { row in
        var copy = row
        copy.folders = [dexter]
        return copy
    }
    precondition(EpisodeContext(resumed, records: flat, local: local).resolve().map(\.url) == Array(expected.prefix(12)))
    print("PASS: Dexter S4E4 from stale or absent history, full series and season-only, local URLs and ordering")
    // Mix stream and local identities, as happens after resuming a cached search result.
    let seasonFolder = MediaItem(title: "Season 4", url: URL(string: "https://example.org/Dexter/Season%204/")!, kind: .directory)
    let rows = (1...12).map { n in
        MediaItem(title: n == 4 ? "The fourth episode" : "Dexter.S04E\(n)",
                  url: seasonFolder.url.appendingPathComponent("\(n).mkv")).withPosterParent(seasonFolder)
    }
    var partial = Array(downloaded.prefix(2))
    partial[0].item = rows[3]
    partial[1].item = rows[4]
    let one = MediaItem.EpisodeReference(title: rows[3].title, url: rows[3].url, season: nil)
    var resume = rows[3]
    resume.episodes = [one]
    let fromLibrary = local[partial[0].id]!
    var search = rows[3]
    search.episodes = rows.map { .init(title: $0.title, url: $0.url, season: $0.detail) }
    for start in [fromLibrary, resume, rows[3], search] {
        let ctx = EpisodeContext(start, records: partial, local: local)
        precondition(ctx.parent?.url == seasonFolder.url)
        let result = ctx.resolve(listing: rows + rows)
        precondition(result.count == 12 && Set(result.map(EpisodeContext.key)) == Set(rows.map(\.url)))
        precondition(result.contains { $0.url == start.url })
        precondition(result.contains { $0.url == local[partial[1].id]!.url })
        precondition(!ctx.containsCurrent(Array(rows.prefix(2))))
    }
    let cache = EpisodeContext(fromLibrary, records: partial, local: local)
    precondition(cache.resolve(listing: rows, offline: true).count == 2)
    precondition(cache.resolve(listing: Array(rows.prefix(2))).count == 2)
    for kind in [MediaItem.Kind.icc, .circlePost] {
        let post = MediaItem(title: "Dexter", url: URL(string: "https://example.org/post/1")!, kind: kind)
        let listing = ["Pilot", "Second", "Third"].map {
            MediaItem(title: $0, url: URL(string: "https://video.example.org/\($0)")!, detail: "Season 1").withPosterParent(post)
        }
        let ctx = EpisodeContext(listing[1], records: [], local: [:])
        precondition(ctx.parent?.kind == kind && ctx.resolve(listing: listing).count == 3)
        var named = listing[1]
        named.detail = nil
        named.episodes = listing.map { .init(title: $0.title, url: $0.url, season: nil) }
        let saved = EpisodeContext(named, records: [], local: [:])
        precondition(saved.resolve().count == 3)
    }
    let mixed = ["Dexter.S04E01", "Dexter.S04E02", "Dexter.New.Blood.S01E03", "Other (2004)"].enumerated().map {
        MediaItem(title: $0.element, url: URL(string: "https://example.org/mixed/\($0.offset).mkv")!)
    }
    var bookmark = mixed[0]
    bookmark.posterTitle = "Dexter (2006)"
    precondition(EpisodeContext(bookmark, records: [], local: [:]).resolve(listing: mixed).map(\.url) == mixed.prefix(2).map(\.url))
    print("PASS: partial cache, stale resume, bookmark, Library, search, provider posts, offline filtering and mixed shows")
    for status in ["Downloading","Queued","Paused","Pausing","Failed","Complete"] {
        let restored = record("E01", [moon], status).statusWithoutTask
        precondition(restored == (status == "Downloading" ? "Queued" : status == "Pausing" ? "Paused" : status))
    }
    print("PASS: interrupted transfers requeue without restarting paused, failed or completed files")
    let records = [record("E02", [moon, season], "Downloading"), record("E01", [moon, season], "Complete"),
                   record("E03", [moon,second], "Queued"), record("Unrelated", [other], "Paused"), record("Movie", nil, "Complete")]
    let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent(".group-" + UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let manifest = DownloadManifest(directory: root, recoveryDirectory: root.appendingPathComponent("backup"))
    _ = try manifest.load()
    try manifest.save(records)
    let restored = try manifest.load().records
    let downloads = FilePage(restored, path: [], query: "", newest: false)
    precondition(downloads.folders.count == 2 && downloads.files.map(\.item.title) == ["Movie"])
    let group = downloads.folders.first { $0.id == moon.id }!
    precondition(group.status == "Downloading" && group.completed == 1 && group.records.count == 3)
    let library = FilePage(restored.filter { $0.file != nil }, path: [], query: "", newest: false)
    precondition(library.folders.count == 1 && library.folders[0].completed == 1 && library.files.count == 1)
    let seasons = FilePage(restored, path: [moon], query: "", newest: false)
    precondition(seasons.folders.map(\.id) == [season.id, second.id] && seasons.files.isEmpty)
    let episodes = FilePage(restored, path: [moon,season], query: "moon", newest: false)
    precondition(episodes.files.map(\.item.title) == ["E01","E02"])
    let filtered = FilePage(restored, path: [], query: "E03", newest: false)
    precondition(filtered.folders.map(\.id) == [moon.id] && filtered.files.isEmpty)
    print("PASS: grouped downloads, nested Library, duplicate names, search, standalone files and restart")
}
try testFolderGroups()
func testManifest() throws {
    let files = FileManager.default
    let root = URL(fileURLWithPath: files.currentDirectoryPath)
        .appendingPathComponent(".manifest-test-" + UUID().uuidString)
    defer { try? files.removeItem(at: root) }
    let store = DownloadManifest(directory: root, recoveryDirectory: root.appendingPathComponent("recovery"))
    let primary = root.appendingPathComponent("downloads.json")
    let backup = store.recoveryDirectory.appendingPathComponent("downloads.backup.json")
    let first = try store.load()
    precondition(first.records.isEmpty && first.notice == nil)

    let paused = DownloadRecord(id: UUID(), item: MediaItem(title: "Episode", url: URL(string: "https://example.com/1.mp4")!),
                                status: "Paused", received: 123, expected: 456, resumeData: Data([1,2,3]),
                                preferredFilename: "Episode.mp4")
    let cached = DownloadRecord(id: UUID(), item: MediaItem(title: "Movie", url: URL(string: "https://example.com/2.mp4")!),
                                status: "Complete", file: "movie.mp4", cached: true)
    try store.save([paused, cached])
    let normal = try store.load()
    precondition(normal.notice == nil && normal.records.count == 2)
    let broken = Data("[{".utf8)
    try broken.write(to: primary)
    let recovered = try store.load()
    precondition(recovered.notice != nil && recovered.records.map(\.id) == [paused.id, cached.id])
    precondition(recovered.records[0].resumeData == paused.resumeData && recovered.records[0].preferredFilename == paused.preferredFilename)
    precondition(recovered.records[1].cached && recovered.records[1].item.url == cached.item.url)
    let archived = try files.contentsOfDirectory(at: store.recoveryDirectory, includingPropertiesForKeys: nil)
    let preserved = try archived.contains { try Data(contentsOf: $0) == broken }
    precondition(preserved)

    try files.removeItem(at: primary)
    let restored = try store.load()
    precondition(restored.records.count == 2)
    let row = try JSONEncoder().encode(paused)
    let partial = Data("[".utf8) + row + Data(",null,{}]".utf8)
    try partial.write(to: primary)
    let merged = try store.load()
    precondition(merged.records.map(\.id) == [paused.id, cached.id])
    try files.removeItem(at: backup)
    let salvaged = try store.load()
    precondition(salvaged.records.count == 1 && salvaged.records[0].resumeData == paused.resumeData)
    try broken.write(to: backup)
    let both = try store.load()
    precondition(both.records.count == 1 && both.notice != nil)

    try files.removeItem(at: primary)
    try files.createDirectory(at: primary, withIntermediateDirectories: false)
    do {
        _ = try store.load()
        preconditionFailure("An unreadable manifest must not be treated as a first launch")
    } catch {
        let unchanged = try Data(contentsOf: backup)
        precondition(unchanged == broken)
    }
    print("PASS: first launch, round trip, archive, backup recovery, missing primary, partial salvage, damaged backup, read failure")
}
try testManifest()
func testFiles() async throws {
    let files = FileManager.default
    let root = URL(fileURLWithPath: files.currentDirectoryPath).appendingPathComponent(".scan-" + UUID().uuidString)
    defer { try? files.removeItem(at: root) }
    let nested = root.appendingPathComponent("Show/Season")
    try files.createDirectory(at: nested, withIntermediateDirectories: true)
    let video = nested.appendingPathComponent("a.mkv")
    try Data("data".utf8).write(to: video)
    let worker = LibraryFiles()
    let first = await worker.scan(root, known: [:], extensions: ["mkv"])
    precondition(first.additions.count == 1 && first.additions[0].file == "Show/Season/a.mkv")
    let id = first.additions[0].id
    let known = [id:video]
    let second = await worker.scan(root, known: known, extensions: ["mkv"])
    let reads = await worker.directoryReads
    precondition(second.missing.isEmpty && second.additions.isEmpty && reads == 3)
    let temp = nested.appendingPathComponent(".temp.mkv")
    let size = try await worker.stage(video, at: temp)
    precondition(size == 4)
    let staged = await worker.scan(root, known: known, extensions: ["mkv"])
    precondition(staged.additions.isEmpty)
    let before = await worker.directoryReads
    try files.removeItem(at: video)
    try files.moveItem(at: temp, to: nested.appendingPathComponent("b.mkv"))
    try files.setAttributes([.modificationDate: Date().addingTimeInterval(5)], ofItemAtPath: nested.path)
    let last = await worker.scan(root, known: known, extensions: ["mkv"])
    let after = await worker.directoryReads
    precondition(last.missing == [id] && last.additions.map { $0.item.title } == ["b.mkv"] && after == before + 1)
    print("PASS: 0 unchanged directories reread, 1 nested directory reread, staged copy, deletion and discovery")
}
try await testFiles()
final class MigrationFixture {
    let storage: MediaStorage
    let files = FileManager.default
    var records: [DownloadRecord]
    var error: String?
    var moved: [URL:URL] = [:]
    func save() {}
    func updateReferences(from source: URL, to target: URL, title: String?) { moved[source] = target }
    init(_ storage: MediaStorage, _ records: [DownloadRecord]) {
        self.storage = storage
        self.records = records
    }
    func run() { migrateFiles() }
SWIFT
    sed -n '/^    private func migrateFiles()/,/^    }$/p' Sources/Library/OfflineLibrary.swift
    cat <<'SWIFT'
}
func testStorage() async throws {
    let files = FileManager.default
    let temp = URL(fileURLWithPath: files.currentDirectoryPath).appendingPathComponent(".storage-" + UUID().uuidString)
    defer { try? files.removeItem(at: temp) }
    let real = temp.appendingPathComponent("Documents")
    let alias = temp.appendingPathComponent("Alias")
    try files.createDirectory(at: real, withIntermediateDirectories: true)
    try files.createSymbolicLink(at: alias, withDestinationURL: real)
    let storage = MediaStorage(documents: alias)
    try storage.prepare()
    precondition(files.fileExists(atPath: real.appendingPathComponent("Put your media here.txt").path))
    let pasted = real.appendingPathComponent("ঢাকা #100% [episode].mkv")
    try Data("movie".utf8).write(to: pasted)
    let scan = LibraryFiles()
    let first = await scan.scan(alias, known: [:], extensions: ["mkv"])
    precondition(first.additions.count == 1)
    let file = first.additions[0]
    let playback = storage.url(file)!
    let content = try Data(contentsOf: playback)
    precondition(content == Data("movie".utf8))
    let second = await scan.scan(alias, known: [file.id: playback], extensions: ["mkv"])
    precondition(second.additions.isEmpty && second.missing.isEmpty)
    let stamp = try files.attributesOfItem(atPath: real.path)[.modificationDate]!
    try files.removeItem(at: playback)
    try files.setAttributes([.modificationDate: stamp], ofItemAtPath: real.path)
    let deleted = await scan.scan(alias, known: [:], extensions: ["mkv"])
    precondition(deleted.additions.isEmpty && !files.fileExists(atPath: pasted.path))
    var record = DownloadRecord(id: UUID(), item: MediaItem(title: "Episode 1", url: URL(string: "https://example.org/1.mkv")!))
    record.file = "../outside.mkv"
    precondition(storage.url(record) == nil)
    for season in 1...2 {
        record.folders = ["Dexter", "Season " + String(season)].map {
            DownloadFolder(MediaItem(title: $0, url: real.appendingPathComponent($0), kind: .directory))
        }
        for n in 1...12 {
            record.item = MediaItem(title: "Episode " + String(n), url: record.item.url)
            let dest = try storage.destination(for: record)
            precondition(dest.file == "Dexter/Season " + String(season) + "/Episode " + String(n) + ".mkv")
            try Data("movie".utf8).write(to: dest.url)
            record.file = dest.file
            precondition(storage.url(record) == dest.url)
        }
    }
    let collision = try storage.destination(for: record)
    precondition(collision.file == "Dexter/Season 2/Episode 12 (2).mkv")
    try files.createDirectory(at: storage.legacy, withIntermediateDirectories: true)
    let old = storage.legacy.appendingPathComponent(UUID().uuidString + ".mkv")
    try Data("legacy".utf8).write(to: old)
    record.file = old.lastPathComponent
    let fixture = MigrationFixture(storage, [record])
    fixture.run()
    fixture.run()
    let saved = fixture.records[0]
    precondition(saved.id == record.id && saved.item.url == record.item.url && saved.file == collision.file)
    precondition(fixture.moved[old] == collision.url && fixture.error == nil)
    let migrated = try Data(contentsOf: storage.url(saved)!)
    precondition(migrated == Data("legacy".utf8) && !files.fileExists(atPath: old.path))
    precondition(!files.fileExists(atPath: storage.nested.path))
    let nested = storage.nested.appendingPathComponent("Dexter/Season 2/Episode 12.mkv")
    try files.createDirectory(at: nested.deletingLastPathComponent(), withIntermediateDirectories: true)
    try files.copyItem(at: real.appendingPathComponent("Put your media here.txt"),
                       to: storage.nested.appendingPathComponent("Put your media here.txt"))
    try Data("nested".utf8).write(to: nested)
    record.file = "Dexter/Season 2/Episode 12.mkv"
    record.relativeToDocuments = false
    let upgrade = MigrationFixture(storage, [record])
    upgrade.run()
    upgrade.run()
    let moved = storage.url(upgrade.records[0])!
    let bytes = try Data(contentsOf: moved)
    precondition(bytes == Data("nested".utf8) && moved.lastPathComponent == "Episode 12 (3).mkv")
    precondition(!files.fileExists(atPath: storage.nested.path))
    print("PASS: one Files root, nested migration, collision handling and repeat launch")
    print("PASS: legacy UUID migration, preserved stream identity, reference updates and repeat launch")
    print("PASS: Files alias, special characters, deletion with stale listing, 24 organized episodes, collisions")
}
try await testStorage()

SWIFT
} | swift -
