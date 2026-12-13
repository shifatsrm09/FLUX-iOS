import Foundation
import CryptoKit

// Never use a playlist, search query or display title alone as a season ID.
struct PlaybackPreferences: Codable {
    var audio: TrackChoice?
    var subtitle: TrackChoice?
    var subtitlesOff = false
    var landscape: String?
    var portrait: String?
    var externalSubtitles: [String: String]?

    static var subtitleDirectory: URL {
        URL.applicationSupportDirectory.appendingPathComponent("FLUX Subtitles", isDirectory: true)
    }

    static func videoID(_ source: URL, localID: UUID?) -> String {
        digest(source.isFileURL ? (localID?.uuidString ?? source.path) : source.absoluteString)
    }

    private static func digest(_ value: String) -> String {
        Data(SHA256.hash(data: Data(value.utf8))).base64EncodedString()
    }

    static func key(for item: MediaItem, source: URL, localID: UUID?) -> String {
        let file = source.isFileURL ? (localID?.uuidString ?? source.path) : source.absoluteString
        let parent = source.deletingLastPathComponent()
        func location(_ url: URL) -> String {
            if url.isFileURL {
                return url.pathComponents.dropFirst(URL.documentsDirectory.pathComponents.count).joined(separator: "/")
            }
            var parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
            parts?.query = nil
            parts?.fragment = nil
            return parts?.string ?? url.absoluteString
        }
        func normalized(_ text: String) -> String {
            text.lowercased().split { !$0.isLetter && !$0.isNumber }.joined(separator: " ")
        }
        func seasonNumber(_ text: String) -> Int? {
            guard let range = text.range(of: #"(?i)(?:^|[ ._\-\[(])s(?:eason)?[ ._-]*\d{1,3}(?![\p{L}\d])"#, options: .regularExpression) else { return nil }
            return Int(text[range].filter(\.isNumber))
        }
        let keyPrefix = "playbackPreferences.v1."
        let fileKey = keyPrefix + digest("file|" + file)
        let folder = parent.lastPathComponent
        let folderSeason = seasonNumber(folder)
        let dedicated = folder.range(of: #"(?i)^(?:season|s)[ ._-]*\d{1,3}(?![\p{L}\d])"#, options: .regularExpression) != nil
        let root = parent.deletingLastPathComponent()
        let knownShowFolder = dedicated && !root.lastPathComponent.isEmpty &&
            !["/", "documents", "flux downloads", "downloads"].contains(root.lastPathComponent.lowercased())

        var season: Int?
        var series = ""
        // Prefer the original filename, even when a bookmark or download was renamed.
        for text in [source.lastPathComponent, item.title] {
            guard let match = EpisodePlaylist.episode?.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
                  let range = Range(match.range, in: text) else { continue }
            for index in [1, 3] {
                if let digits = Range(match.range(at: index), in: text) { season = Int(text[digits]) }
            }
            series = normalized(String(text[..<range.lowerBound]))
            if season != nil || !series.isEmpty { break }
        }
        let detail = item.detail ?? ""
        let metadataSeason = seasonNumber(detail) ?? Int(detail)
        guard let number = season ?? folderSeason ?? metadataSeason else { return fileKey }
        let show: String
        if knownShowFolder {
            show = location(root)
        } else if !series.isEmpty {
            show = location(parent) + "|" + series
        } else if let title = item.posterTitle, metadataSeason != nil, !normalized(title).isEmpty {
            show = (source.host ?? "local") + "|" + normalized(title)
        } else if folderSeason != nil && !dedicated {
            show = location(parent)
        } else {
            return fileKey
        }
        return keyPrefix + digest("season|\(show)|\(number)")
    }

    static func load(_ key: String) -> Self {
        guard let data = UserDefaults.standard.data(forKey: key),
              let saved = try? JSONDecoder().decode(Self.self, from: data) else { return Self() }
        return saved
    }

    func save(_ key: String) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        UserDefaults.standard.set(data, forKey: key)
    }
}

// VLC track indices can move when another language is inserted. Keep both
// the label and the ordinal among tracks of the same language and role.
struct TrackChoice: Codable {
    private struct Descriptor: Codable, Equatable {
        let language: String
        let label: String
        let role: [String]

        init(_ track: EnglishTrack) {
            let words = track.name.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
            let aliases = ["eng":"en", "english":"en", "ben":"bn", "bengali":"bn", "bangla":"bn",
                           "hin":"hi", "hindi":"hi", "jpn":"ja", "japanese":"ja", "kor":"ko", "korean":"ko"]
            let tag = track.language?.lowercased().split { !$0.isLetter }.first.map(String.init) ?? ""
            let raw = ["", "und", "unk", "unknown"].contains(tag)
                ? (words.first { aliases[$0] != nil } ?? "") : tag
            language = aliases[raw] ?? raw
            label = words.joined(separator: " ")
            role = ["commentary", "forced", "sdh", "signs", "songs", "descriptive", "description"].filter(words.contains)
        }
    }

    private let track: Descriptor
    private let occurrence: Int
    private let ordinal: Int

    init?(index: Int, tracks: [EnglishTrack]) {
        guard tracks.indices.contains(index) else { return nil }
        let selected = Descriptor(tracks[index])
        let before = tracks.prefix(index).map(Descriptor.init)
        track = selected
        occurrence = before.filter { $0 == selected }.count
        ordinal = before.filter { $0.language == selected.language && $0.role == selected.role }.count
    }

    func match(in tracks: [EnglishTrack]) -> Int? {
        let options = tracks.map(Descriptor.init)
        let exact = options.indices.filter { options[$0] == track }
        if exact.indices.contains(occurrence) { return exact[occurrence] }
        guard !track.language.isEmpty else { return nil }
        let compatible = options.indices.filter {
            options[$0].language == track.language && options[$0].role == track.role
        }
        return compatible.indices.contains(ordinal) ? compatible[ordinal] : compatible.first
    }
}
