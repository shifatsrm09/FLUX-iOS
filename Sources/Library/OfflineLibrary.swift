import Foundation
import Combine
import UIKit

// URLSession calls its delegate on OperationQueue.main. Keep the temporary
// download move synchronous: the file expires when the callback returns.
@MainActor
final class OfflineLibrary: NSObject, ObservableObject, @preconcurrency URLSessionDownloadDelegate {
    static let shared = OfflineLibrary(storage: MediaStorage(documents: .documentsDirectory))
    @Published private(set) var records: [DownloadRecord] = []
    @Published private(set) var items: [MediaItem] = []
    @Published var error: String?
    @Published private(set) var collecting = false

    private(set) var collectingFolder: DownloadFolder?
    @Published private(set) var importingFolder: String?
    private var folderImport: Task<Void, Never>?
    private let worker = LibraryFiles()
    private var scanning = false
    private var scanAgain = false
    private var localIndex: [UUID: MediaItem] = [:]
    private(set) var itemsRevision = 0
    private(set) var localURLs = Set<URL>()
    private let files = FileManager.default
    private let storage: MediaStorage
    private var directory: URL { storage.documents }
    private let manifest: DownloadManifest
    private var restoringTasks = true
    private var stopCollecting = false
    private var discoveryURL: URL {
        manifest.recoveryDirectory.appendingPathComponent("folder-queue.json")
    }
    private var backgroundTime: UIBackgroundTaskIdentifier = .invalid

    private func beginDiscoveryTime() {
        backgroundTime = UIApplication.shared.beginBackgroundTask(withName: "Queue folder downloads") { [weak self] in
            self?.endDiscoveryTime()
        }
    }

