import SwiftUI
import UIKit
import ImageIO
import CryptoKit

struct PosterInfo {
    let name: String
    let year: String?
    let episode: String?
    let series: Bool

    static func key(_ text: String) -> String {
        text.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    init(_ item: MediaItem) {
        let local = (item.artworkSource ?? item.url).isFileURL
        let source = local && item.kind == .video ? item.url.lastPathComponent : item.title
        var raw = (source.removingPercentEncoding ?? source).withoutMediaExtension
            .replacingOccurrences(of: "[._]+", with: " ", options: .regularExpression)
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
        let movieFolder = item.url.path.range(of: #"(?i)\bmovies?\b"#, options: .regularExpression) != nil
        series = episode != nil || (item.kind == .directory && !movieFolder) || match(#"(?i)\b(?:series|season|s\d{1,2})\b"#) != nil
        let suffix = #"(?i)\b(?:(?:tv[ -]+)?(?:mini[ -]*)?series|season|s\d{1,2}|(?:480|720|1080|2160)p|4k|blu[- ]?ray|web[ -]?(?:rip|dl)|[xh]26[45]|hevc|dual audio)\b.*$"#
        let title = raw.replacingOccurrences(of: episodePattern + ".*$", with: "", options: .regularExpression)
            .replacingOccurrences(of: suffix, with: "", options: .regularExpression)
        let rangeYear = raw.range(of: #"\b(?:19|20)\d{2}(?=\s*[-–—]\s*(?:19|20)\d{2})"#, options: .regularExpression)
        let date = title.range(of: #"\b(?:19|20)\d{2}(?=\s*[-–—]\s*(?:19|20)\d{2})"#, options: .regularExpression)
            ?? title.range(of: #"\b(?:19|20)\d{2}\b(?!.*\b(?:19|20)\d{2}\b)"#, options: .regularExpression)
        let trim = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "-()[]"))
        let prefix = date.map { String(title[..<$0.lowerBound]).trimmingCharacters(in: trim) } ?? ""
        let premiere = rangeYear.map { String(raw[$0]) }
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
        if lookup, let poster = seriesPoster(item) {
            let image = await images.resolve(poster.absoluteString) {
                let directory = URL.cachesDirectory.appendingPathComponent("LibraryPosters", isDirectory: true)
                let file = directory.appendingPathComponent("tt0185906.jpg")
                if let data = try? Data(contentsOf: file), let cached = thumbnail(data) { return cached }
                guard let data = try? await Catalog.request(URLRequest(url: poster, timeoutInterval: 10)),
                      let decoded = thumbnail(data) else { return nil }
                try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                try? data.write(to: file, options: .atomic)
                return decoded
            }
            if let image {
                await PosterIndex.shared.remember(poster, for: item)
                return PosterResolver.Match(image: image, direct: true)
            }
        }
        var candidate = item
        if lookup, item.url.isFileURL, item.poster == nil {
            let info = PosterInfo(item)
            if let poster = packagePosters[PosterInfo.key(info.name)]?.first(where: {
                $0.series == info.series && (info.year == nil || $0.year == info.year)
            }) {
                candidate.poster = poster.url
            } else if !info.series {
                candidate.poster = bundledPosters[PosterInfo.key(info.name)]?.first {
                    info.year == nil || $0.year == info.year
                }?.url
            }
        }
        if lookup, (item.artworkSource ?? item.url).isFileURL {
            if let image = await importedPoster(candidate) {
                return PosterResolver.Match(image: image, direct: true)
            }
            // A standalone movie should never borrow an unrelated folder's artwork.
            if item.kind == .video, !PosterInfo(item).series, item.posterParents.isEmpty { return nil }
        }
        return await PosterResolver.resolve(candidate, lookup: lookup) { url in
            await Self.images.resolve(url.absoluteString) { await Self.thumbnail(url) }
        }
    }

    private static func seriesPoster(_ item: MediaItem) -> URL? {
        // Cinemeta also lists a different series with this title from 2008.
        let titles = [item.title] + [item.posterTitle].compactMap { $0 } + item.posterParents.map(\.title)
        let matches = titles.filter { title in
            title.range(of: #"(?i)^\s*(?:\[[^\]]+\]\s*)?(?:HBO[ ._-]+)?band[ ._-]+of[ ._-]+brothers(?:$|[^a-z])"#,
                        options: .regularExpression) != nil
        }
        guard !matches.isEmpty, !matches.contains(where: {
            $0.range(of: #"(?<!\d)2008(?!\d)"#, options: .regularExpression) != nil
        }) else { return nil }
        return URL(string: "https://images.metahub.space/poster/medium/tt0185906/img")
    }

    nonisolated private static func importedPoster(_ item: MediaItem) async -> UIImage? {
        let info = PosterInfo(item)
        let key = PosterInfo.key(info.name)
        guard !key.isEmpty, !Task.isCancelled else { return nil }
        let identity = "import:\(info.series):\(key):\(info.year ?? "")"
        return await images.resolve(identity) {
            let directory = URL.cachesDirectory.appendingPathComponent("LibraryPosters", isDirectory: true)
            let digest = SHA256.hash(data: Data(identity.utf8)).map { String(format: "%02x", $0) }.joined()
            let file = directory.appendingPathComponent(digest + ".jpg")
            if let data = try? Data(contentsOf: file), let image = thumbnail(data) { return image }
            func save(_ image: UIImage, from url: URL) async -> UIImage {
                if let data = image.jpegData(compressionQuality: 0.9) {
                    try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                    try? data.write(to: file, options: .atomic)
                }
                await PosterIndex.shared.remember(url, for: item)
                return image
            }
            func fetch(_ url: URL) async -> UIImage? {
                await images.resolve(url.absoluteString) { await thumbnail(url) }
            }
            if let url = await Catalog.lookupPoster(info), let image = await fetch(url) {
                return await save(image, from: url)
            }
            if let url = await alternatePoster(info), let image = await fetch(url) {
                return await save(image, from: url)
            }
            if let url = item.poster, let image = await fetch(url) {
                return await save(image, from: url)
            }
            return nil
        }
    }

    // A separate image host also covers a missing or broken Cinemeta poster.
    nonisolated private static func alternatePoster(_ info: PosterInfo) async -> URL? {
        let title = info.name.lowercased().folding(options: .diacriticInsensitive, locale: .current)
        guard let first = title.first, first.isASCII, first.isLetter || first.isNumber,
              let query = title.addingPercentEncoding(withAllowedCharacters: .alphanumerics),
              let url = URL(string: "https://v3.sg.media-imdb.com/suggestion/\(first)/\(query).json"),
              let data = try? await Catalog.request(URLRequest(url: url, timeoutInterval: 8)),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = object["d"] as? [[String: Any]] else { return nil }
        let key = PosterInfo.key(title)
        for result in results {
            guard let name = result["l"] as? String,
                  PosterInfo.key(name.folding(options: .diacriticInsensitive, locale: .current)) == key,
                  let type = result["qid"] as? String,
                  ["movie", "tvMovie", "tvSeries", "tvMiniSeries", "short"].contains(type),
                  let image = result["i"] as? [String: Any],
                  let address = image["imageUrl"] as? String else { continue }
            if let year = info.year, let release = result["y"] as? Int, String(release) != year { continue }
            let sized = address.replacingOccurrences(of: "._V1_.jpg", with: "._V1_QL85_UX500_.jpg")
            if let poster = MediaItem.webURL(sized), poster.host == "m.media-amazon.com" { return poster }
        }
        return nil
    }

    private static let packagePosters: [String: [(series: Bool, year: String?, url: URL)]] = {
        var result: [String: [(series: Bool, year: String?, url: URL)]] = [:]
        for package in MediaPackage.catalogs {
            for entry in package.phases.flatMap(\.allEntries) {
                let year = entry.date.range(of: #"(?:19|20)\d{2}"#, options: .regularExpression)
                    .map { String(entry.date[$0]) }
                result[PosterInfo.key(entry.title), default: []].append((entry.series == true, year, entry.poster))
            }
        }
        return result
    }()

    private static let bundledPosters: [String: [(year: String?, url: URL)]] = {
        var result: [String: [(year: String?, url: URL)]] = [:]
        for movie in Catalog.picks(for: .dhaka) {
            guard let url = movie.poster else { continue }
            let info = PosterInfo(movie)
            result[PosterInfo.key(info.name), default: []].append((info.year, url))
        }
        return result
    }()

    nonisolated private static func localCover(_ item: MediaItem) async -> UIImage? {
        let root = URL.documentsDirectory.resolvingSymlinksInPath().path + "/"
        let folder = item.kind == .directory ? item.url : item.url.deletingLastPathComponent()
        var stems = item.kind == .video ? [item.url.deletingPathExtension()] : []
        var visited = Set<URL>()
        for directory in [folder] + item.posterParents.map(\.url) where directory.isFileURL {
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
