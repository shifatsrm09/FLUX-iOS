import SwiftUI

extension HomeView {
    var bookmarks: [MediaItem] { updates.media.bookmarks(bookmarkData) }
    var continueWatching: [MediaItem] {
        updates.media.history(recentData, revision: offline.itemsRevision, local: offline.localURLs)
    }

    func actions(_ item: MediaItem) -> AnyView {
        let saved = updates.media.contains(item.id, in: bookmarkData)
        return AnyView(Group {
            Button {
                var updated = bookmarks.filter { $0.id != item.id }
                if !saved { updated.insert(item, at: 0) }
                bookmarkData = encode(updated)
                DeviceSync.shared.bookmark(item, removed: saved)
            } label: {
                Label(saved ? "Remove Bookmark" : "Bookmark", systemImage: saved ? "bookmark.slash" : "bookmark")
            }
            if item.kind == .video && !item.url.isFileURL && item.url.pathExtension.lowercased() != "m3u8" {
                Button {
                    offline.download(item)
                } label: {
                    Label("Download", systemImage: "arrow.down.circle")
                }

            }
            if item.kind != .video {
                Button("Download Folder") { Task { await offline.downloadFolder(item) } }
                    .disabled(offline.collecting)
            }
            if item.url.scheme != "flux-package" { ShareLink(item: item.url) }
        })
    }

    func openLink() {
        guard let url = MediaItem.webURL(address) else {
            error = "Enter a complete HTTP or HTTPS URL without embedded credentials."
            return
        }
        if saveHistory { lastAddress = url.absoluteString }
        play(MediaItem(title: url.lastPathComponent.isEmpty ? "Stream" : url.lastPathComponent, url: url))
    }

    func recordPlayback(_ item: MediaItem) {
        guard saveHistory, item.kind == .video else { return }
        let history = offline.history(for: item.url)
        // Merge into the latest persisted history, including temporarily hidden downloads.
        let stored = UserDefaults.standard.data(forKey: "recentMedia") ?? Data()
        let previous: [MediaItem]
        if stored.isEmpty {
            previous = []
        } else {
            guard let items = try? JSONDecoder().decode([MediaItem].self, from: stored) else { return }
            previous = items
        }
        let updated = [item] + previous.filter { !history.matches($0.currentLibraryLocation.url) }
        if let data = try? JSONEncoder().encode(Array(updated.prefix(30))) {
            UserDefaults.standard.set(data, forKey: "recentMedia")
        }
    }

    func play(_ item: MediaItem) {
        let resolved = (party.active && !connections.offline) || item.url.isFileURL ? item : offline.cachedItem(item)
        guard !connections.offline || resolved.url.isFileURL else {
            error = "Streaming is offline. You can watch downloads in Library or retry in Settings → Media Servers."
            return
        }
        recordPlayback(item)
        miniPlayerItem = resolved
        stream = resolved
        if !connections.offline && !item.url.isFileURL && UserDefaults.standard.bool(forKey: "viewingCache") { offline.download(item, cached: true) }
    }

    private func encode(_ items: [MediaItem]) -> Data {
        (try? JSONEncoder().encode(items)) ?? Data()
    }
}
