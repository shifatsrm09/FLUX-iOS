import Foundation

// Directory timestamps only describe direct children. Recheck every known
// directory, including nested folders whose parents have not changed.
actor LibraryFiles {
    private struct Listing {
        let modified: Date?
        var folders: [URL] = []
        var videos: [URL: Int64] = [:]
    }
    private var listings: [URL: Listing] = [:]
    private let files = FileManager.default
    private(set) var directoryReads = 0

    struct Changes {
        var missing = Set<UUID>()
        var additions: [DownloadRecord] = []
    }

    func scan(_ root: URL, known: [UUID: URL], extensions: Set<String>) -> Changes {
        var pending = [root]
        var next: [URL: Listing] = [:]
        var found: [String: (URL, Int64)] = [:]
        while let folder = pending.popLast() {
            let modified = (try? files.attributesOfItem(atPath: folder.path))?[.modificationDate] as? Date
            let listing: Listing
            if let cached = listings[folder], let modified, cached.modified == modified {
                listing = cached
                next[folder] = cached
            } else {
                let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey, .isRegularFileKey, .fileSizeKey]
                guard let children = try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys),
                                                                  options: .skipsHiddenFiles) else { continue }
                directoryReads += 1
                var updated = Listing(modified: modified)
                var complete = true
                for child in children {
                    guard let values = try? child.resourceValues(forKeys: keys) else { complete = false; continue }
                    if values.isSymbolicLink == true { continue }
                    if values.isDirectory == true { updated.folders.append(child) }
                    else if values.isRegularFile == true && extensions.contains(child.pathExtension.lowercased()) {
                        updated.videos[child] = Int64(values.fileSize ?? 0)
                    }
                }
                listing = updated
                if complete { next[folder] = updated }
            }
            pending += listing.folders
            for (url, size) in listing.videos { found[url.standardizedFileURL.path] = (url, size) }
        }
        listings = next
        var changes = Changes()
        for (id, url) in known {
            if found.removeValue(forKey: url.standardizedFileURL.path) != nil { continue }
            // Absence from a listing alone can mean a protected file or a hidden directory.
            do { _ = try files.attributesOfItem(atPath: url.path) }
            catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
                changes.missing.insert(id)
            } catch { continue }
        }
        for (url, size) in found.values.sorted(by: { $0.0.path < $1.0.path }) {
            let relative = url.pathComponents.dropFirst(root.pathComponents.count).joined(separator: "/")
            changes.additions.append(DownloadRecord(id: UUID(), item: MediaItem(title: url.lastPathComponent, url: url),
                status: "Complete", received: size, expected: size, file: relative, relativeToDocuments: true))
        }
        return changes
    }

    func stage(_ source: URL, at temporary: URL) throws -> Int64 {
        #if os(iOS)
        let accessed = source.startAccessingSecurityScopedResource()
        defer { if accessed { source.stopAccessingSecurityScopedResource() } }
        #endif
        do {
            try files.copyItem(at: source, to: temporary)
            return (try files.attributesOfItem(atPath: temporary.path)[.size] as? NSNumber)?.int64Value ?? 0
        } catch {
            try? files.removeItem(at: temporary)
            throw error
        }
    }
}
