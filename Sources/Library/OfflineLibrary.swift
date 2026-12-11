import Foundation
import Combine
import UIKit

struct DownloadRecord: Codable, Identifiable {
    let id: UUID
    let item: MediaItem
    var status: String = "Queued"
    var received: Int64 = 0
    var expected: Int64 = 0
    var file: String?
    var resumeData: Data?
    var cached: Bool = false
}

final class OfflineLibrary: NSObject, ObservableObject, URLSessionDownloadDelegate {
    static let shared = OfflineLibrary()
    @Published private(set) var records: [DownloadRecord] = []
    @Published private(set) var items: [MediaItem] = []
    @Published var error: String?
    @Published private(set) var collecting = false

    private let files = FileManager.default
    private let directory = URL.documentsDirectory.appendingPathComponent("FLUX Downloads", isDirectory: true)
    private var stopCollecting = false
    private var session: URLSession!
    private var tasks: [UUID: URLSessionDownloadTask] = [:]
    var backgroundCompletion: (() -> Void)?
    var activeTitle: String? { records.first { $0.status == "Downloading" }?.item.title }
    var storageBytes: Int64 { records.filter { $0.file != nil }.reduce(0) { $0 + $1.received } }

    private override init() {
        super.init()
        do {
            try files.createDirectory(at: directory, withIntermediateDirectories: true)
            let data = try Data(contentsOf: directory.appendingPathComponent("downloads.json"))
            records = try JSONDecoder().decode([DownloadRecord].self, from: data)
        } catch {
            // A first launch has no manifest. Existing files are discovered below.
        }
        migrateFiles()
        save()
        let configuration = URLSessionConfiguration.background(withIdentifier: "com.flux.ios.downloads")
        configuration.sessionSendsLaunchEvents = true
        configuration.httpMaximumConnectionsPerHost = 2
        configuration.allowsCellularAccess = UserDefaults.standard.bool(forKey: "cellularDownloads")
        session = URLSession(configuration: configuration, delegate: self, delegateQueue: .main)
        session.getAllTasks { [weak self] existing in
            DispatchQueue.main.async {
                guard let self else { return }
                for task in existing {
                    guard let id = task.taskDescription.flatMap(UUID.init(uuidString:)),
                          let download = task as? URLSessionDownloadTask else { continue }
                    self.tasks[id] = download
                }
                for index in self.records.indices where self.records[index].status == "Downloading" && self.tasks[self.records[index].id] == nil {
                    self.records[index].status = "Paused"
                }
                self.save()
                self.refreshItems()
                self.startQueued()
            }
        }
        refreshItems()
    }

    func download(_ item: MediaItem, cached: Bool = false) {
        guard item.kind == .video, !item.url.isFileURL else { return }
        guard item.url.pathExtension.lowercased() != "m3u8" else {
            error = "Playlist streams can be played online. Choose a video file for offline downloading."
            return
        }
        if let existing = records.first(where: { $0.item.url == item.url }) {
            if !cached, let index = records.firstIndex(where: { $0.id == existing.id }) {
                records[index].cached = false
                save()
            }
            if existing.file == nil { resume(existing.id) }
            return
        }
        let record = DownloadRecord(id: UUID(), item: item, cached: cached)
        records.append(record)
        save()
        resume(record.id)
    }

