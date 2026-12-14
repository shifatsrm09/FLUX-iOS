import Foundation

extension EpisodePlaylist {
    // Saved episode references describe what was visible when playback started.
    // The manifest owns the current folder hierarchy and local file URLs.
    static func downloaded(for current: MediaItem, records: [DownloadRecord],
                           local: [UUID: MediaItem]) -> [MediaItem] {
        guard let anchor = records.first(where: { local[$0.id]?.url == current.url }) else {
            return ordered(for: current, among: Array(local.values))
        }
        let path = anchor.folders ?? []
        let seasonPattern = #"(?i)(?:^|[^a-z0-9])s(?:eason)?[ ._:-]*\d{1,3}(?!\d)"#
        func season(_ folders: [DownloadFolder]) -> Int? {
            folders.lastIndex { $0.title.range(of: seasonPattern, options: .regularExpression) != nil }
        }
        let seasonIndex = season(path)
        let series = seasonIndex.map { path[max(0, $0 - 1)] }
        func prefix(_ title: String) -> String? {
            guard let match = episode?.firstMatch(in: title, range: NSRange(title.startIndex..., in: title)),
                  let range = Range(match.range, in: title) else { return nil }
            return title[..<range.lowerBound].lowercased().filter { $0.isLetter || $0.isNumber }
        }
        let anchorPrefix = prefix(anchor.item.title)
        let references = current.episodes ?? []
        let bySource = Dictionary(references.map { (Catalog.circleStreamURL($0.url), $0) },
                                  uniquingKeysWith: { first, _ in first })
        var candidates: [MediaItem] = []
        var selected = current
        var available = Set<URL>()
        for record in records {
            guard var video = local[record.id] else { continue }
            let source = Catalog.circleStreamURL(record.item.url)
            let reference = bySource[source] ?? bySource[video.url]
            let folders = record.folders ?? []
            let sameSeasonTree = series.map { root in folders.contains { $0.id == root.id } } ?? false
            // Never include another show's same-named episodes from a different folder.
            if let root = path.first, let other = folders.first, root.id != other.id,
               !sameSeasonTree && reference == nil { continue }
            if let i = season(folders) {
                let label = folders[i].title
                if let range = label.range(of: seasonPattern, options: .regularExpression) {
                    video.detail = String(label[range])
                }
            }
            // A lone saved season label would sort the resumed episode after all its siblings.
            if references.count > 1 { video.detail = video.detail ?? reference?.season }
            if sameSeasonTree {
                video.posterTitle = series?.title
            } else if let root = path.last, folders.last?.id == root.id,
                      video.detail != nil || (anchorPrefix != nil && prefix(video.title) == anchorPrefix) {
                // Flat provider posts may have just E01, E02, etc. Use their
                // folder identity without grouping unrelated named shows.
                video.posterTitle = anchor.item.posterTitle ?? root.title
            } else if reference != nil || video.url == current.url {
                video.posterTitle = video.posterTitle ?? current.posterTitle
            }
            available.insert(source)
            if video.url == current.url {
                video.episodes = current.episodes
                selected = video
            } else {
                candidates.append(video)
            }
        }
        // Preserve online choices for partial downloads, preferring local copies.
        for reference in references where !reference.url.isFileURL &&
            !available.contains(Catalog.circleStreamURL(reference.url)) {
            candidates.append(MediaItem(title: reference.title, url: reference.url,
                                        posterTitle: selected.posterTitle, detail: reference.season))
        }
        return ordered(for: selected, among: candidates)
    }
}
