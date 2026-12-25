import Foundation

/// Lightweight references avoid recursive MediaItems in bookmarks and downloads.
struct PosterNode: Codable, Hashable {
    let title: String
    let url: URL
    let kind: MediaItem.Kind
    let poster: URL?

    init(_ item: MediaItem) {
        title = item.title
        url = item.artworkSource ?? item.url
        kind = item.kind
        poster = item.poster
    }

    var item: MediaItem { MediaItem(title: title, url: url, kind: kind, poster: poster) }
    var id: URL {
        let path = url.standardized
        if path.hasDirectoryPath && path.pathComponents.count > 1 {
            return path.deletingLastPathComponent().appendingPathComponent(path.lastPathComponent, isDirectory: false)
        }
        return path
    }
}

extension MediaItem {
    private static func season(_ title: String) -> Bool {
        title.range(of: #"(?i)^\s*(?:season|s)[ ._-]*\d{1,3}\b"#, options: .regularExpression) != nil
    }

    // Search results can arrive directly, without ever opening their parents.
    var posterParents: [PosterNode] {
        if let artworkParents { return artworkParents }
        let source = artworkSource ?? url
        guard kind == .video || kind == .directory else { return [] }
        let parent = source.deletingLastPathComponent()
        func folder(_ url: URL) -> PosterNode {
            PosterNode(MediaItem(title: url.lastPathComponent, url: url, kind: .directory))
        }
        if Self.season(parent.lastPathComponent) {
            let root = parent.deletingLastPathComponent()
            return [folder(parent)] + (root.pathComponents.count > 1 ? [folder(root)] : [])
        }
        if Self.season(title) || (kind == .video && title.range(of: #"(?i)^(?:ep(?:isode)?|e)[ ._-]*\d+"#, options: .regularExpression) != nil) {
            if parent.pathComponents.count > 1 && !["FLUX", "FLUX Downloads"].contains(parent.lastPathComponent) {
                return [folder(parent)]
            }
        }
        return []
    }

    func withPosterParent(_ parent: MediaItem) -> MediaItem {
        var child = self
        // Never lend artwork across a server category or a directory of unrelated titles.
        let episodic = title.range(of: #"(?i)\b(?:s\d{1,2}\s*e|ep(?:isode)?|e)[ ._-]*\d+"#, options: .regularExpression) != nil
        guard parent.kind == .circlePost || parent.kind == .icc ||
                (parent.kind == .directory && (Self.season(title) || Self.season(parent.title) ||
                 (kind == .video && episodic && parent.detail == nil))) else { return child }
        child.artworkParents = [PosterNode(parent)] + parent.posterParents
        return child
    }
}

/// Index only successfully decoded artwork. Borrowed images never become
/// authoritative, so a later direct match always wins.
actor PosterIndex {
    #if os(iOS)
    static let shared = PosterIndex(file: URL.cachesDirectory.appendingPathComponent("poster-links-v2.json"))
    #else
    static let shared = PosterIndex()
    #endif
    private struct Entry: Codable {
        var direct: URL?
        var descendant: URL?
        var updated = Date()
    }
    private let file: URL?
    private var entries: [URL: Entry] = [:]
    private var children: [URL: [PosterNode]] = [:]
    private var pendingSave = false

    init(file: URL? = nil) {
        self.file = file
        if let file, let data = try? Data(contentsOf: file),
           let stored = try? JSONDecoder().decode([URL: Entry].self, from: data) {
            entries = stored.filter { Date().timeIntervalSince($0.value.updated) < 7 * 86400 }
        }
    }

    func remember(_ image: URL, for item: MediaItem) {
        let node = PosterNode(item)
        let info = PosterInfo(item)
        let parents = item.posterParents.filter { info.related(to: $0) }
        guard entries[node.id]?.direct != image || parents.contains(where: { entries[$0.id]?.descendant == nil }) else { return }
        entries[node.id, default: Entry()].direct = image
        entries[node.id]?.updated = Date()
        for parent in parents where entries[parent.id]?.descendant == nil {
            entries[parent.id, default: Entry()].descendant = image
        }
        if entries.count > 1024 {
            for key in entries.sorted(by: { $0.value.updated < $1.value.updated }).prefix(128).map(\.key) {
                entries[key] = nil
            }
        }
        guard file != nil, !pendingSave else { return }
        pendingSave = true
        Task {
            try? await Task.sleep(for: .milliseconds(500))
            save()
        }
    }

    func save() {
        guard pendingSave else { return }
        pendingSave = false
        guard let file, let data = try? JSONEncoder().encode(entries) else { return }
        try? data.write(to: file, options: .atomic)
    }

    func own(_ node: PosterNode) -> URL? { entries[node.id]?.direct }
    func descendant(_ node: PosterNode) -> URL? { entries[node.id]?.descendant }

    func register(_ items: [MediaItem], under parent: MediaItem) {
        let id = PosterNode(parent).id
        let related = items.filter { $0.artworkParents?.first?.id == id }
        guard !related.isEmpty else { return }
        if children.count >= 256, let first = children.keys.first { children[first] = nil }
        children[id] = Array((related.filter { $0.poster != nil } + related.filter { $0.poster == nil }).prefix(3).map(PosterNode.init))
    }

    func children(of node: PosterNode) -> [PosterNode] { children[node.id] ?? [] }
}
