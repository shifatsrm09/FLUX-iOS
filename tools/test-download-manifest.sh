#!/usr/bin/env bash
# Run the production manifest and model definitions without UIKit or an iOS build.
set -euo pipefail
cd "$(dirname "$0")/.."
source tools/env.sh
{
    sed '/^enum Catalog {/,$d' Sources/Catalog/Catalog.swift
    cat Sources/Library/{DownloadManifest,DownloadFolders,LibraryFiles}.swift
    cat Sources/Catalog/PosterFamily.swift
    cat <<'SWIFT'
enum Catalog {
    static let root = MediaItem(title: "Moon Knight", url: URL(string: "https://example.org/moon")!, kind: .directory)
    static func listing(_ item: MediaItem) async throws -> [MediaItem] {
        if item.url == root.url {
            return ["S01", "S02"].map { MediaItem(title: $0, url: root.url.appendingPathComponent($0), kind: .directory) }
        }
        return [root] + ["E01", "E02"].map { MediaItem(title: $0, url: item.url.appendingPathComponent($0 + ".mkv")) }
    }
}
final class CollectionFixture {
    var collecting = false, stopCollecting = false, canModifyLibrary = true
    var collectingFolder: DownloadFolder?
    var error: String?
    var queued: [[String]] = []
    func download(_ item: MediaItem, folders: [DownloadFolder]) {
        precondition(collectingFolder?.id == Catalog.root.url)
        queued.append(folders.map(\.title) + [item.title])
    }
SWIFT
    sed -n '/^    func downloadFolder(/,/^    }$/p' Sources/Library/OfflineLibrary.swift
    cat <<'SWIFT'
}
let collection = CollectionFixture()
await collection.downloadFolder(Catalog.root)
precondition(!collection.collecting && collection.collectingFolder == nil && collection.error == nil)
precondition(collection.queued == [["Moon Knight","S01","E01"],["Moon Knight","S01","E02"],
                                   ["Moon Knight","S02","E01"],["Moon Knight","S02","E02"]])
print("PASS: folder queue preserves season paths, skips cycles and ends collection")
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
SWIFT
} | swift -
