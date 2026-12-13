import SwiftUI

/// Opt in at the label, never by changing MediaItem or the filename.
struct MediaTitle: View {
    let item: MediaItem
    var showSeason = false
    @AppStorage("mediaTitleNormalization") private var enabled = true

    var body: some View {
        let result = enabled ? MediaTitleFormatter.normalized(item) : nil
        if showSeason, let season = item.detail, !season.isEmpty, result?.episode != true {
            Text(season).font(.caption).foregroundStyle(.secondary)
        }
        Text(result?.title ?? item.title.withoutMediaExtension)
            .truncationMode(result?.episode == true ? .middle : .tail)
    }
}

enum MediaTitleFormatter {
    struct Result {
        let title: String
        let episode: Bool
    }

    private static let release = try? NSRegularExpression(
        pattern: #"(?i)(?:^|[\s\[\(\-])(?:(?:NF|AMZN|DSNP|HMAX|ATVP|HULU)\s+)?(?:\d{3,4}x\d{3,4}|(?:480|576|720|1080|1440|2160|4320)[pi]|[48]k\s+uhd|web[ -]?(?:dl|rip)|blu[ -]?ray|bd(?:rip|remux)|dvd(?:rip|scr)|hdtv|[xh][ .-]?26[45]|hevc|av1|hdr10\+?|(?:aac|ddp|dts|ac3)\s*\d\s*[01])(?=$|[\s\]\)\-])"#
    )
    private static let season = try? NSRegularExpression(
        pattern: #"(?i)^(?:season|s)[ ._:-]*(\d{1,2})(?![\p{L}\d])"#
    )
    private static let edges = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "-–—|:"))

    private static func clean(_ text: String) -> String {
        text.replacingOccurrences(of: #"^[\s]*\[[^\]]+\]\s*"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"[\[(]\s*$"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: edges)
    }

    private static func cleanRelease(_ text: String) -> String {
        guard let marker = release?.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(marker.range, in: text) else { return text }
        let base = String(text[..<range.lowerBound])
        // Some releases put edition and language tags between the year and resolution.
        return clean(base).replacingOccurrences(
            of: #"(?i)(\((?:19|20)\d{2}\)|\b(?:19|20)\d{2}(?=\s+\(?(?:REMASTERED|Dual Audio|EXTENDED)\b))\s+.+$"#,
            with: "$1", options: .regularExpression)
    }

    private static func seasonNumber(_ text: String) -> Int? {
        guard let match = season?.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range(at: 1), in: text) else { return nil }
        return Int(text[range])
    }

    static func normalized(_ item: MediaItem) -> Result? {
        let raw = (item.title.removingPercentEncoding ?? item.title).withoutMediaExtension
        let text = raw.replacingOccurrences(of: #"[._\s]+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let whole = NSRange(text.startIndex..., in: text)
        if let match = EpisodePlaylist.episode?.firstMatch(in: text, range: whole),
           let token = Range(match.range, in: text) {
            func number(_ index: Int) -> Int? {
                guard let digits = Range(match.range(at: index), in: text) else { return nil }
                return Int(text[digits])
            }
            // Keep combined episodes and ambiguous identifiers intact.
            let tail = String(text[token.upperBound...])
            guard tail.first?.isLetter != true,
                  tail.range(of: #"(?i)^\s*(?:-\s*\d+|[-+&]?\s*(?:s\d+)?e(?:p(?:isode)?)?[ :_-]*\d+)"#, options: .regularExpression) == nil,
                  let episode = number(2) ?? number(4) else { return nil }
            let parent = (item.artworkSource ?? item.url).deletingLastPathComponent()
            let folderSeason = seasonNumber(parent.lastPathComponent) ?? item.artworkParents?.first.flatMap { seasonNumber($0.title) }
            guard let season = number(1) ?? number(3) ?? seasonNumber(item.detail ?? "") ?? folderSeason else { return nil }
            let prefix = String(text[..<token.lowerBound])
            var name = clean(cleanRelease(prefix))
            if name.isEmpty {
                let folder = folderSeason == nil ? "" : parent.deletingLastPathComponent().lastPathComponent
                let show = item.posterTitle ?? item.artworkParents?.dropFirst().first?.title ?? folder
                name = clean(cleanRelease(show.replacingOccurrences(of: "[._]+", with: " ", options: .regularExpression)))
                guard !["documents", "flux downloads", "downloads"].contains(name.lowercased()) else { return nil }
            }
            name = name.replacingOccurrences(of: #"(?i)\s+\((?:TV Series\s*)?(?:19|20)\d{2}[^)]*\)$"#, with: "", options: .regularExpression)
            guard name.contains(where: { $0.isLetter || $0.isNumber }) else { return nil }
            return Result(title: name + String(format: " · S%02dE%02d", season, episode), episode: true)
        }

        let base = cleanRelease(text)
        if item.kind != .video, let number = seasonNumber(base),
           base.range(of: #"(?i)^(?:season|s)\s*\d{1,2}$"#, options: .regularExpression) != nil {
            return Result(title: "Season \(number)", episode: false)
        }
        let movie = base.replacingOccurrences(
            of: #"(?i)\s+\((?:TV |Web )?(?:Mini[ -]?)?Series\s+((?:19|20)\d{2})[^)]*\)$"#,
            with: " ($1)", options: .regularExpression)
        guard movie != text || (item.kind != .video && text != raw) else { return nil }
        guard movie.contains(where: { $0.isLetter || $0.isNumber }) else { return nil }
        return Result(title: movie, episode: false)
    }
}
