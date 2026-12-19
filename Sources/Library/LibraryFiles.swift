import Foundation

// Directory timestamps only describe direct children. Recheck every known
// directory, including nested folders whose parents have not changed.
actor LibraryFiles {
    private struct Listing {
        let modified: Date?
        var folders: [URL] = []
        var videos: [URL] = []
    }
    private var listings: [URL: Listing] = [:]
    private let files = FileManager.default
    private(set) var directoryReads = 0

    struct Changes {
        var missing = Set<UUID>()
        var additions: [DownloadRecord] = []
    }

    func scan(_ root: URL, known: [UUID: URL], extensions: Set<String>) -> Changes {
        // Build relative paths while walking, independent of /var and /private/var aliases.
        let base = root.resolvingSymlinksInPath().standardizedFileURL
        var pending: [(URL, [String])] = [(base, [])]
        var next: [URL: Listing] = [:]
        var found: [String: (URL, String)] = [:]
        while let (folder, path) = pending.popLast() {
            let modified = (try? files.attributesOfItem(atPath: folder.path))?[.modificationDate] as? Date
            let listing: Listing
            if let cached = listings[folder], let modified, cached.modified == modified {
                listing = cached
                next[folder] = cached
            } else {
                let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey, .isRegularFileKey]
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
                        updated.videos.append(child)
                    }
                }
                listing = updated
                if complete { next[folder] = updated }
            }
            pending += listing.folders.map { ($0, path + [$0.lastPathComponent]) }
            for url in listing.videos {
                let relative = (path + [url.lastPathComponent]).joined(separator: "/")
                found[base.appendingPathComponent(relative).path] = (root.appendingPathComponent(relative), relative)
            }
        }
        listings = next
        var changes = Changes()
        for (id, url) in known {
            let key = url.resolvingSymlinksInPath().standardizedFileURL.path
            if found.removeValue(forKey: key) != nil && files.fileExists(atPath: url.path) { continue }
            // Absence from a listing alone can mean a protected file or a hidden directory.
            do { _ = try files.attributesOfItem(atPath: url.path) }
            catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
                changes.missing.insert(id)
            } catch { continue }
        }
        for (url, relative) in found.values.sorted(by: { $0.0.path < $1.0.path }) {
            // A cached listing can outlive deletion or a Files copy in progress.
            guard let attributes = try? files.attributesOfItem(atPath: url.path),
                  attributes[.type] as? FileAttributeType == .typeRegular,
                  let size = (attributes[.size] as? NSNumber)?.int64Value, size > 0 else { continue }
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
