import Foundation

struct SyncRow: Codable {
    let k: String
    let t: Int64
    let data: String
    var rev: Int64?
}

struct SyncBatch: Encodable {
    let since: Int64
    let rows: [SyncRow]
}

struct SyncMedia: Codable {
    let type: String
    let url: String
    var title: String?
    var folder: Bool?
    var providerKind: MediaItem.Kind?
    var added: Int64?
    var played: Int64?
    var position: Int64?
    var duration: Int64?
    var deleted: Bool?
}

struct SyncJournal: Codable {
    static let storage = "flux.sync.journal"
    var cursor: Int64 = 0
    var pending: [String: SyncRow] = [:]
    var versions: [String: Int64] = [:]
    var history: [String: String] = [:]

    static func load(_ group: SyncLink) -> Self {
        guard let data = UserDefaults.standard.string(forKey: storage),
              let journal: Self = try? group.cipher.open(data, binding: group.id) else { return Self() }
        return journal
    }

    func save(_ group: SyncLink) throws {
        let data = try group.cipher.seal(self, binding: group.id)
        UserDefaults.standard.set(data, forKey: Self.storage)
    }
}

extension DeviceSync {
    private var recording: Bool { UserDefaults.standard.object(forKey: "saveWatchHistory") as? Bool ?? true }
    private var now: Int64 { Int64(Date().timeIntervalSince1970 * 1000) }

    private func items(_ name: String) -> [MediaItem] {
        guard let data = UserDefaults.standard.data(forKey: name) else { return [] }
        return (try? JSONDecoder().decode([MediaItem].self, from: data)) ?? []
    }

    private func stage(_ record: SyncMedia, _ group: SyncLink, initial: Int64? = nil) throws {
        guard MediaItem.webURL(record.url) != nil else { return }
        let key = group.cipher.recordID(record.type, record.url)
        if initial != nil && journal.versions[key] != nil { return }
        let time = initial ?? max(now, (journal.versions[key] ?? 0) + 1)
        let data = try group.cipher.seal(record, binding: "\(key):\(time)")
        guard data.count <= 18000 else { throw SyncFailure.invalid }
        journal.versions[key] = time
        journal.pending[key] = SyncRow(k: key, t: time, data: data)
        if record.type == "history" { journal.history[key] = record.deleted == true ? nil : record.url }
    }

    // Legacy lists have order but no dates. Give them low timestamps so newer
    // cloud progress and deletions win the first merge.
    func seed(_ group: SyncLink) {
        for name in ["bookmarkedMedia", "recentMedia"] {
            let list = items(name)
            for (index, item) in list.enumerated() {
                let date = Int64(list.count - index)
                if name == "bookmarkedMedia" {
                    bookmark(item, removed: false, initial: date)
                } else if recording {
                    let history = OfflineLibrary.shared.history(for: item.currentLibraryLocation.url)
                    checkpoint(history, title: item.title, position: history.value("playbackPositions"),
                               duration: history.value("playbackDurations"), finished: false, initial: date)
                }
            }
        }
        do { try journal.save(group) } catch { status = "Couldn’t save pending changes." }
    }

    func bookmark(_ item: MediaItem, removed: Bool, initial: Int64? = nil) {
        guard let group = link, !item.url.isFileURL else { return }
        let record = SyncMedia(type: "bookmark", url: item.url.absoluteString, title: item.title,
                               folder: item.kind != .video, providerKind: item.kind, added: initial ?? now, deleted: removed)
        queue(record, group, initial)
    }

    func checkpoint(_ history: PlaybackHistory, title: String, position: Double, duration: Double,
                    finished: Bool, initial: Int64? = nil) {
        guard recording, let group = link, MediaItem.webURL(history.source.absoluteString) != nil,
              position.isFinite, duration.isFinite, duration >= 0, duration < 1e15 else { return }
        let complete = finished || position >= 1
        let offset = Int64(max(0, min(1, position)) * duration)
        let record = SyncMedia(type: "history", url: history.source.absoluteString, title: title,
                               played: initial ?? now, position: complete ? 0 : offset,
                               duration: Int64(duration))
        queue(record, group, initial)
    }

