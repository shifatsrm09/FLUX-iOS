import SwiftUI

extension HomeView {
    var bookmarks: [MediaItem] { decode(bookmarkData) }
    private var recent: [MediaItem] { decode(recentData) }
    var continueWatching: [MediaItem] {
        recent.filter { item in
            item.kind == .video && (!item.url.isFileURL || offline.items.contains { $0.url == item.url })
        }
    }

    func actions(_ item: MediaItem) -> AnyView {
        let saved = bookmarks.contains { $0.id == item.id }
        return AnyView(Group {
            Button {
                var updated = bookmarks.filter { $0.id != item.id }
                if !saved { updated.insert(item, at: 0) }
                bookmarkData = encode(updated)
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
            ShareLink(item: item.url)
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
        let updated = [item] + continueWatching.filter { !history.matches($0.url) }
        recentData = encode(Array(updated.prefix(30)))
    }

    func play(_ item: MediaItem) {
        recordPlayback(item)
        let resolved = party.active || item.url.isFileURL ? item : offline.cachedItem(item)
        miniPlayerItem = resolved
        stream = resolved
        if !item.url.isFileURL && UserDefaults.standard.bool(forKey: "viewingCache") { offline.download(item, cached: true) }
    }

    private func decode(_ data: Data) -> [MediaItem] {
        (try? JSONDecoder().decode([MediaItem].self, from: data)) ?? []
    }

    private func encode(_ items: [MediaItem]) -> Data {
        (try? JSONEncoder().encode(items)) ?? Data()
    }
}
