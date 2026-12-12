#!/usr/bin/env bash
# Run the production manifest and model definitions without UIKit or an iOS build.
set -euo pipefail
cd "$(dirname "$0")/.."
source tools/env.sh
{
    sed '/^enum Catalog {/,$d' Sources/Catalog/Catalog.swift
    cat Sources/Library/DownloadManifest.swift
    cat <<'SWIFT'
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
SWIFT
} | swift -