    private func queue(_ record: SyncMedia, _ group: SyncLink, _ initial: Int64?) {
        do {
            try stage(record, group, initial: initial)
            if initial == nil {
                try journal.save(group)
                exchange()
            }
        } catch { status = "Couldn’t queue this item for sync." }
    }

    func historyPreferenceChanged(_ enabled: Bool) {
        guard let group = link else { return }
        if enabled {
            journal.cursor = 0
            seed(group)
        } else {
            for key in journal.history.keys where journal.pending[key] != nil {
                journal.pending[key] = nil
                journal.versions[key] = nil
            }
            try? journal.save(group)
        }
        exchange()
    }

    func clearHistory() {
        guard let group = link else { return }
        do {
            for url in Array(journal.history.values) {
                try stage(SyncMedia(type: "history", url: url, deleted: true), group)
            }
            try journal.save(group)
            exchange()
        } catch { status = "Couldn’t sync history removal." }
    }

    func merge(_ rows: [SyncRow], _ group: SyncLink) throws {
        guard !rows.isEmpty else { return }
        var changes: [(SyncRow, SyncMedia, URL)] = []
        for row in rows where row.t > (journal.versions[row.k] ?? 0) {
            let record: SyncMedia = try group.cipher.open(row.data, binding: "\(row.k):\(row.t)")
            guard ["history", "bookmark"].contains(record.type),
                  group.cipher.recordID(record.type, record.url) == row.k,
                  let url = MediaItem.webURL(record.url) else { throw SyncFailure.invalid }
            if record.type == "history" && !recording { continue }
            changes.append((row, record, url))
        }
        let defaults = UserDefaults.standard
        for kind in ["bookmark", "history"] {
            let updates = changes.filter { $0.1.type == kind }
            guard !updates.isEmpty else { continue }
            let history = kind == "history"
            let name = history ? "recentMedia" : "bookmarkedMedia"
            var list = items(name)
            func identity(_ item: MediaItem) -> String {
                let url = history ? OfflineLibrary.shared.history(for: item.currentLibraryLocation.url).source : item.url
                return group.cipher.recordID(kind, url.absoluteString)
            }
            let changed = Set(updates.map { $0.0.k })
            var existing: [String: MediaItem] = [:]
            list.removeAll { item in
                let key = identity(item)
                guard changed.contains(key) else { return false }
                existing[key] = item
                return true
            }
            for (row, record, url) in updates {
                let deleted = record.deleted == true
                if history {
                    let duration = deleted ? 0 : max(0, Double(record.duration ?? 0))
                    let fraction = duration > 0 ? Double(record.position ?? 0) / duration : 0
                    let source = PlaybackHistory(source: url)
                    source.save(position: fraction, duration: duration, finished: false, defaults: defaults)
                    if deleted {
                        var values = defaults.dictionary(forKey: "playbackDurations") ?? [:]
                        values[source.source.absoluteString] = nil
                        defaults.set(values, forKey: "playbackDurations")
                    }
                    journal.history[row.k] = deleted ? nil : record.url
                }
                let position = record.position ?? 0
                let duration = record.duration ?? 0
                let resumable = position > 0 && (duration <= 0 || position < duration)
                if !deleted && (!history || resumable) {
                    var mediaKind: MediaItem.Kind = record.folder == true ? .directory : .video
                    if !history {
                        if let provider = record.providerKind { mediaKind = provider }
                        else if url.host == "10.16.100.244", url.pathExtension == "php" { mediaKind = .icc }
                        else if url.host == "new.circleftp.net", url.path.hasPrefix("/api/posts/") { mediaKind = .circlePost }
                    }
                    let item = existing[row.k] ?? MediaItem(title: record.title ?? url.lastPathComponent,
                                                             url: url, kind: mediaKind)
                    list.insert(item, at: 0)
                }
                journal.versions[row.k] = row.t
                journal.pending[row.k] = nil
            }
            // Avoid reordering local-only downloads against one another.
            let ranked = list.map { ($0, journal.versions[identity($0)] ?? Int64.max) }
            list = ranked.sorted { $0.1 > $1.1 }.map { $0.0 }
            if history { list = Array(list.prefix(30)) }
            defaults.set(try JSONEncoder().encode(list), forKey: name)
        }
        journal.cursor = rows.compactMap(\.rev).max() ?? journal.cursor
    }
}