    private func endDiscoveryTime() {
        guard backgroundTime != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTime)
        backgroundTime = .invalid
    }

    private func checkpoint(_ plan: FolderDiscovery?) throws {
        guard let plan else {
            if files.fileExists(atPath: discoveryURL.path) { try files.removeItem(at: discoveryURL) }
            return
        }
        try files.createDirectory(at: manifest.recoveryDirectory, withIntermediateDirectories: true)
        try JSONEncoder().encode(plan).write(to: discoveryURL, options: .atomic)
    }

    private func restoreDiscovery() {
        guard !collecting, files.fileExists(atPath: discoveryURL.path) else { return }
        do {
            let plan = try JSONDecoder().decode(FolderDiscovery.self, from: Data(contentsOf: discoveryURL))
            Task { await collect(plan) }
        } catch { self.error = "Couldn’t restore folder downloads. \(error.localizedDescription)" }
    }
    private let ranges = RangeTransfers()
    private var probes: [UUID: Task<Void, Never>] = [:]
    private var session: URLSession!
    private var tasks: [UUID: URLSessionDownloadTask] = [:]
    private var backgroundCompletion: (() -> Void)?

    func handleBackgroundEvents(completion: @escaping () -> Void) {
        if session == nil { openLibrary() }
        guard session != nil else { completion(); return }
        backgroundCompletion = completion
        finishBackgroundEvents()
    }
    var activeDownloadCount: Int {
        var roots = Set<URL>()
        if let collectingFolder { roots.insert(collectingFolder.id) }
        for record in records where record.file == nil && record.status == "Downloading" {
            roots.insert(record.folders?.first?.id ?? record.item.url)
        }
        return roots.count
    }
    var storageBytes: Int64 { records.filter { $0.file != nil }.reduce(0) { $0 + $1.received } }

    private init(storage: MediaStorage) {
        self.storage = storage
        manifest = DownloadManifest(
            directory: URL.applicationSupportDirectory.appendingPathComponent("Downloads", isDirectory: true),
            recoveryDirectory: URL.applicationSupportDirectory.appendingPathComponent("Download Recovery", isDirectory: true)
        )
        super.init()
        openLibrary()
    }

    private func openLibrary() {
        do {
            try storage.prepare()
            try files.createDirectory(at: manifest.directory, withIntermediateDirectories: true)
            let old = storage.legacy.appendingPathComponent("downloads.json")
            let primary = manifest.directory.appendingPathComponent("downloads.json")
            if files.fileExists(atPath: old.path), !files.fileExists(atPath: primary.path) {
                try storage.validate(old)
                try files.moveItem(at: old, to: primary)
            }
            let loaded = try manifest.load()
            records = loaded.records
            error = loaded.notice
            migrateFiles()
        } catch {
            // Never reconcile an empty snapshot with background tasks or save
            // it over a manifest that is temporarily inaccessible.
            self.error = "Couldn't open downloads. Reopen Library to retry. \(error.localizedDescription)"
            return
        }
        let configuration = URLSessionConfiguration.background(withIdentifier: "com.flux.ios.downloads")
        configuration.sessionSendsLaunchEvents = true
        configuration.isDiscretionary = false
        // Submit the entire queue to iOS. The connection limit belongs to
        // URLSession so scheduling doesn't require FLUX to wake for every pair.
        configuration.httpMaximumConnectionsPerHost = 6
        // Each new request applies the current cellular preference.
        configuration.allowsCellularAccess = true
        session = URLSession(configuration: configuration, delegate: self, delegateQueue: .main)
        session.getAllTasks { [weak self] existing in
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                for task in existing {
                    if let (generation, slot) = RangeTransfers.identity(task) {
                        if let download = task as? URLSessionDownloadTask,
                           self.records.contains(where: { $0.ranges?.generation == generation && $0.status == "Downloading" }),
                           task.state == .running || task.state == .suspended {
                            self.ranges.attach(download, id: generation, slot: slot)
                        } else { task.cancel() }
                        continue
                    }
                    guard let id = task.taskDescription.flatMap(UUID.init(uuidString:)),
                          let download = task as? URLSessionDownloadTask else { continue }
                    guard self.records.contains(where: {
                        $0.id == id && $0.file == nil && ["Downloading", "Queued"].contains($0.status)
                    }) else {
                        task.cancel()
                        continue
                    }
                    guard download.state == .running || download.state == .suspended else { continue }
                    if let active = self.tasks[id], active.taskIdentifier != download.taskIdentifier {
                        download.cancel()
                        continue
                    }
                    self.tasks[id] = download
                    if download.state == .suspended { download.resume() }
                }
                for index in self.records.indices {
                    let record = self.records[index]
                    if self.tasks[record.id] != nil {
                        self.records[index].status = "Downloading"
                    } else if record.status != record.statusWithoutTask {
                        self.records[index].status = record.statusWithoutTask
                    }
                }
                self.restoringTasks = false
                self.save()
                self.startQueued()
                self.restoreDiscovery()
                self.finishBackgroundEvents()
            }
        }
        refreshItems()
        reloadLibrary()
    }

    func download(_ item: MediaItem, cached: Bool = false, folders: [DownloadFolder]? = nil) {
        guard canModifyLibrary, item.kind == .video, !item.url.isFileURL else { return }
        guard item.url.pathExtension.lowercased() != "m3u8" else {
            error = "Playlist streams can be played online. Choose a video file for offline downloading."
            return
        }
        if let index = downloadIndex(for: item.url) {
            // Files may have removed the video since the last Library scan.
            let missing = reconcileDownload(at: index)
            // A previously downloaded season can become part of its parent series.
            if let folders, let root = folders.first,
               records[index].folders?.first.map({ old in
                   old.id != root.id && folders.contains { $0.id == old.id }
               }) ?? true {
                records[index].folders = folders
                records[index].cached = false
                organizeExistingFile(at: index)
                save()
            } else if !cached && records[index].cached {
                records[index].cached = false
                save()
            }
            if missing { refreshItems() }
            if records[index].file == nil { resume(records[index].id) }
            return
        }
        let record = DownloadRecord(id: UUID(), item: item, cached: cached, folders: folders)
        records.append(record)
        save()
        // Folder downloads already parallelize across files. Don't compete with
        // the VLC stream for viewing cache downloads.
        if !cached && folders == nil && !restoringTasks {
            let id = record.id
            let cellular = UserDefaults.standard.bool(forKey: "cellularDownloads")
            records[records.count - 1].status = "Downloading"
            probes[id] = Task {
                let plan = await DownloadRanges.probe(item.url, cellular: cellular)
                guard !Task.isCancelled, let index = records.firstIndex(where: { $0.id == id }) else { return }
                probes[id] = nil
                // Joining needs space for the parts and final file concurrently.
                if let plan, let space = try? files.attributesOfFileSystem(forPath: directory.path),
                   let free = space[.systemFreeSize] as? NSNumber, plan.size < free.int64Value / 2 {
                    records[index].ranges = plan
                }
                resume(id)
            }
        } else {
            resume(record.id)
        }
    }

    func resume(_ id: UUID) {
        guard tasks[id] == nil, let index = records.firstIndex(where: { $0.id == id }), records[index].file == nil else { return }
        guard !restoringTasks else {
            records[index].status = "Queued"
            save()
            return
        }
        guard probes[id] == nil else { return }
        if let plan = records[index].ranges {
            records[index].status = "Downloading"
            records[index].expected = plan.size
            save()
            startRanges(at: index, plan: plan)
            return
        }
        let task: URLSessionDownloadTask
        if let data = records[index].resumeData {
            task = session.downloadTask(withResumeData: data)
        } else {
            var request = URLRequest(url: records[index].item.url)
            request.allowsCellularAccess = UserDefaults.standard.bool(forKey: "cellularDownloads")
            task = session.downloadTask(with: request)
        }
        task.taskDescription = id.uuidString
        tasks[id] = task
        records[index].status = "Downloading"
        records[index].resumeData = nil
        save()
        task.resume()
    }

    func pause(_ id: UUID) {
        guard let index = records.firstIndex(where: { $0.id == id }) else { return }
        if probes[id] != nil || records[index].ranges != nil {
            probes.removeValue(forKey: id)?.cancel()
            if let plan = records[index].ranges {
                guard records[index].status == "Downloading", !ranges.isJoining(plan) else { return }
                ranges.stop(plan)
                records[index].received = plan.completed(in: manifest.directory).reduce(0) { $0 + Int64(plan.range($1).count) }
            }
            records[index].status = "Paused"
            save()
            finishBackgroundEvents()
            return
        }
        if records[index].status == "Queued", tasks[id] == nil {
            records[index].status = "Paused"
            save()
            return
        }
        guard let task = tasks[id], records[index].status == "Downloading" else { return }
        snapshotTransfer(at: index)
        records[index].status = "Pausing"
        save()
        let identifier = task.taskIdentifier
        task.cancel { [weak self] data in
            DispatchQueue.main.async {
                guard let self, self.tasks[id]?.taskIdentifier == identifier,
                      let index = self.records.firstIndex(where: { $0.id == id }),
                      self.records[index].status == "Pausing" else { return }
                self.tasks[id] = nil
                self.records[index].resumeData = data
                self.records[index].status = "Paused"
                self.save()
                self.startQueued()
            }
        }
    }

    func cancelDownload(_ id: UUID) {
        // A completion can arrive between the row rendering and the tap.
        guard records.contains(where: { $0.id == id && $0.file == nil }) else { return }
        remove(id)
    }

    func remove(_ id: UUID) {
        guard let record = records.first(where: { $0.id == id }) else { return }
        if let url = localURL(record), Playback.shared.currentURL == url {
            error = "Close this video before deleting it."
            return
        }
        do {
            if let url = localURL(record) {
                try storage.validate(url)
                do {
                    let attributes = try files.attributesOfItem(atPath: url.path)
                    guard attributes[.type] as? FileAttributeType == .typeRegular else {
                        throw CocoaError(.fileWriteNoPermission)
                    }
                    try files.removeItem(at: url)
                } catch let error as CocoaError where error.code == .fileNoSuchFile || error.code == .fileReadNoSuchFile {
                    // Already removed through Files.
                }
                storage.pruneEmptyParents(of: url, under: directory)
            }
            probes.removeValue(forKey: id)?.cancel()
            if let plan = record.ranges {
                ranges.stop(plan)
                plan.clean(in: manifest.directory)
            }
            tasks.removeValue(forKey: id)?.cancel()
            finishBackgroundEvents()
            records.removeAll { $0.id == id }
            if let url = localURL(record) { updateReferences(from: url, to: nil, title: nil) }
            save()
            refreshItems()
        } catch { self.error = error.localizedDescription }
    }

    func episodeContext(for item: MediaItem) -> EpisodeContext {
        EpisodeContext(item, records: records, local: localIndex)
    }

    func localItem(_ id: UUID) -> MediaItem? {
        localIndex[id]
    }

    func remove(_ ids: Set<UUID>) {
        for id in ids { remove(id) }
        startQueued()
    }

    func rename(_ id: UUID, to newTitle: String) {
        let trimmed = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let index = records.firstIndex(where: { $0.id == id }) else { return }
        guard !trimmed.isEmpty, trimmed != ".", trimmed != "..",
              !trimmed.contains("/"), !trimmed.contains("\\"), !trimmed.hasPrefix("."),
              !trimmed.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else {
            error = "Enter a file name without slashes or control characters."
            return
        }
        let old = records[index]
        let ext = (old.file.map { URL(fileURLWithPath: $0).pathExtension } ?? old.item.url.pathExtension)
        let filename = trimmed.lowercased().hasSuffix("." + ext.lowercased()) || ext.isEmpty ? trimmed : trimmed + "." + ext
        guard filename.utf8.count <= 240 else { error = "This file name is too long."; return }
        let previous = localURL(old)
        let destination = (previous?.deletingLastPathComponent() ?? directory).appendingPathComponent(filename)
        guard !records.contains(where: { $0.id != id && ($0.file?.lowercased() == filename.lowercased() || $0.preferredFilename?.lowercased() == filename.lowercased()) }),
              previous == destination || !files.fileExists(atPath: destination.path) else {
            error = "A file with this name already exists. Choose another name."
            return
        }
        if let previous, Playback.shared.currentURL == previous {
            error = "Close this video before renaming it."
            return
        }
        do {
            if let previous, previous != destination {
                try storage.validate(previous)
                try storage.validate(destination)
                try files.moveItem(at: previous, to: destination)
            }
        } catch { self.error = "Couldn’t rename this file. \(error.localizedDescription)"; return }
        var updatedItem = MediaItem(
            title: filename,
            url: old.item.url.isFileURL ? destination : old.item.url,
            kind: old.item.kind,
            poster: old.item.poster,
            posterTitle: old.item.posterTitle,
            detail: old.item.detail
        )
        updatedItem.episodes = old.item.episodes
        updatedItem.artworkParents = old.item.artworkParents
        updatedItem.artworkSource = old.item.artworkSource
        records[index].item = updatedItem
        records[index].preferredFilename = filename
        if let file = old.file {
            records[index].file = ((file as NSString).deletingLastPathComponent as NSString).appendingPathComponent(filename)
        }
        if let previous { updateReferences(from: previous, to: destination, title: filename) }
        save()
        refreshItems()
    }

    private func updateReferences(from oldURL: URL, to newURL: URL?, title: String?) {
        for key in ["playbackPositions", "playbackDurations"] {
            var values = UserDefaults.standard.dictionary(forKey: key) as? [String: Double] ?? [:]
            let old = values.removeValue(forKey: oldURL.absoluteString)
            if let newURL, let old { values[newURL.absoluteString] = old }
            UserDefaults.standard.set(values, forKey: key)
        }
        for key in ["recentMedia", "bookmarkedMedia"] {
            guard let data = UserDefaults.standard.data(forKey: key),
                  let media = try? JSONDecoder().decode([MediaItem].self, from: data) else { continue }
            let updated = media.compactMap { item -> MediaItem? in
                guard item.currentLibraryLocation.url == oldURL || item.url == oldURL else { return item }
                guard let newURL else { return nil }
                return MediaItem(title: title ?? item.title, url: newURL, kind: item.kind, poster: item.poster, posterTitle: item.posterTitle, detail: item.detail, episodes: item.episodes, artworkSource: item.artworkSource, artworkParents: item.artworkParents)
            }
            if let encoded = try? JSONEncoder().encode(updated) { UserDefaults.standard.set(encoded, forKey: key) }
        }
    }

    private var canModifyLibrary: Bool {
        guard session != nil else {
            error = "Downloads are unavailable. Reopen Library to retry."
            return false
        }
        return true
    }

    /// Retry an unavailable manifest before scanning files added through Files.
    func reloadLibrary() {
        guard session != nil else { openLibrary(); return }
        guard !scanning else { scanAgain = true; return }
        scanning = true
        Task {
            repeat {
                scanAgain = false
                let revision = itemsRevision
                let known = localIndex.mapValues(\.url)
                let changes = await worker.scan(storage.documents, known: known, extensions: Catalog.videoExtensions)
                // A rename, import or completion during enumeration invalidates the snapshot.
                guard revision == itemsRevision else { scanAgain = true; continue }
                if !changes.additions.isEmpty || !changes.missing.isEmpty {
                    var updated = records
                    updated.removeAll { changes.missing.contains($0.id) && $0.item.url.isFileURL }
                    for index in updated.indices where changes.missing.contains(updated[index].id) && tasks[updated[index].id] == nil {
                        markMissing(&updated[index])
                    }
                    updated += changes.additions
                    records = updated
                    refreshItems()
                    save()
                }
            } while scanAgain
            scanning = false
        }
    }

    private func downloadIndex(for url: URL) -> Int? {
        if url.isFileURL { return records.firstIndex { localURL($0) == url } }
        let normalized = Catalog.circleStreamURL(url)
        return records.firstIndex { Catalog.circleStreamURL($0.item.url) == normalized }
    }

    func playbackKeys(for item: MediaItem, history: PlaybackHistory) -> (scope: String, video: String) {
        let record = downloadIndex(for: item.url).map { records[$0] }
        var metadata = item
        if let record {
            metadata.detail = metadata.detail ?? record.item.detail
            metadata.posterTitle = metadata.posterTitle ?? record.item.posterTitle
        }
        return (PlaybackPreferences.key(for: metadata, source: history.source, localID: record?.id),
                PlaybackPreferences.videoID(history.source, localID: record?.id))
    }

    func history(for url: URL) -> PlaybackHistory {
        guard let index = downloadIndex(for: url), !records[index].item.url.isFileURL else {
            return PlaybackHistory(source: url)
        }
        let record = records[index]
        return PlaybackHistory(source: record.item.url, local: localURL(record))
    }

    func cachedItem(_ item: MediaItem) -> MediaItem {
        guard let index = downloadIndex(for: item.url),
              let url = localURL(records[index]), files.fileExists(atPath: url.path) else { return item }
        var local = MediaItem(title: item.title, url: url, poster: item.poster, posterTitle: item.posterTitle, detail: item.detail)
        local.episodes = item.episodes ?? records[index].item.episodes
        local.artworkSource = item.url
        local.artworkParents = item.artworkParents ?? records[index].item.artworkParents
        return local
    }

    func clearCache() {
        for id in records.filter(\.cached).map(\.id) { remove(id) }
    }

    func cancelFolderImport() { folderImport?.cancel() }

    func importFolder(_ source: URL, move: Bool = false) {
        guard canModifyLibrary, folderImport == nil else { return }
        importingFolder = source.lastPathComponent
        folderImport = Task {
            defer {
                importingFolder = nil
                folderImport = nil
            }
            do {
                // Keep long copies off the actor that handles normal Library scans.
                try await LibraryFiles().importFolder(source, into: directory, move: move)
                await worker.invalidateListings()
                reloadLibrary()
            } catch is CancellationError {
                return
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    func importFiles(_ urls: [URL], move: Bool = false) {
        guard canModifyLibrary else { return }
        Task {
            for url in urls where Catalog.videoExtensions.contains(url.pathExtension.lowercased()) {
                let id = UUID()
                if url.standardizedFileURL.path.hasPrefix(storage.documents.standardizedFileURL.path + "/") {
                    reloadLibrary()
                    continue
                }
                if move {
                    do {
                        let item = MediaItem(title: url.lastPathComponent, url: url)
                        let target = try storage.destination(for: DownloadRecord(id: id, item: item))
                        try await worker.moveFile(url, to: target.url, documents: directory)
                        reloadLibrary()
                    } catch { self.error = error.localizedDescription }
                    continue
                }
                let temporary = directory.appendingPathComponent("." + id.uuidString + ".partial")
                do {
                    let size = try await worker.stage(url, at: temporary)
                    // Same-directory rename and metadata commit cannot interleave with a scan result.
                    let item = MediaItem(title: url.lastPathComponent, url: url)
                    let target = try storage.destination(for: DownloadRecord(id: id, item: item))
                    try files.moveItem(at: temporary, to: target.url)
                    records.append(DownloadRecord(id: id, item: MediaItem(title: target.url.lastPathComponent, url: target.url),
                                                  status: "Complete", received: size, expected: size, file: target.file,
                                                  relativeToDocuments: true))
                    save()
                    refreshItems()
                } catch {
                    try? files.removeItem(at: temporary)
                    self.error = error.localizedDescription
                }
            }
        }
    }

    func downloadFolder(_ root: MediaItem) async {
        await collect(FolderDiscovery(root))
    }

    private func collect(_ initial: FolderDiscovery) async {
        guard canModifyLibrary, !collecting else { return }
        var plan = initial
        collectingFolder = DownloadFolder(plan.root)
        collecting = true
        stopCollecting = false
        beginDiscoveryTime()
        defer {
            endDiscoveryTime()
            collectingFolder = nil
            collecting = false
        }
        do {
            try checkpoint(plan)
            while !stopCollecting, let node = plan.pending.popLast() {
                try Task.checkCancellation()
                guard !plan.visited.contains(node.item.url) else { continue }
                if node.item.kind == .video {
                    plan.visited.insert(node.item.url)
                    download(node.item, folders: node.parents)
                } else {
                    let children = try await Catalog.listing(node.item)
                    guard !stopCollecting else { break }
                    plan.expand(node, children: children)
                }
                if !plan.pending.isEmpty { try checkpoint(plan) }
                await Task.yield()
            }
            try checkpoint(nil)
        } catch {
            if !stopCollecting {
                self.error = "Folder download interrupted. Queued videos were kept. \(error.localizedDescription)"
            }
        }
    }

    func stopFolderCollection() {
        stopCollecting = true
        do { try checkpoint(nil) } catch { self.error = error.localizedDescription }
    }

    private func startQueued() {
        guard !restoringTasks else { return }
        for record in records where record.status == "Queued" {
            resume(record.id)
        }
    }

    // Only visible transfer rows sample URLSession. Persist bytes at state transitions.
    func transferBytes(_ record: DownloadRecord) -> (received: Int64, expected: Int64) {
        if let plan = record.ranges, record.status == "Downloading" {
            return (ranges.progress(plan), plan.size)
        }
        guard let task = tasks[record.id], task.countOfBytesReceived > 0 else {
            return (record.received, record.expected)
        }
        return (task.countOfBytesReceived, task.countOfBytesExpectedToReceive)
    }

    private func snapshotTransfer(at index: Int) {
        var record = records[index]
        let bytes = transferBytes(record)
        record.received = bytes.received
        record.expected = bytes.expected
        records[index] = record
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        if let (generation, slot) = RangeTransfers.identity(downloadTask) {
            guard let i = records.firstIndex(where: { $0.ranges?.generation == generation && $0.status == "Downloading" }),
                  let plan = records[i].ranges,
                  restoringTasks || ranges.active(downloadTask, id: generation, slot: slot) else { return }
            do {
                try ranges.accept(downloadTask, plan: plan, slot: slot, location: location, directory: manifest.directory)
                if !restoringTasks { startRanges(at: i, plan: plan) }
            } catch { fallbackToSingle(at: i, plan: plan) }
            return
        }
        guard let index = index(downloadTask) else { return }
        guard let response = downloadTask.response as? HTTPURLResponse,
              (200..<300).contains(response.statusCode),
              !["text/html", "application/json"].contains(response.mimeType ?? "") else {
            records[index].status = "Failed"
            save()
            return
        }
        finishFile(at: index, location: location)
    }

    private func startRanges(at index: Int, plan: DownloadRanges) {
        ranges.start(plan, url: records[index].item.url, session: session, directory: manifest.directory,
                     cellular: UserDefaults.standard.bool(forKey: "cellularDownloads")) { [weak self] result in
            guard let self, let i = self.records.firstIndex(where: { $0.ranges?.generation == plan.generation }) else { return }
            self.ranges.stop(plan)
            self.records[i].ranges = nil
            switch result {
            case .success(let url): self.finishFile(at: i, location: url)
            case .failure(let error):
                self.records[i].status = "Failed"
                self.error = error.localizedDescription
                self.save()
            }
            plan.clean(in: self.manifest.directory)
            self.finishBackgroundEvents()
        }
    }

    private func fallbackToSingle(at index: Int, plan: DownloadRanges) {
        ranges.stop(plan)
        plan.clean(in: manifest.directory)
        records[index].ranges = nil
        records[index].received = 0
        records[index].expected = 0
        resume(records[index].id)
    }

    private func finishFile(at index: Int, location: URL) {
        do {
            let target = try storage.destination(for: records[index])
            let bytes = (try files.attributesOfItem(atPath: location.path)[.size] as? NSNumber)?.int64Value ?? 0
            guard bytes > 0 else { throw CocoaError(.fileReadCorruptFile) }
            try files.moveItem(at: location, to: target.url)
            records[index].file = target.file
            records[index].relativeToDocuments = true
            records[index].received = bytes
            records[index].expected = records[index].received
            records[index].status = "Complete"
            records[index].resumeData = nil
            enforceCacheLimit()
        } catch {
            records[index].status = "Failed"
            self.error = error.localizedDescription
        }
        save()
        refreshItems()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let (generation, slot) = RangeTransfers.identity(task) {
            if error != nil, ranges.active(task, id: generation, slot: slot),
               let i = records.firstIndex(where: { $0.ranges?.generation == generation }),
               let plan = records[i].ranges { fallbackToSingle(at: i, plan: plan) }
            return
        }
        guard let index = index(task) else { return }
        if records[index].file == nil { snapshotTransfer(at: index) }
        // The pause callback owns the resume data and releases this slot.
        if records[index].status == "Pausing" {
            // After a relaunch the original cancellation closure no longer exists.
            if restoringTasks {
                tasks[records[index].id] = nil
                records[index].resumeData = (error as NSError?)?.userInfo[NSURLSessionDownloadTaskResumeData] as? Data
                records[index].status = "Paused"
                save()
            }
            return
        }
        tasks[records[index].id] = nil
        if let error, records[index].file == nil, records[index].status != "Paused" {
            records[index].resumeData = (error as NSError).userInfo[NSURLSessionDownloadTaskResumeData] as? Data
            if restoringTasks && (error as? URLError)?.code == .cancelled && records[index].status == "Downloading" {
                records[index].status = "Queued"
            } else {
                records[index].status = "Failed"
                self.error = "\(records[index].item.title): \(error.localizedDescription)"
            }
        }
        save()
        startQueued()
    }

    private var eventsDelivered = false

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        eventsDelivered = true
        finishBackgroundEvents()
    }

    private func finishBackgroundEvents() {
        guard eventsDelivered, !restoringTasks, !ranges.assembling, let completion = backgroundCompletion else { return }
        eventsDelivered = false
        backgroundCompletion = nil
        completion()
    }

    private func index(_ task: URLSessionTask) -> Int? {
        guard let id = task.taskDescription.flatMap(UUID.init(uuidString:)) else { return nil }
        // Restored transfers can deliver events before getAllTasks completes.
        if let active = tasks[id] {
            guard active.taskIdentifier == task.taskIdentifier else { return nil }
        } else if !restoringTasks {
            return nil
        } else {
            guard records.contains(where: { $0.id == id && ["Downloading", "Queued", "Pausing"].contains($0.status) }) else { return nil }
        }
        return records.firstIndex { $0.id == id }
    }

    private func localURL(_ record: DownloadRecord) -> URL? {
        storage.url(record)
    }

    // A cached episode or a previously downloaded season may be promoted
    // to a series. Move the existing file rather than downloading it twice.
    private func organizeExistingFile(at index: Int) {
        let record = records[index]
        guard let source = localURL(record), !record.item.url.isFileURL,
              source != Playback.shared.currentURL else { return }
        do {
            try storage.validate(source)
            let attributes = try files.attributesOfItem(atPath: source.path)
            guard attributes[.type] as? FileAttributeType == .typeRegular else { return }
            let target = try storage.destination(for: record)
            guard source.deletingLastPathComponent() != target.url.deletingLastPathComponent() else { return }
            try files.moveItem(at: source, to: target.url)
            records[index].file = target.file
            records[index].relativeToDocuments = true
            updateReferences(from: source, to: target.url, title: nil)
            refreshItems()
        } catch {
            self.error = "Kept \(record.item.title) in its original location. \(error.localizedDescription)"
        }
    }

    private func migrateFiles() {
        var migrated = records
        var changed = false
        for i in migrated.indices {
            let record = migrated[i]
            guard let path = record.file else { continue }
            // Old managed files were relative to "FLUX Downloads". Files imports
            // were already relative to Documents and must stay where the user put them.
            if record.relativeToDocuments == nil {
                migrated[i].relativeToDocuments = true
                migrated[i].file = storage.legacy.lastPathComponent + "/" + path
                changed = true
            }
            guard let source = storage.url(migrated[i]) else { continue }
            var result = source
            if record.relativeToDocuments != true && files.fileExists(atPath: source.path) {
                do {
                    try storage.validate(source)
                    let attributes = try files.attributesOfItem(atPath: source.path)
                    guard attributes[.type] as? FileAttributeType == .typeRegular else { continue }
                    let target = try storage.destination(for: record)
                    try files.moveItem(at: source, to: target.url)
                    migrated[i].file = target.file
                    migrated[i].relativeToDocuments = true
                    changed = true
                    result = target.url
                    storage.pruneEmptyParents(of: source, under: record.relativeToDocuments == false ? storage.nested : storage.legacy)
                    updateReferences(from: source, to: result, title: nil)
                } catch {
                    self.error = "Kept \(record.item.title) in its original location. \(error.localizedDescription)"
                }
            }
            if record.item.url.isFileURL && record.item.url != result {
                let item = record.item
                if item.url != source { updateReferences(from: item.url, to: result, title: nil) }
                migrated[i].item = MediaItem(title: item.title, url: result, poster: item.poster,
                    posterTitle: item.posterTitle, detail: item.detail, episodes: item.episodes,
                    artworkParents: item.artworkParents)
                changed = true
            }
        }
        // Broken paths saved by earlier scans can leave two rows for the same file.
        // Keep a server-backed row in preference to a discovered copy.
        var registered = Set(migrated.filter { !$0.item.url.isFileURL }.compactMap { storage.url($0)?.standardizedFileURL.path })
        migrated.removeAll { row in
            guard row.item.url.isFileURL, let url = storage.url(row) else { return false }
            return !registered.insert(url.standardizedFileURL.path).inserted
        }
        if changed || migrated.count != records.count {
            records = migrated
            save()
        }
        // rmdir fails safely if a Files copy arrived in the meantime.
        _ = rmdir(storage.legacy.path)
        storage.removeOldNote()
        _ = rmdir(storage.nested.path)
    }

    private func refreshItems() {
        var index: [UUID: MediaItem] = [:]
        for record in records {
            guard let url = localURL(record) else { continue }
            index[record.id] = MediaItem(title: record.item.title, url: url, poster: record.item.poster,
                                         posterTitle: record.item.posterTitle, detail: record.item.detail,
                                         episodes: record.item.episodes, artworkSource: record.item.url,
                                         artworkParents: record.item.artworkParents ?? record.folders?.reversed().map { PosterNode($0.item) })
        }
        guard localIndex != index else { return }
        localIndex = index
        itemsRevision &+= 1
        localURLs = Set(index.values.map(\.url))
        items = records.compactMap { index[$0.id] }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    private func enforceCacheLimit() {
        let gb = UserDefaults.standard.integer(forKey: "cacheLimitGB")
        let limit = Int64([1, 2, 5, 10, 20].contains(gb) ? gb : 10) * 1_073_741_824
        var size = records.filter { $0.cached && $0.file != nil }.reduce(Int64(0)) { $0 + $1.received }
        for record in records where record.cached && record.file != nil && size > limit {
            size -= record.received
            remove(record.id)
        }
    }

    private func save() {
        do {
            try manifest.save(records)
        } catch { self.error = "Couldn’t save downloads. \(error.localizedDescription)" }
    }

    // Keep the source URL, record ID and chosen filename for a fresh download.
    // Permission and data-protection errors do not establish that a file is gone.
    private func reconcileDownload(at index: Int) -> Bool {
        var record = records[index]
        guard !record.item.url.isFileURL, record.status == "Complete",
              tasks[record.id] == nil, let url = localURL(record) else { return false }
        do {
            _ = try files.attributesOfItem(atPath: url.path)
            return false
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            markMissing(&record)
            records[index] = record
            return true
        } catch {
            return false
        }
    }

    private func markMissing(_ record: inout DownloadRecord) {
        record.file = nil
        record.received = 0
        record.expected = 0
        record.resumeData = nil
        record.status = "Missing"
    }
}
