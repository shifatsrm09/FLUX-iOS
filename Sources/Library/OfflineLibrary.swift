import Foundation
import Combine
import UIKit

// URLSession calls its delegate on OperationQueue.main. Keep the temporary
// download move synchronous: the file expires when the callback returns.
@MainActor
final class OfflineLibrary: NSObject, ObservableObject, @preconcurrency URLSessionDownloadDelegate {
    static let shared = OfflineLibrary(directory: URL.documentsDirectory.appendingPathComponent("FLUX Downloads", isDirectory: true))
    @Published private(set) var records: [DownloadRecord] = []
    @Published private(set) var items: [MediaItem] = []
    @Published var error: String?
    @Published private(set) var collecting = false

    private(set) var collectingFolder: DownloadFolder?
    private let worker = LibraryFiles()
    private var scanning = false
    private var scanAgain = false
    private var localIndex: [UUID: MediaItem] = [:]
    private(set) var itemsRevision = 0
    private(set) var localURLs = Set<URL>()
    private let files = FileManager.default
    private let directory: URL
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
    private var session: URLSession!
    private var tasks: [UUID: URLSessionDownloadTask] = [:]
    private var backgroundCompletion: (() -> Void)?

    func handleBackgroundEvents(completion: @escaping () -> Void) {
        if session == nil { openLibrary() }
        guard session != nil else { completion(); return }
        backgroundCompletion = completion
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

    private init(directory: URL) {
        self.directory = directory
        manifest = DownloadManifest(
            directory: directory,
            recoveryDirectory: URL.applicationSupportDirectory.appendingPathComponent("Download Recovery", isDirectory: true)
        )
        super.init()
        openLibrary()
    }

    private func openLibrary() {
        do {
            let loaded = try manifest.load()
            records = loaded.records
            error = loaded.notice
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
        configuration.httpMaximumConnectionsPerHost = 2
        // Each new request applies the current cellular preference.
        configuration.allowsCellularAccess = true
        session = URLSession(configuration: configuration, delegate: self, delegateQueue: .main)
        session.getAllTasks { [weak self] existing in
            DispatchQueue.main.async {
                guard let self else { return }
                for task in existing {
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
        resume(record.id)
    }

    func resume(_ id: UUID) {
        guard tasks[id] == nil, let index = records.firstIndex(where: { $0.id == id }), records[index].file == nil else { return }
        guard !restoringTasks else {
            records[index].status = "Queued"
            save()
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

    func remove(_ id: UUID) {
        guard let record = records.first(where: { $0.id == id }) else { return }
        if let url = localURL(record), Playback.shared.currentURL == url {
            error = "Close this video before deleting it."
            return
        }
        do {
            if let url = localURL(record), files.fileExists(atPath: url.path) { try files.removeItem(at: url) }
            tasks.removeValue(forKey: id)?.cancel()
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
            if let previous, previous != destination { try files.moveItem(at: previous, to: destination) }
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
                guard item.url == oldURL else { return item }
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
                let changes = await worker.scan(.documentsDirectory, known: known, extensions: Catalog.videoExtensions)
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

    func importFiles(_ urls: [URL]) {
        guard canModifyLibrary else { return }
        Task {
            for url in urls where Catalog.videoExtensions.contains(url.pathExtension.lowercased()) {
                let id = UUID()
                let name = id.uuidString + "." + url.pathExtension
                let target = directory.appendingPathComponent(name)
                let temporary = directory.appendingPathComponent("." + id.uuidString + ".partial")
                do {
                    let size = try await worker.stage(url, at: temporary)
                    // Same-directory rename and metadata commit cannot interleave with a scan result.
                    try files.moveItem(at: temporary, to: target)
                    records.append(DownloadRecord(id: id, item: MediaItem(title: url.lastPathComponent, url: target),
                                                  status: "Complete", received: size, expected: size, file: name))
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
        guard let index = index(downloadTask) else { return }
        guard let response = downloadTask.response as? HTTPURLResponse,
              (200..<300).contains(response.statusCode),
              !["text/html", "application/json"].contains(response.mimeType ?? "") else {
            records[index].status = "Failed"
            save()
            return
        }
        let suffix = records[index].item.url.pathExtension
        var name = records[index].preferredFilename ?? (records[index].id.uuidString + (suffix.isEmpty ? ".mp4" : "." + suffix))
        if files.fileExists(atPath: directory.appendingPathComponent(name).path) {
            name = records[index].id.uuidString + (suffix.isEmpty ? ".mp4" : "." + suffix)
        }
        do {
            try files.moveItem(at: location, to: directory.appendingPathComponent(name))
            records[index].file = name
            records[index].received = (try files.attributesOfItem(atPath: directory.appendingPathComponent(name).path)[.size] as? NSNumber)?.int64Value ?? 0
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

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        DispatchQueue.main.async { [weak self] in
            self?.backgroundCompletion?()
            self?.backgroundCompletion = nil
        }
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
        let root = record.relativeToDocuments == true ? URL.documentsDirectory : directory
        return record.file.map { root.appendingPathComponent($0) }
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

@MainActor
final class AppDelegate: NSObject, UIApplicationDelegate {
    static var orientationLock: UIInterfaceOrientationMask = .portrait

    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        AppDelegate.orientationLock
    }

    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String,
                     completionHandler: @escaping () -> Void) {
        OfflineLibrary.shared.handleBackgroundEvents(completion: completionHandler)
    }
}
