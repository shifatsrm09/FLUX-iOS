import Foundation

// Resolve against original stream URLs even when VLC is playing a local UUID file.
struct EpisodeContext {
    private let current: MediaItem
    private let original: MediaItem
    private let copies: [URL: MediaItem]
    private let saved: [MediaItem.EpisodeReference]

    static func key(_ item: MediaItem) -> URL {
        Catalog.circleStreamURL(item.artworkSource ?? item.url)
    }

    init(_ current: MediaItem, records: [DownloadRecord], local: [UUID: MediaItem]) {
        self.current = current
        var copies: [URL: MediaItem] = [:]
        var anchor: DownloadRecord?
        let currentKey = Self.key(current)
        for record in records {
            guard var file = local[record.id] else { continue }
            file.artworkSource = record.item.url
            file.artworkParents = file.artworkParents ?? record.item.artworkParents
            if let folders = record.folders, folders.count > (file.artworkParents?.count ?? 0) {
                let known = file.artworkParents ?? []
                let path = folders.reversed().map { PosterNode($0.item) }
                if known.isEmpty || known.first?.id == path.first?.id {
                    file.artworkParents = known + path.dropFirst(known.count)
                }
            }
            copies[Self.key(file)] = file
            if file.url == current.url || Self.key(record.item) == currentKey { anchor = record }
        }
        self.copies = copies
        var source = anchor?.item ?? current
        if source.url.isFileURL, let remote = current.artworkSource, !remote.isFileURL {
            source = MediaItem(title: current.title, url: remote)
        }
        source.artworkParents = source.artworkParents ?? current.artworkParents
        if let parents = copies[Self.key(source)]?.artworkParents, parents.count > (source.artworkParents?.count ?? 0) {
            source.artworkParents = parents
        }
        source.posterTitle = source.posterTitle ?? current.posterTitle
        source.detail = source.detail ?? current.detail
        original = source
        saved = (current.episodes ?? []) + (anchor?.item.episodes ?? [])
    }

    func containsCurrent(_ listing: [MediaItem]) -> Bool {
        let id = Self.key(original)
        return listing.contains { $0.kind == .video && Self.key($0) == id }
    }

    var parent: MediaItem? {
        if let node = original.artworkParents?.first, !node.url.isFileURL,
           node.kind == .circlePost || node.kind == .icc || node.kind == .directory {
            var folder = node.item
            folder.artworkParents = original.artworkParents.map { Array($0.dropFirst()) }
            return folder
        }
        guard !original.url.isFileURL else { return nil }
        let folder = original.url.deletingLastPathComponent()
        guard folder.pathComponents.count > 1 else { return nil }
        return MediaItem(title: folder.lastPathComponent, url: folder, kind: .directory)
    }

    private static func season(_ name: String) -> String? {
        guard let range = name.range(of: #"(?i)(?<![a-z0-9])s(?:eason)?[ ._:-]*\d{1,3}(?![a-z0-9])"#,
                                     options: .regularExpression) else { return nil }
        return String(name[range])
    }

