import SwiftUI
import UIKit
import ImageIO
import CryptoKit

struct PosterInfo {
    private(set) var name: String
    private(set) var year: String?
    private(set) var imdbID: String?
    private(set) var unknownType = false
    private(set) var conflicting = false
    let episode: String?
    private(set) var series: Bool

    static func key(_ text: String) -> String {
        text.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    init(_ item: MediaItem) {
        self.init(parsing: item)
        let source = item.artworkSource ?? item.url
        let parents = item.posterParents
        if unknownType, let children = item.artworkChildren, children.contains(where: {
            $0.title.range(of: #"(?i)\b(?:season[ ._-]*\d+|s\d+e\d+)\b"#, options: .regularExpression) != nil
        }) {
            series = true
            unknownType = false
        }
        let seasonFolder = parents.first?.title.range(of: #"(?i)^(season|s)[ ._-]*\d+"#, options: .regularExpression) != nil
        if seasonFolder || item.detail?.hasPrefix("Season ") == true {
            series = true
            unknownType = false
        }
        var relatives = parents.map(\.item)
        // A direct search hit can have a dated movie directory but no registered parents.
        if parents.isEmpty, item.kind == .video {
            let folder = source.deletingLastPathComponent()
            if !folder.lastPathComponent.isEmpty {
                relatives.append(MediaItem(title: folder.lastPathComponent, url: folder, kind: .directory))
            }
        }
        if let label = item.posterTitle {
            relatives.insert(MediaItem(title: label, url: source, kind: .directory), at: 0)
        }
        for relative in relatives {
            let other = PosterInfo(parsing: relative)
            let key = Self.key(other.name)
            guard !key.isEmpty, !["documents", "downloads", "movies", "tvshows", "flux"].contains(key) else { continue }
            if series && (!parents.isEmpty || relative.title == item.posterTitle) &&
                (name.isEmpty || (episode != nil && name.allSatisfy(\.isNumber))) {
                name = other.name
            }
            guard key == Self.key(name) else { continue }
            if other.series { series = true; unknownType = false }
            if let year, let parentYear = other.year, year != parentYear { conflicting = true }
            if let imdbID, let parentID = other.imdbID, imdbID != parentID { conflicting = true }
            year = year ?? other.year
            imdbID = imdbID ?? other.imdbID
        }
    }

    func related(to node: PosterNode) -> Bool {
        let other = PosterInfo(node.item)
        guard !conflicting, !other.conflicting else { return false }
        if let imdbID, let otherID = other.imdbID { return imdbID == otherID }
        if let year, let otherYear = other.year, year != otherYear { return false }
        guard series || unknownType, other.series || other.unknownType else { return false }
        let key = Self.key(name)
        return !key.isEmpty && key == Self.key(other.name)
    }

    private init(parsing item: MediaItem) {
        let local = (item.artworkSource ?? item.url).isFileURL
        let source = local && item.kind == .video ? item.url.lastPathComponent : item.title
        let idPattern = #"(?i)(?<![a-z0-9])tt\d{7,10}(?![a-z0-9])"#
        let identifiers = source + " " + (item.artworkSource ?? item.url).lastPathComponent
        imdbID = identifiers.range(of: idPattern, options: .regularExpression).map { identifiers[$0].lowercased() }
        var raw = (source.removingPercentEncoding ?? source).withoutMediaExtension
            .replacingOccurrences(of: "[._]+", with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"(?i)\bTV[ -]+mini[ -]*series\b"#, with: "series", options: .regularExpression)
        if local {
            raw = raw
                .replacingOccurrences(of: #"(?i)^\s*(?:\[[^\]]+\]\s*|(?:www\s+)?[\w-]+\s+(?:com|net|org|to|in|cc|xyz|me|io)\s*[-–|:]\s*)+"#, with: "", options: .regularExpression)
                .replacingOccurrences(of: #"(?i)\s*[-–|]+\s*"#, with: " ", options: .regularExpression)
                .replacingOccurrences(of: #"(?i)\s+(?:\d{3,4}x\d{3,4}|(?:480|576|720|1080|1440|2160|4320)[pi]|4K|HDR10|BDRip|BRRip|DVDRip|HDTV|WEB\s*(?:DL|Rip)|H\s*26[45]|AAC|DTS|10bit|REMUX)\b.*$"#, with: "", options: .regularExpression)
                .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
                .replacingOccurrences(of: #"^\s*\[[^\]]+\]\s*"#, with: "", options: .regularExpression)
                .replacingOccurrences(of: #"\s+\(\d{1,2}\)$"#, with: "", options: .regularExpression)
                .replacingOccurrences(of: #"(?i)\bs(\d{1,2})\s*[-:]?\s*(?:episode|ep|e)\s*[:_-]?\s*(\d{1,3})\b"#, with: "S$1E$2", options: .regularExpression)
                .replacingOccurrences(of: #"(?i)\s+(?:complete|remastered|extended|multi audio|2160p|uhd)\b.*$"#, with: "", options: .regularExpression)
        }
        func match(_ pattern: String) -> String? {
            raw.range(of: pattern, options: .regularExpression).map { String(raw[$0]) }
        }
        let episodePattern = #"(?i)\b(?:s\d{1,2}\s*e\d{1,3}|(?:episode|ep|e)\s*\d{1,3})\b"#
        episode = match(episodePattern)?.uppercased()
        let path = (item.artworkSource ?? item.url).deletingLastPathComponent().path
        let movieFolder = path.range(of: #"(?i)\bmovies?\b"#, options: .regularExpression) != nil
        let seriesFolder = path.range(of: #"(?i)\b(?:series|tv shows|season[ ._-]*\d+)\b"#, options: .regularExpression) != nil
        series = episode != nil || seriesFolder || match(#"(?i)\b(?:series|season|s\d{1,2})\b"#) != nil
        unknownType = !series && !movieFolder && item.kind != .video
        let suffix = #"(?i)\b(?:(?:tv[ -]+)?(?:mini[ -]*)?series|season|s\d{1,2}|(?:480|720|1080|2160)p|4k|blu[- ]?ray|web[ -]?(?:rip|dl)|[xh]26[45]|hevc|dual audio)\b.*$"#
        let title = raw.replacingOccurrences(of: episodePattern + ".*$", with: "", options: .regularExpression)
            .replacingOccurrences(of: suffix, with: "", options: .regularExpression)
        let rangeYear = raw.range(of: #"\b(?:19|20)\d{2}(?=\s*[-–—]\s*(?:19|20)\d{2})"#, options: .regularExpression)
        let date = title.range(of: #"\b(?:19|20)\d{2}(?=\s*[-–—]\s*(?:19|20)\d{2})"#, options: .regularExpression)
            ?? title.range(of: #"\b(?:19|20)\d{2}\b(?!.*\b(?:19|20)\d{2}\b)"#, options: .regularExpression)
        let trim = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "-()[]"))
        let prefix = date.map { String(title[..<$0.lowerBound]).trimmingCharacters(in: trim) } ?? ""
        let seriesYear = match(#"(?i)(?:mini[ -]*)?series[ ,:(]+(?:19|20)\d{2}\b"#)
        let premiere = rangeYear.map { String(raw[$0]) } ?? seriesYear.map { String($0.suffix(4)) }
        year = premiere ?? (prefix.isEmpty ? nil : date.map { String(title[$0]) })
        name = (prefix.isEmpty ? title : prefix)
            .replacingOccurrences(of: #"\[[^\]]*\]"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: trim)
    }
}

struct PosterArtwork: View {
    let item: MediaItem
    @State private var artwork: UIImage?
    @State private var needsFallback = false
    @State private var retry = 0
    private static let posterAvailable = Notification.Name("FLUX.posterAvailable")
    nonisolated private static let images = PosterCache<UIImage>(limit: 32)
    @AppStorage("posterLookup") private var lookup = true

    var body: some View {
        let info = PosterInfo(item)
        Color.clear.overlay {
            if let artwork {
                Image(uiImage: artwork).resizable().scaledToFill()
            } else {
                fallback(info)
            }
        }
        .clipped()
        .accessibilityHidden(true)
        .onReceive(NotificationCenter.default.publisher(for: Self.posterAvailable)) { event in
            guard needsFallback, let source = event.object as? MediaItem else { return }
            if item.posterParents.contains(where: { $0.id == PosterNode(source).id }) ||
                source.posterParents.contains(where: { $0.id == PosterNode(item).id }) {
                retry += 1
            }
        }
        .task(id: retry) {
            needsFallback = false
            artwork = nil
            let result = await Self.resolve(item, lookup: lookup)
            guard !Task.isCancelled else { return }
            artwork = result?.image
            if let result, result.direct {
                NotificationCenter.default.post(name: Self.posterAvailable, object: item)
            } else if result == nil {
                needsFallback = true
            }
        }
        .id(item)
        .id(lookup)
    }

    static func resolve(_ item: MediaItem, lookup: Bool) async -> PosterResolver.Match<UIImage>? {
        if (item.artworkSource ?? item.url).isFileURL, let cover = await localCover(item) {
            return PosterResolver.Match(image: cover, direct: true)
        }
        let imported = (item.artworkSource ?? item.url).isFileURL
        return await PosterResolver.resolve(item, lookup: lookup) { url in
            // MetaHub can serve unrelated artwork for one size of a valid title.
            // Resolve even saved links by ID before consulting the image cache.
            if url.host == "images.metahub.space", url.path.hasPrefix("/poster/") {
                guard let id = url.pathComponents.first(where: {
                    $0.range(of: #"^tt[0-9]{7,10}$"#, options: .regularExpression) != nil
                }) else { return nil }
                return await images.resolve("imdb-art:" + id) {
                    await imdbArtwork(id)
                }
            }
            return await Self.images.resolve((imported ? "library:" : "") + url.absoluteString) {
                if imported { return await importedPoster(url) }
                return await Self.thumbnail(url)
            }
        }
    }

    nonisolated private static func imdbArtwork(_ id: String) async -> UIImage? {
        let directory = URL.cachesDirectory.appendingPathComponent("LibraryPosters", isDirectory: true)
        let file = directory.appendingPathComponent("imdb-" + id + ".jpg")
        if let data = try? Data(contentsOf: file), let image = thumbnail(data) { return image }
        guard let url = URL(string: "https://v3.sg.media-imdb.com/suggestion/t/\(id).json"),
              let data = try? await Catalog.request(URLRequest(url: url, timeoutInterval: 8)),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = object["d"] as? [[String: Any]],
              let record = results.first(where: { $0["id"] as? String == id }),
              let art = record["i"] as? [String: Any],
              let address = art["imageUrl"] as? String else { return nil }
        let sized = address.replacingOccurrences(of: "._V1_.jpg", with: "._V1_QL85_UX500_.jpg")
        guard let poster = MediaItem.webURL(sized), poster.scheme == "https",
              poster.host == "m.media-amazon.com",
              let bytes = try? await Catalog.request(URLRequest(url: poster, timeoutInterval: 12)),
              let image = thumbnail(bytes) else { return nil }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? bytes.write(to: file, options: .atomic)
        return image
    }

    // Cache only the selected artwork. Titles alone cannot distinguish remakes.
    nonisolated private static func importedPoster(_ url: URL) async -> UIImage? {
        let directory = URL.cachesDirectory.appendingPathComponent("LibraryPosters", isDirectory: true)
        let digest = SHA256.hash(data: Data(url.absoluteString.utf8)).map { String(format: "%02x", $0) }.joined()
        let file = directory.appendingPathComponent(digest + ".jpg")
        if let data = try? Data(contentsOf: file), let image = thumbnail(data) { return image }
        guard let image = await thumbnail(url) else { return nil }
        if let data = image.jpegData(compressionQuality: 0.9) {
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try? data.write(to: file, options: .atomic)
        }
        return image
    }

    nonisolated private static func localCover(_ item: MediaItem) async -> UIImage? {
        let root = URL.documentsDirectory.resolvingSymlinksInPath().path + "/"
        let folder = item.kind == .directory ? item.url : item.url.deletingLastPathComponent()
        var stems = item.kind == .video ? [item.url.deletingPathExtension()] : []
        var visited = Set<URL>()
        let info = PosterInfo(item)
        let family = item.posterParents.filter { info.related(to: $0) }.map(\.url)
        let directories = item.kind == .directory || info.series ? [folder] + family : family
        for directory in directories where directory.isFileURL {
            guard visited.insert(directory).inserted else { continue }
            guard directory.resolvingSymlinksInPath().path.hasPrefix(root) else { continue }
            for name in ["poster", "cover", "folder"] {
                stems.append(directory.appendingPathComponent(name))
            }
        }
        for stem in stems {
            for ext in ["jpg", "jpeg", "png", "webp"] {
                let url = stem.appendingPathExtension(ext)
                guard FileManager.default.fileExists(atPath: url.path),
                      url.resolvingSymlinksInPath().path.hasPrefix(root) else { continue }
                if let image = await images.resolve(url.absoluteString, lookup: { await thumbnail(url) }) {
                    return image
                }
            }
        }
        return nil
    }

    // Decode once off the main actor and keep card-sized pixels in the shared cache.
    nonisolated private static func thumbnail(_ url: URL) async -> UIImage? {
        let bytes: Data?
        if url.isFileURL {
            bytes = try? Data(contentsOf: url, options: .mappedIfSafe)
        } else {
            bytes = try? await Catalog.request(URLRequest(url: url, timeoutInterval: 15))
        }
        guard let data = bytes else { return nil }
        return thumbnail(data)
    }

    nonisolated private static func thumbnail(_ data: Data) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: 720
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: image)
    }

    // Desktop Theme.js uses a signed 32-bit hash of the title's UTF-16 units.
    private static let palette: [(Int, Int)] = [
        (0x8A1C2B, 0x16070B), (0x1F3A6E, 0x070B16), (0x4B2380, 0x0C0716),
        (0x0E5A57, 0x041211), (0x8A4B14, 0x150B04), (0x7A1F5C, 0x14060F),
        (0x1B5E86, 0x06111A), (0x6B6A12, 0x121105), (0x2C6B2A, 0x08130A),
        (0x8C2A3F, 0x150810), (0x3A3F9E, 0x0A0B1A), (0xA0521C, 0x180B04)
    ]

    private func fallback(_ info: PosterInfo) -> some View {
        let folder = item.kind == .directory
        let hash = item.title.utf16.reduce(Int32(0)) { ($0 &* 31) &+ Int32($1) }
        let pair = folder ? (0x383A40, 0x313338) : Self.palette[abs(Int(hash)) % Self.palette.count]
        let colors = [pair.0, pair.1].map { rgb in
            Color(red: Double(rgb >> 16) / 255, green: Double((rgb >> 8) & 255) / 255,
                  blue: Double(rgb & 255) / 255)
        }
        return LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom)
            .overlay {
                GeometryReader { proxy in
                    let size = min(proxy.size.width * 0.44, proxy.size.height * 0.34, 64)
                    VStack(spacing: size * 0.18) {
                        if folder {
                            ZStack {
                                RoundedRectangle(cornerRadius: 6).fill(.white.opacity(0.08))
                                    .rotationEffect(.degrees(-9)).offset(y: -size * 0.12)
                                RoundedRectangle(cornerRadius: 6).fill(.white.opacity(0.11))
                                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(.white.opacity(0.19)))
                                Image(systemName: "folder").font(.system(size: size * 0.44))
                            }.frame(width: size * 1.48, height: size)
                        } else {
                            Image(systemName: info.series ? "tv" : "film")
                                .font(.system(size: size * 0.48))
                                .frame(width: size, height: size)
                                .background(.white.opacity(0.1), in: RoundedRectangle(cornerRadius: size * 0.32))
                                .overlay(RoundedRectangle(cornerRadius: size * 0.32).stroke(.white.opacity(0.16)))
                                .background(Circle().fill(.white.opacity(0.07)).scaleEffect(2.2))
                            Text(info.episode ?? info.year ?? (info.series ? "EPISODE" : "MOVIE"))
                                .font(.system(size: min(10, size * 0.3), weight: .bold))
                                .tracking(0.8).lineLimit(1).minimumScaleFactor(0.6)
                                .padding(.horizontal, 6).padding(.vertical, 3)
                                .background(.white.opacity(0.12), in: Capsule())
                                .overlay(Capsule().stroke(.white.opacity(0.18)))
                        }
                    }
                    .foregroundStyle(.white.opacity(0.88))
                    .frame(width: proxy.size.width, height: proxy.size.height)
                }
            }
    }
}
