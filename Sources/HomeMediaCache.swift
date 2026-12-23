import Foundation

// AppStorage can also change from Settings, playback completion and file management.
final class HomeMediaCache {
    private var saved: Data?
    private var bookmarkItems: [MediaItem] = []
    private var ids = Set<URL>()
    private var recent: Data?
    private var decoded: [MediaItem] = []
    private var revision: Int?
    private var visible: [MediaItem] = []

    func bookmarks(_ data: Data) -> [MediaItem] {
        if saved != data {
            bookmarkItems = decode(data)
            ids = Set(bookmarkItems.map(\.id))
            saved = data
        }
        return bookmarkItems
    }

    func contains(_ id: URL, in data: Data) -> Bool {
        _ = bookmarks(data)
        return ids.contains(id)
    }

    func history(_ data: Data, revision: Int, local: Set<URL>) -> [MediaItem] {
        if recent != data {
            decoded = decode(data).map { $0.currentLibraryLocation }
            recent = data
            self.revision = nil
        }
        if self.revision != revision {
            visible = decoded.filter { $0.kind == .video && (!$0.url.isFileURL || local.contains($0.url)) }
            self.revision = revision
        }
        return visible
    }

    private func decode(_ data: Data) -> [MediaItem] {
        (try? JSONDecoder().decode([MediaItem].self, from: data)) ?? []
    }
}

extension MediaItem {
    // iOS can relocate the app container between launches.
    var currentLibraryLocation: MediaItem {
        guard url.isFileURL, let marker = url.path.range(of: "/Documents/"),
              url.path.hasPrefix("/var/mobile/Containers/Data/Application/") ||
              url.path.hasPrefix("/private/var/mobile/Containers/Data/Application/") else { return self }
        let path = String(url.path[marker.upperBound...])
        let current = URL.documentsDirectory.appendingPathComponent(path)
        guard current != url else { return self }
        return MediaItem(title: title, url: current, kind: kind, poster: poster,
                         posterTitle: posterTitle, detail: detail, episodes: episodes,
                         artworkSource: artworkSource, artworkParents: artworkParents,
                         artworkChildren: artworkChildren)
    }
}
