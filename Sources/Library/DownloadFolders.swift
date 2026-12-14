import Foundation

// A virtual path preserves the provider's hierarchy without moving local files
// or changing their playback, bookmark and resume URLs.
struct DownloadFolder: Codable, Hashable, Identifiable {
    let title: String
    let id: URL
    let poster: URL?
    var parents: [PosterNode]?

    var item: MediaItem {
        MediaItem(title: title, url: id, kind: .directory, poster: poster, artworkParents: parents)
    }

    init(_ item: MediaItem) {
        title = item.title
        id = item.url
        poster = item.poster
        parents = item.artworkParents
    }
}

struct FolderGroup: Identifiable {
    let folder: DownloadFolder
    var records: [DownloadRecord] = []
    var id: URL { folder.id }
    var completed: Int { records.lazy.filter { $0.file != nil }.count }
    var active: Bool { records.contains { $0.status == "Downloading" } }
    var status: String {
        if active { return "Downloading" }
        if records.contains(where: { $0.status == "Queued" }) { return "Queued" }
        if records.contains(where: { $0.status == "Pausing" }) { return "Pausing" }
        if records.contains(where: { $0.status == "Failed" || $0.status == "Missing" }) { return "Needs attention" }
        return completed == records.count ? "Complete" : "Paused"
    }

    var card: MediaItem {
        var card = folder.item
        card.detail = records.count == 1 ? "1 file" : "\(records.count) files"
        if let path = records.first?.folders, let index = path.firstIndex(where: { $0.id == id }) {
            if index > 0 { card.artworkParents = path[..<index].reversed().map { PosterNode($0.item) } }
            var children: [PosterNode] = []
            for record in records {
                if let path = record.folders, path.indices.contains(index + 1) {
                    let child = PosterNode(path[index + 1].item)
                    if !children.contains(child) { children.append(child) }
                }
                children.append(PosterNode(record.item))
                if children.count >= 3 { break }
            }
            card.artworkChildren = children
        }
        return card
    }
}

struct FilePage {
    var folders: [FolderGroup] = []
    var files: [DownloadRecord] = []

    init(_ records: [DownloadRecord], path: [DownloadFolder], query: String, newest: Bool) {
        let ids = path.map(\.id)
        var indices: [URL: Int] = [:]
        for record in records.reversed() {
            let parents = record.folders ?? []
            guard parents.count >= ids.count,
                  ids.indices.allSatisfy({ parents[$0].id == ids[$0] }) else { continue }
            if parents.count == ids.count {
                if query.isEmpty || record.item.title.localizedCaseInsensitiveContains(query) ||
                    parents.contains(where: { $0.title.localizedCaseInsensitiveContains(query) }) {
                    files.append(record)
                }
            } else {
                let folder = parents[ids.count]
                if indices[folder.id] == nil {
                    indices[folder.id] = folders.count
                    folders.append(FolderGroup(folder: folder))
                }
                if let index = indices[folder.id] { folders[index].records.append(record) }
            }
        }
        // A matching child reveals its parent. Folder actions always cover
        // the whole folder, even when only one episode matched a search.
        if !query.isEmpty {
            folders.removeAll { group in
                !group.records.contains { record in
                    record.item.title.localizedCaseInsensitiveContains(query) ||
                    record.folders?.contains { $0.title.localizedCaseInsensitiveContains(query) } == true
                }
            }
        }
        if !newest {
            folders.sort { $0.folder.title.localizedStandardCompare($1.folder.title) == .orderedAscending }
            files.sort { $0.item.title.localizedStandardCompare($1.item.title) == .orderedAscending }
        }
    }
}

// Persist discovery independently of the files already handed to URLSession.
struct FolderDiscovery: Codable {
    struct Node: Codable {
        let item: MediaItem
        let parents: [DownloadFolder]
    }
    let root: MediaItem
    var pending: [Node]
    var visited = Set<URL>()

    init(_ root: MediaItem) {
        self.root = root
        pending = [Node(item: root, parents: [])]
    }

    mutating func expand(_ node: Node, children: [MediaItem]) {
        visited.insert(node.item.url)
        let path = node.parents + [DownloadFolder(node.item)]
        pending += children.reversed().map { Node(item: $0, parents: path) }
    }
}
