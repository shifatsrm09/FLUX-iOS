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
            var parent = root
            let folders = relative.split(separator: "/").dropLast().map { component in
                parent.appendPathComponent(String(component), isDirectory: true)
                return DownloadFolder(MediaItem(title: String(component), url: parent, kind: .directory))
            }
            changes.additions.append(DownloadRecord(id: UUID(), item: MediaItem(title: url.lastPathComponent, url: url),
                status: "Complete", received: size, expected: size, file: relative, relativeToDocuments: true,
                folders: folders.isEmpty ? nil : folders))
        }
        return changes
    }

    func invalidateListings() { listings.removeAll() }

    #if os(iOS)
    private func coordinatedMove(_ source: URL, to destination: URL) throws {
        try Task.checkCancellation()
        let coordinator = NSFileCoordinator()
        var coordinationError: NSError?
        var moveError: Error?
        coordinator.coordinate(writingItemAt: source, options: .forMoving,
                               writingItemAt: destination, options: [], error: &coordinationError) { from, to in
            do {
                try FileManager.default.moveItem(at: from, to: to)
                coordinator.item(at: from, didMoveTo: to)
            } catch { moveError = error }
        }
        if let error = coordinationError { throw error }
        if let error = moveError { throw error }
        listings.removeAll()
    }

    func moveFile(_ source: URL, to target: URL, documents: URL) throws {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        guard !source.resolvingSymlinksInPath().path.hasPrefix(documents.resolvingSymlinksInPath().path + "/") else { return }
        let values = try source.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true else { throw CocoaError(.fileReadNoPermission) }
        try coordinatedMove(source, to: target)
    }

    func importFolder(_ source: URL, into documents: URL, move: Bool) throws {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        let path = source.resolvingSymlinksInPath().standardizedFileURL.path
        let root = documents.resolvingSymlinksInPath().standardizedFileURL.path
        // Files can also select a folder already inside FLUX.
        guard path != root, !path.hasPrefix(root + "/") else { return }
        guard !root.hasPrefix(path + "/"), source.lastPathComponent != "/" else {
            throw CocoaError(.fileReadNoPermission)
        }
        let target = documents.appendingPathComponent(source.lastPathComponent, isDirectory: true)
        guard !files.fileExists(atPath: target.path) else {
            throw CocoaError(.fileWriteFileExists, userInfo: [NSFilePathErrorKey: target.path])
        }
        if move {
            try coordinatedMove(source, to: target)
            return
        }
        let staging = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? files.removeItem(at: staging) }
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey]
        var pending = [(source, staging)]
        while let (folder, destination) = pending.popLast() {
            try Task.checkCancellation()
            try files.createDirectory(at: destination, withIntermediateDirectories: false)
            let children = try files.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys),
                                                         options: .skipsHiddenFiles)
            for child in children {
                try Task.checkCancellation()
                let values = try child.resourceValues(forKeys: keys)
                guard values.isSymbolicLink != true else { continue }
                let output = destination.appendingPathComponent(child.lastPathComponent)
                if values.isDirectory == true {
                    pending.append((child, output))
                } else if values.isRegularFile == true {
                    // Let Files providers materialize cloud-backed files before copying.
                    var coordinationError: NSError?
                    var copyError: Error?
                    NSFileCoordinator().coordinate(readingItemAt: child, options: [], error: &coordinationError) { url in
                        do { try FileManager.default.copyItem(at: url, to: output) }
                        catch { copyError = error }
                    }
                    if let error = coordinationError { throw error }
                    if let error = copyError { throw error }
                }
            }
        }
        try Task.checkCancellation()
        try files.moveItem(at: staging, to: target)
    }
    #endif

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
