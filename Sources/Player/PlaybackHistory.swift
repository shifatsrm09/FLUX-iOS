import Foundation

// A server stream and its downloaded copy share the server URL as their key.
// Read older file-based saves too, then consolidate them on the next write.
struct PlaybackHistory {
    let source: URL
    private let keys: [String]

    init(source: URL, local: URL? = nil) {
        self.source = Catalog.circleStreamURL(source)
        var urls = [self.source]
        if let local, local != self.source { urls.append(local) }
        if self.source.host == "15.1.4.2", var parts = URLComponents(url: self.source, resolvingAgainstBaseURL: false) {
            parts.host = "index.circleftp.net"
            if let old = parts.url { urls.append(old) }
        }
        keys = urls.map(\.absoluteString)
    }

    func matches(_ url: URL) -> Bool { keys.contains(url.absoluteString) }

    func value(_ name: String, defaults: UserDefaults = .standard) -> Double {
        let values = defaults.dictionary(forKey: name) as? [String: Double] ?? [:]
        for key in keys {
            if let value = values[key], value.isFinite { return value }
        }
        return 0
    }

    func save(position: Double, duration: Double, finished: Bool, defaults: UserDefaults = .standard) {
        guard defaults.object(forKey: "saveWatchHistory") as? Bool ?? true else { return }
        func write(_ value: Double?, to name: String) {
            var values = defaults.dictionary(forKey: name) as? [String: Double] ?? [:]
            for key in keys { values[key] = nil }
            values[source.absoluteString] = value
            defaults.set(values, forKey: name)
        }
        let complete = finished || position >= 0.97
        write(!complete && position > 0.001 ? position : nil, to: "playbackPositions")
        if duration > 0 { write(duration, to: "playbackDurations") }
        guard complete, let data = defaults.data(forKey: "recentMedia"),
              var recent = try? JSONDecoder().decode([MediaItem].self, from: data),
              recent.contains(where: { matches($0.currentLibraryLocation.url) }) else { return }
        recent.removeAll { matches($0.currentLibraryLocation.url) }
        if let encoded = try? JSONEncoder().encode(recent) {
            defaults.set(encoded, forKey: "recentMedia")
        }
    }
}
