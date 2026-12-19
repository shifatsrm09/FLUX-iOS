import Foundation

struct DownloadRecord: Codable, Identifiable {
    let id: UUID
    var item: MediaItem
    var status: String = "Queued"
    var received: Int64 = 0
    var expected: Int64 = 0
    var file: String?
    var resumeData: Data?
    var cached: Bool = false
    var preferredFilename: String?
    // true = Files path under Documents, false = managed path under FLUX,
    // nil on a completed file = legacy FLUX Downloads layout.
    var relativeToDocuments: Bool?
    var folders: [DownloadFolder]?
    var ranges: DownloadRanges?

    var statusWithoutTask: String {
        if status == "Pausing" { return "Paused" }
        if status == "Downloading", file == nil { return "Queued" }
        return status
    }
}

// Store metadata privately, separate from the media visible in Files.
struct DownloadManifest {
    let directory: URL
    let recoveryDirectory: URL
    private var primary: URL { directory.appendingPathComponent("downloads.json") }
    private var backup: URL { recoveryDirectory.appendingPathComponent("downloads.backup.json") }

    func load() throws -> (records: [DownloadRecord], notice: String?) {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let original = try readIfPresent(primary)
        if let original, let records = decode(original) { return (records, nil) }

        let copy = try readIfPresent(backup)
        guard original != nil || copy != nil else { return ([], nil) }

        // Preserve every unreadable copy before allowing a replacement write.
        try FileManager.default.createDirectory(at: recoveryDirectory, withIntermediateDirectories: true)
        if let original { try archive(original) }
        let restored = copy.flatMap(decode)
        if let copy, restored == nil { try archive(copy) }

        // An older installation may have no backup yet. One malformed row
        // should not cost the other titles, URLs or paused transfers.
        var records = original.map(salvage) ?? []
        var ids = Set(records.map(\.id))
        let fallback = restored ?? copy.map(salvage) ?? []
        for record in fallback where ids.insert(record.id).inserted {
            records.append(record)
        }
        let notice = records.isEmpty
            ? "Download metadata was unavailable. FLUX will scan for videos. Some names and transfer details may be missing."
            : "FLUX recovered \(records.count) download records. Check Downloads for missing transfers."
        return (records, notice)
    }

    func save(_ records: [DownloadRecord]) throws {
        let data = try JSONEncoder().encode(records)
        try data.write(to: primary, options: .atomic)
        try FileManager.default.createDirectory(at: recoveryDirectory, withIntermediateDirectories: true)
        try data.write(to: backup, options: .atomic)
    }

    private func readIfPresent(_ url: URL) throws -> Data? {
        do { return try Data(contentsOf: url) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            return nil
        }
    }

    private func archive(_ data: Data) throws {
        let name = "damaged-\(UUID().uuidString).json"
        try data.write(to: recoveryDirectory.appendingPathComponent(name), options: .atomic)
    }

    private func decode(_ data: Data) -> [DownloadRecord]? {
        guard let records = try? JSONDecoder().decode([DownloadRecord].self, from: data),
              Set(records.map(\.id)).count == records.count else { return nil }
        return records
    }

    private func salvage(_ data: Data) -> [DownloadRecord] {
        guard let rows = (try? JSONSerialization.jsonObject(with: data)) as? [Any] else { return [] }
        var ids = Set<UUID>()
        let decoder = JSONDecoder()
        return rows.compactMap { row in
            guard let object = row as? [String: Any],
                  let bytes = try? JSONSerialization.data(withJSONObject: object),
                  let record = try? decoder.decode(DownloadRecord.self, from: bytes),
                  ids.insert(record.id).inserted else { return nil }
            return record
        }
    }
}