    // Only use folder membership as proof for a season or provider series.
    // A plain directory can contain unrelated movies.
    private static func scope(_ video: MediaItem) -> (id: URL, season: String?)? {
        let parents = video.posterParents
        if let first = parents.first, first.kind == .circlePost || first.kind == .icc {
            return (first.id, video.detail)
        }
        if let i = parents.firstIndex(where: { season($0.title) != nil }) {
            let folder = parents[i]
            // "Show S01" and "Other S01" may share a category.
            let plainSeason = folder.title.range(of: #"(?i)^\s*s(?:eason)?[ ._:-]*\d+"#, options: .regularExpression) != nil
            let root = plainSeason ? (parents.dropFirst(i + 1).first?.id ?? folder.id) : folder.id
            return (root, season(folder.title))
        }
        return nil
    }

    func resolve(listing: [MediaItem] = [], offline: Bool = false, preferLocal: Bool = true) -> [MediaItem] {
        let key = Self.key(original)
        var pool = copies
        var linked = Set<URL>()
        let provider = original.artworkParents?.first?.kind
        let providerPost = provider == .circlePost || provider == .icc
        for reference in saved where !reference.url.isFileURL {
            let id = Catalog.circleStreamURL(reference.url)
            guard id != key else { continue }
            linked.insert(id)
            var video = pool[id] ?? MediaItem(title: reference.title, url: id)
            // A saved provider post may contain named episodes on different CDN paths.
            if providerPost && video.artworkParents == nil { video.artworkParents = original.artworkParents }
            video.detail = video.detail ?? reference.season
            if reference.season != nil { video.posterTitle = video.posterTitle ?? original.posterTitle }
            pool[id] = video
        }
        // Ignore a redirected listing that doesn't contain the requested episode.
        if containsCurrent(listing) {
            for video in listing where video.kind == .video {
                linked.insert(Self.key(video))
                pool[Self.key(video)] = video
            }
        }
        var anchor = original
        anchor.detail = pool[key]?.detail ?? anchor.detail
        if let parents = pool[key]?.artworkParents, parents.count >= (anchor.artworkParents?.count ?? 0) {
            anchor.artworkParents = parents
        }
        anchor.episodes = saved.isEmpty ? nil : saved
        pool.removeValue(forKey: key)
        let scope = Self.scope(anchor)
        anchor.detail = scope?.season ?? anchor.detail
        let folder = key.deletingLastPathComponent()
        let anchorParent = anchor.artworkParents?.first?.id
        let seasonFolder = Self.season(folder.lastPathComponent)
        let bare = Self.bareNumber(anchor)
        let numbered = Self.numbered(anchor)
        var members: [MediaItem] = []
        var uncertain: [MediaItem] = []
        for (id, var video) in pool {
            if offline && copies[id] == nil { continue }
            let other = Self.scope(video)
            let sharedParent = anchorParent != nil && anchorParent == video.artworkParents?.first?.id
            let sameFolder = !key.isFileURL && folder.pathComponents.count > 1 &&
                id.deletingLastPathComponent() == folder
            let sameTree = scope != nil && scope?.id == other?.id
            if !sameTree && !sharedParent && !linked.contains(id) {
                if anchorParent != nil && video.artworkParents?.first != nil { continue }
                if scope != nil && other != nil && !sameFolder { continue }
            }
            if sameTree || (sharedParent && scope != nil) || (sameFolder && seasonFolder != nil) {
                video.detail = other?.season ?? video.detail ?? seasonFolder
                members.append(video)
            } else if (sharedParent || sameFolder || linked.contains(id)) &&
                        numbered && Self.numbered(video) &&
                        (bare || Self.bareNumber(video)) {
                members.append(video)
            } else if linked.contains(id) || sharedParent || sameFolder ||
                        (key.isFileURL && id.isFileURL) || (anchorParent == nil && video.artworkParents == nil) {
                uncertain.append(video)
            }
        }
        let ordered = EpisodePlaylist.ordered(for: anchor, among: uncertain, confirmed: members)
        return ordered.compactMap { video -> MediaItem? in
            let id = Self.key(video)
            var result = video
            if id == key {
                result = current
            } else if (preferLocal || offline), let copy = copies[id] {
                result = copy
            } else if video.url.isFileURL, !id.isFileURL {
                result = MediaItem(title: video.title, url: id, poster: video.poster)
            }
            guard !offline || result.url.isFileURL || id == key else { return nil }
            if result.url.isFileURL && !id.isFileURL { result.artworkSource = id }
            result.detail = video.detail ?? result.detail
            result.posterTitle = video.posterTitle ?? result.posterTitle
            result.artworkParents = video.artworkParents ?? result.artworkParents
            return result
        }
    }

    private static func bareNumber(_ item: MediaItem) -> Bool {
        item.title.range(of: #"(?i)^\s*(?:e(?:p(?:isode)?)?[ ._:-]*)?\d{1,3}(?!\d)"#, options: .regularExpression) != nil
    }

    private static func numbered(_ item: MediaItem) -> Bool {
        bareNumber(item) || EpisodePlaylist.episode?.firstMatch(in: item.title, range: NSRange(item.title.startIndex..., in: item.title)) != nil
    }
}
