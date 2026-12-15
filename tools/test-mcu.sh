#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
source tools/env.sh
{
    sed '/^enum Catalog {/,$d' Sources/Catalog/Catalog.swift
    cat Sources/Catalog/PosterFamily.swift Sources/Player/EpisodePlaylist.swift
    sed -n '/^struct MCUPackage:/,/^}/p' Sources/Browse/MCUPackage.swift
    cat <<'SWIFT'
enum VLCMediaPlayerState { case stopped, opening, playing, paused }
struct Watchdog {
    var packageBackups: ArraySlice<URL>? = []
    var finished = false, pauseRequested = false
    var partyPausedTime: Double?
    var player = (time: (intValue: 0, unused: 0), unused: 0)
    var lastPosition = 0.0, lastAdvance = 0.0
    var sourceTime = -1
SWIFT
    sed -n '/^    private func packageStalled(/,/^    }$/p' Sources/Player/Playback.swift | sed 's/private func/mutating func/'
    cat <<'SWIFT'
}
var watch = Watchdog()
precondition(!watch.packageStalled(.opening, now: 1))
precondition(watch.packageStalled(.opening, now: 16))
watch.player.time.intValue = 1400
precondition(!watch.packageStalled(.playing, now: 17))
precondition(watch.packageStalled(.playing, now: 33))
precondition(!watch.packageStalled(.paused, now: 60))
watch.lastPosition = 0.99
precondition(!watch.packageStalled(.stopped, now: 70))
enum Catalog {
    static func circleStreamURL(_ url: URL) -> URL { url }
    static func bundled<T: Decodable>(_ name: String, as type: T.Type) -> T? {
        let url = URL(fileURLWithPath: "Sources/Resources/" + name + ".json")
        return try! JSONDecoder().decode(type, from: Data(contentsOf: url))
    }
}
let package = MCUPackage.catalog!
let entries = package.phases.flatMap(\.entries)
precondition(package.phases.map { $0.entries.count } == [9,12,36,2,18,15,9])
precondition(entries.map(\.id) == Array(1...101))
precondition(entries.last!.comingSoon == true && entries.last!.dhkFiles.isEmpty)
let urls = entries.flatMap(\.dhkFiles)
precondition(urls.count == Set(urls).count)
precondition(entries.filter(\.available).count == 93)
for entry in entries where entry.available {
    let primary = [entry.dhkFiles, entry.circleFiles, entry.iccFiles].first { !$0.isEmpty }!
    for (index, url) in primary.enumerated() {
        let expected = [entry.dhkFiles, entry.circleFiles, entry.iccFiles]
            .filter { $0.count == primary.count }.map { $0[index] }
        precondition(MCUPackage.sources[url] == expected)
    }
    precondition(entry.singleVideo?.url == (primary.count == 1 ? primary.first : nil), entry.title)
    let videos = entry.videos
    precondition(videos.map(\.url) == primary)
    precondition(videos.allSatisfy { $0.kind == .video && $0.poster != nil })
    if entry.series == true {
        let first = entry.playable(videos[0])
        precondition(first.episodes?.map(\.url) == primary)
        precondition(EpisodePlaylist.ordered(for: first, among: videos).map(\.url) == primary, entry.title)
    } else { precondition(videos.count == 1) }
}
precondition(entries.filter { !$0.available }.allSatisfy { $0.singleVideo == nil })
print("PASS: direct playback for single videos, episode grids for multiple videos, unavailable cards disabled")
print("PASS: 93 available entries, ordered same-episode fallback, timeouts, pause and EOF")
print("PASS: 101 ordered entries, seven folders, disabled finale, \(urls.count) distinct Dhaka files and ordered episode queues")
SWIFT
} | swift -
