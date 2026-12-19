import Foundation

// Build one ordered list for the sidebar, both transport buttons and autoplay.
enum EpisodePlaylist {
    static let episode = try? NSRegularExpression(
        pattern: #"(?i)(?<![\p{L}\d])(?:(?:s(?:eason)?[ ._:-]*(\d{1,2})[ ._:-]*)?e(?:p(?:isode)?)?[ ._:-]*(\d{1,3})|(\d{1,2})x(\d{1,3}))(?!\d)"#
    )

    private struct Entry {
        let media: MediaItem
        let series: String
        let filenameSeries: String
        let season: Int?
        let number: Int?

        init(_ item: MediaItem) {
            media = item
            let title = item.title
            let match = episode?.firstMatch(in: title, range: NSRange(title.startIndex..., in: title))
            func value(_ index: Int) -> Int? {
                guard let match, let range = Range(match.range(at: index), in: title) else { return nil }
                return Int(title[range])
            }
            let detail = item.detail ?? ""
            let seasonDigits = detail.range(of: #"\d+"#, options: .regularExpression)
            season = seasonDigits.flatMap { Int(detail[$0]) } ?? value(1) ?? value(3)
            number = value(2) ?? value(4)
            let prefix = match.flatMap { Range($0.range, in: title) }.map { String(title[..<$0.lowerBound]) } ?? ""
            // A poster alone may describe alternate encodes of a movie.
            let name = number != nil || !detail.isEmpty ? (item.posterTitle ?? prefix) : ""
            filenameSeries = prefix.lowercased().filter { $0.isLetter || $0.isNumber }
            series = name.lowercased().filter { $0.isLetter || $0.isNumber }
        }
    }

    static func ordered(for current: MediaItem, among candidates: [MediaItem],
                        confirmed: [MediaItem] = []) -> [MediaItem] {
        let anchor = Entry(current)
        let parent = current.url.deletingLastPathComponent()
        // Number-only names can be grouped inside a known series folder, never
        // across the flat Downloads directory where unrelated files coexist.
        let scoped = !current.url.isFileURL || parent.lastPathComponent.range(
            of: #"(?i)^(season|s)[ ._:-]*\d+$"#, options: .regularExpression
        ) != nil
        var seen: Set<URL> = [current.url]
        var entries = [anchor] + confirmed.map(Entry.init)
        for candidate in candidates where candidate.kind == .video && seen.insert(candidate.url).inserted {
            let other = Entry(candidate)
            let sameSeries = !anchor.series.isEmpty && anchor.series == other.series
            let sameFilename = !anchor.filenameSeries.isEmpty && anchor.filenameSeries == other.filenameSeries
                && (current.posterTitle == nil || candidate.posterTitle == nil)
            let numberedSiblings = scoped && anchor.series.isEmpty && other.series.isEmpty &&
                anchor.number != nil && other.number != nil && candidate.url.deletingLastPathComponent() == parent
            let sameSeasonList = current.episodes != nil && anchor.season != nil && other.season != nil &&
                anchor.series.isEmpty && other.series.isEmpty
            guard sameSeries || sameFilename || numberedSiblings || sameSeasonList else { continue }
            entries.append(other)
        }
        return entries.sorted { left, right in
            if left.season != right.season { return (left.season ?? -1) < (right.season ?? -1) }
            if left.season == nil {
                let order = (left.media.detail ?? "").localizedStandardCompare(right.media.detail ?? "")
                if order != .orderedSame { return order == .orderedAscending }
            }
            if left.number != right.number { return (left.number ?? -1) < (right.number ?? -1) }
            let order = left.media.title.localizedStandardCompare(right.media.title)
            if order != .orderedSame { return order == .orderedAscending }
            return left.media.url.absoluteString < right.media.url.absoluteString
        }.map(\.media)
    }
}

struct EpisodeQueue {
    let items: [MediaItem]
    let indices: [URL: Int]

    init(_ items: [MediaItem]) {
        self.items = items
        indices = Dictionary(items.enumerated().map { ($0.element.url, $0.offset) },
                             uniquingKeysWith: { first, _ in first })
    }
}