    func resume(_ id: UUID) {
        guard tasks[id] == nil, let index = records.firstIndex(where: { $0.id == id }), records[index].file == nil else { return }
        guard tasks.count < 2 else {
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
        guard let task = tasks[id], let index = records.firstIndex(where: { $0.id == id }) else { return }
        records[index].status = "Pausing"
        task.cancel { [weak self] data in
            DispatchQueue.main.async {
                guard let self, let index = self.records.firstIndex(where: { $0.id == id }) else { return }
                self.tasks[id] = nil
                self.records[index].resumeData = data
                self.records[index].status = "Paused"
                self.save()
                self.startQueued()
            }
        }
    }

    func cancel() {
        for id in Array(tasks.keys) { pause(id) }
    }

    func remove(_ id: UUID) {
        tasks.removeValue(forKey: id)?.cancel()
        guard let record = records.first(where: { $0.id == id }) else { return }
        do {
            if let file = record.file { try files.removeItem(at: directory.appendingPathComponent(file)) }
            records.removeAll { $0.id == id }
            save()
            refreshItems()
        } catch { self.error = error.localizedDescription }
    }

    func delete(_ item: MediaItem) {
        if let record = records.first(where: { localURL($0) == item.url }) { remove(record.id) }
    }

    func rename(_ item: MediaItem, to newTitle: String) {
        let trimmed = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let index = records.firstIndex(where: { localURL($0) == item.url }) else { return }
        let old = records[index]
        var updatedItem = MediaItem(
            title: trimmed,
            url: old.item.url,
            kind: old.item.kind,
            poster: old.item.poster,
            detail: old.item.detail
        )
        updatedItem.episodes = old.item.episodes
        records[index] = DownloadRecord(
            id: old.id,
            item: updatedItem,
            status: old.status,
            received: old.received,
            expected: old.expected,
            file: old.file,
            resumeData: old.resumeData,
            cached: old.cached
        )
        save()
        refreshItems()
    }

    func fileSize(for item: MediaItem) -> Int64? {
        guard let record = records.first(where: { localURL($0) == item.url }), record.received > 0 else {
            return nil
        }
        return record.received
    }

    func cachedItem(_ item: MediaItem) -> MediaItem {
        guard let record = records.first(where: { $0.item.url == item.url }),
              let url = localURL(record), files.fileExists(atPath: url.path) else { return item }
        var local = MediaItem(title: item.title, url: url, poster: item.poster, detail: item.detail)
        local.episodes = item.episodes
        return local
    }

    func clearCache() {
        for id in records.filter(\.cached).map(\.id) { remove(id) }
    }

    func importFiles(_ urls: [URL]) {
        for url in urls {
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            guard Catalog.videoExtensions.contains(url.pathExtension.lowercased()) else { continue }
            let id = UUID()
            let name = id.uuidString + "." + url.pathExtension
            do {
                let target = directory.appendingPathComponent(name)
                try files.copyItem(at: url, to: target)
                let size = (try files.attributesOfItem(atPath: target.path)[.size] as? NSNumber)?.int64Value ?? 0
                records.append(DownloadRecord(id: id, item: MediaItem(title: url.lastPathComponent, url: target),
                                              status: "Complete", received: size, expected: size, file: name))
            } catch { self.error = error.localizedDescription }
        }
        save()
        refreshItems()
    }

    func downloadFolder(_ root: MediaItem) async {
        guard !collecting else { return }
        collecting = true
        stopCollecting = false
        defer { collecting = false }
        var pending = [root]
        var visited = Set<URL>()
        do {
            while let item = pending.popLast() {
                if stopCollecting { break }
                try Task.checkCancellation()
                guard visited.insert(item.url).inserted else { continue }
                if item.kind == .video { download(item) }
                else { pending += try await Catalog.listing(item) }
            }
        } catch { self.error = "Folder download interrupted. Queued videos were kept. \(error.localizedDescription)" }
    }

    func stopFolderCollection() { stopCollecting = true }

    private func startQueued() {
        for record in records where record.status == "Queued" {
            guard tasks.count < 2 else { break }
            resume(record.id)
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64, totalBytesWritten: Int64,
                    totalBytesExpectedToWrite: Int64) {
        guard let index = index(downloadTask) else { return }
        records[index].received = totalBytesWritten
        records[index].expected = totalBytesExpectedToWrite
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
        let name = records[index].id.uuidString + (suffix.isEmpty ? ".mp4" : "." + suffix)
        do {
            try files.moveItem(at: location, to: directory.appendingPathComponent(name))
            records[index].file = name
            records[index].received = (try files.attributesOfItem(atPath: directory.appendingPathComponent(name).path)[.size] as? NSNumber)?.int64Value ?? 0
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
        tasks[records[index].id] = nil
        if let error, records[index].status != "Pausing" && records[index].status != "Paused" {
            records[index].resumeData = (error as NSError).userInfo[NSURLSessionDownloadTaskResumeData] as? Data
            records[index].status = "Failed"
            self.error = "\(records[index].item.title): \(error.localizedDescription)"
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
        return records.firstIndex { $0.id == id }
    }

    private func localURL(_ record: DownloadRecord) -> URL? {
        record.file.map { directory.appendingPathComponent($0) }
    }

    private func refreshItems() {
        items = records.compactMap { record in
            guard let url = localURL(record), files.fileExists(atPath: url.path) else { return nil }
            return MediaItem(title: record.item.title, url: url, poster: record.item.poster, detail: record.item.detail)
        }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    private func enforceCacheLimit() {
        let limit: Int64 = 10 * 1024 * 1024 * 1024
        var size = records.filter { $0.cached && $0.file != nil }.reduce(Int64(0)) { $0 + $1.received }
        for record in records where record.cached && record.file != nil && size > limit {
            size -= record.received
            remove(record.id)
        }
    }

    private func save() {
        do {
            let data = try JSONEncoder().encode(records)
            try data.write(to: directory.appendingPathComponent("downloads.json"), options: .atomic)
        } catch { self.error = "Couldn’t save downloads. \(error.localizedDescription)" }
    }

    private func migrateFiles() {
        guard let enumerator = files.enumerator(at: directory, includingPropertiesForKeys: [.isRegularFileKey], options: .skipsHiddenFiles) else { return }
        let known = Set(records.compactMap(\.file))
        for case let url as URL in enumerator {
            guard Catalog.videoExtensions.contains(url.pathExtension.lowercased()),
                  (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
            let relative = String(url.path.dropFirst(directory.path.count + 1))
            guard !known.contains(relative) else { continue }
            let size = (try? files.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value ?? 0
            records.append(DownloadRecord(id: UUID(), item: MediaItem(title: url.lastPathComponent, url: url),
                                          status: "Complete", received: size, expected: size, file: relative))
        }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    static var orientationLock: UIInterfaceOrientationMask = .portrait

    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        AppDelegate.orientationLock
    }

    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String,
                     completionHandler: @escaping () -> Void) {
        OfflineLibrary.shared.backgroundCompletion = completionHandler
    }
}
