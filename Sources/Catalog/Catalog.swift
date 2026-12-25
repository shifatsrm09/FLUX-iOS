import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

struct MediaItem: Codable, Hashable, Identifiable {
    enum Kind: String, Codable {
        case video, directory, circleCategory, circlePost, icc
    }

    let title: String
    let url: URL
    var kind: Kind = .video
    var poster: URL? = nil
    var posterTitle: String? = nil
    var detail: String? = nil
    var episodes: [EpisodeReference]? = nil
    var artworkSource: URL?
    var artworkParents: [PosterNode]?
    var artworkChildren: [PosterNode]?

    struct EpisodeReference: Codable, Hashable {
        let title: String
        let url: URL
        let season: String?
    }

    var id: URL { url }

    static func webURL(_ address: String, relativeTo base: URL? = nil) -> URL? {
        let address = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !address.isEmpty,
              let url = URL(string: address, relativeTo: base)?.absoluteURL,
              let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = url.host, !host.isEmpty, url.user == nil, url.password == nil else { return nil }
        return url
    }
}

enum Catalog {
    struct Category: Decodable, Identifiable {
        let id: String
        let name: String
        let group: String
        let url: URL
    }

    struct Pick: Decodable {
        let title: String
        let url: URL
        let posterUrl: URL?
        let altUrl: URL?
        let circleUrl: URL?
    }

    static let dhaka = bundled("media_library", as: [Category].self) ?? []
    private static let topPicks = (bundled("topPicks", as: [Pick].self) ?? []).map { pick in
        Pick(title: pick.title, url: pick.url, posterUrl: pick.posterUrl, altUrl: pick.altUrl,
             circleUrl: pick.circleUrl.map(circleStreamURL))
    }

    // Keep title cleanup independent of the formats accepted by browsing and imports.
    private static let commonExtensions: Set<String> = [
        "mp4", "mkv", "avi", "mov", "webm", "wmv", "m4v", "ts", "mpg", "mpeg", "flv"
    ]
    static let videoExtensions = commonExtensions.union(["m3u8", "rmvb", "ogv"])
    static let titleExtensions = commonExtensions.union(["m2ts", "iso"])

    static func bundled<T: Decodable>(_ name: String, as type: T.Type) -> T? {
        guard let url = Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Resources"),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    static func circleStreamURL(_ source: URL) -> URL {
        guard source.host?.lowercased() == "index.circleftp.net",
              var parts = URLComponents(url: source, resolvingAgainstBaseURL: false) else { return source }
        parts.host = "15.1.4.2"
        return parts.url ?? source
    }

    static func picks(for server: MediaServer) -> [MediaItem] {
        picksByServer[server] ?? []
    }

    private static let picksByServer = Dictionary(uniqueKeysWithValues: MediaServer.allCases.map { ($0, makePicks($0)) })
    private static let posters: [URL: URL] = {
        var result: [URL: URL] = [:]
        for pick in topPicks {
            for url in [pick.url, pick.altUrl, pick.circleUrl].compactMap({ $0 }) where result[url] == nil {
                result[url] = pick.posterUrl
            }
        }
        return result
    }()

    private static func makePicks(_ server: MediaServer) -> [MediaItem] {
        topPicks.compactMap { pick in
            let url: URL?
            switch server {
            case .dhaka: url = pick.url
            case .icc: url = pick.altUrl
            case .circle: url = pick.circleUrl
            }
            guard let url else { return nil }
            return MediaItem(title: pick.title, url: url, kind: server == .icc ? .icc : .video, poster: pick.posterUrl)
        }
    }

    private static let posterCache = PosterCache<PosterDecision>(limit: 512)

    static func poster(for item: MediaItem, info: PosterInfo, lookup: Bool = true) async -> URL? {
        if let poster = item.poster { return poster }
        let source = item.artworkSource ?? item.url
        if let poster = posters[circleStreamURL(source)] ?? posters[source] { return poster }
        guard lookup else { return nil }

        return await lookupPoster(info)
    }

    enum PosterDecision: Sendable {
        case matched(URL)
        case ambiguous
    }

    static func lookupPoster(_ info: PosterInfo) async -> URL? {
        guard case let .matched(url)? = await posterDecision(info) else { return nil }
        return url
    }

    static func posterDecision(_ info: PosterInfo) async -> PosterDecision? {
        guard !Task.isCancelled, UserDefaults.standard.object(forKey: "posterLookup") as? Bool ?? true else { return nil }
        if info.conflicting { return .ambiguous }
        if let id = info.imdbID, let url = URL(string: "https://images.metahub.space/poster/medium/\(id)/img") {
            return .matched(url)
        }
        let key = PosterInfo.key(info.name)
        guard !key.isEmpty else { return nil }
        let type = info.unknownType ? "unknown" : (info.series ? "series" : "movie")
        let cacheKey = "\(type):\(key):\(info.year ?? "")"
        return await posterCache.resolve(cacheKey) { await lookup(info, key: key) }
    }

    private static func lookup(_ info: PosterInfo, key: String) async -> PosterDecision? {
        guard let query = info.name.addingPercentEncoding(withAllowedCharacters: .alphanumerics) else { return nil }
        let types = info.unknownType ? ["series", "movie"] : [info.series ? "series" : "movie"]
        var identities = Set<String>()
        var image: URL?
        var incomplete = false
        for type in types {
            guard !Task.isCancelled,
                  let url = URL(string: "https://v3-cinemeta.strem.io/catalog/\(type)/top/search=\(query).json") else { return nil }
            guard let data = try? await request(URLRequest(url: url, timeoutInterval: 10)),
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let metas = object["metas"] as? [[String: Any]] else {
                incomplete = true
                continue
            }
            for meta in metas {
                guard let title = meta["name"] as? String, PosterInfo.key(title) == key,
                      (meta["type"] as? String ?? type) == type else { continue }
                let release = meta["releaseInfo"] as? String
                if let year = info.year, release?.hasPrefix(year) != true { continue }
                let address = meta["poster"] as? String
                let id = meta["imdb_id"] as? String ?? meta["id"] as? String ?? address
                guard let id else { return .ambiguous }
                identities.insert(id)
                if identities.count > 1 { return .ambiguous }
                if let address, let url = MediaItem.webURL(address) {
                    if url.host == "images.metahub.space", id.hasPrefix("tt"),
                       !url.pathComponents.contains(id) { continue }
                    image = url
                }
            }
        }
        if incomplete && info.unknownType { return nil }
        if let image { return .matched(image) }

        // A second catalog must agree with any known identity, including when
        // the first catalog listed the title but supplied no usable artwork.
        guard !Task.isCancelled, let first = info.name.lowercased().first, first.isASCII,
              first.isLetter || first.isNumber,
              let url = URL(string: "https://v3.sg.media-imdb.com/suggestion/\(first)/\(query).json"),
              let data = try? await request(URLRequest(url: url, timeoutInterval: 8)),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = object["d"] as? [[String: Any]] else { return nil }
        for result in results {
            guard let name = result["l"] as? String, PosterInfo.key(name) == key,
                  let kind = result["qid"] as? String,
                  let id = result["id"] as? String else { continue }
            let series = ["tvSeries", "tvMiniSeries"].contains(kind)
            guard series || ["movie", "tvMovie", "short"].contains(kind),
                  info.unknownType || series == info.series else { continue }
            if let year = info.year, result["y"] as? Int != Int(year) { continue }
            identities.insert(id)
            if identities.count > 1 { return .ambiguous }
            guard let art = result["i"] as? [String: Any], let address = art["imageUrl"] as? String else { continue }
            let sized = address.replacingOccurrences(of: "._V1_.jpg", with: "._V1_QL85_UX500_.jpg")
            if let url = MediaItem.webURL(sized), url.host == "m.media-amazon.com" { image = url }
        }
        return image.map(PosterDecision.matched)
    }

    static func listing(_ item: MediaItem) async throws -> [MediaItem] {
        #if canImport(UIKit)
        if item.url.scheme == "flux-package" {
            guard let listing = MediaPackage.listings[item.url] else { throw URLError(.fileDoesNotExist) }
            return listing()
        }
        #endif
        let children = try await rawListing(item).map { $0.withPosterParent(item) }
        await PosterIndex.shared.register(children, under: item)
        return children
    }

    private static func rawListing(_ item: MediaItem) async throws -> [MediaItem] {
        if item.kind == .directory,
           let items = try? await h5ai(item.url, query: nil), !items.isEmpty { return items }

        let request = URLRequest(url: item.url, timeoutInterval: 20)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let response = response as? HTTPURLResponse,
              (200..<300).contains(response.statusCode) else { throw URLError(.badServerResponse) }

        switch item.kind {
        case .directory:
            guard let html = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1)
            else { throw URLError(.cannotDecodeContentData) }
            return directoryItems(html, base: response.url ?? item.url)
        case .circleCategory:
            let page = try JSONDecoder().decode(CirclePage.self, from: data)
            return page.posts.compactMap { post in
                guard post.id > 0 else { return nil }
                var url = item.url.deletingLastPathComponent().appendingPathComponent("posts").appendingPathComponent(String(post.id))
                if var components = URLComponents(url: url, resolvingAgainstBaseURL: false) {
                    components.query = nil
                    url = components.url ?? url
                }
                return MediaItem(title: post.title, url: url, kind: .circlePost)
            }
        case .circlePost:
            let post = try JSONDecoder().decode(CirclePost.self, from: data)
            return post.content.items(title: post.title, base: item.url)
        case .icc:
            guard let html = String(data: data, encoding: .utf8) else { throw URLError(.cannotDecodeContentData) }
            return iccItems(html, base: response.url ?? item.url)
        case .video:
            return []
        }
    }

    static func isImmediateChild(_ target: URL, of base: URL) -> Bool {
        guard target.host == base.host, target.port == base.port, target.scheme == base.scheme,
              target.fragment == nil else { return false }
        let parent = base.standardized.pathComponents
        let child = target.standardized.pathComponents
        return child.count == parent.count + 1 && child.starts(with: parent)
            && ![".", ".."].contains(target.lastPathComponent)
    }

    static func directoryItems(_ html: String, base: URL) -> [MediaItem] {
        let links = #"<a\b[^>]*\bhref\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+))"#
        guard let expression = try? NSRegularExpression(pattern: links, options: .caseInsensitive) else { return [] }
        var seen = Set<URL>()
        return expression.matches(in: html, range: NSRange(html.startIndex..., in: html)).compactMap { match in
            guard let capture = (1...3).compactMap({ Range(match.range(at: $0), in: html) }).first else { return nil }
            let link = html[capture].replacingOccurrences(of: "&amp;", with: "&")
            guard let url = MediaItem.webURL(link, relativeTo: base), isImmediateChild(url, of: base) else { return nil }
            let folder = url.hasDirectoryPath
            guard (folder || videoExtensions.contains(url.pathExtension.lowercased())),
                  seen.insert(url).inserted else { return nil }
            return MediaItem(title: url.lastPathComponent, url: url, kind: folder ? .directory : .video)
        }
    }
}

private struct CirclePage: Decodable {
    struct Post: Decodable {
        let id: Int
        let title: String
    }

    let posts: [Post]
}

private struct CirclePost: Decodable {
    struct Season: Decodable {
        struct Episode: Decodable {
            let title: String?
            let link: String?
        }

        let seasonName: String?
        let episodes: [Episode]
    }

    enum Content: Decodable {
        case movie(String)
        case seasons([Season])

        init(from decoder: Decoder) throws {
            let value = try decoder.singleValueContainer()
            if let link = try? value.decode(String.self) {
                self = .movie(link)
            } else {
                self = .seasons(try value.decode([Season].self))
            }
        }

        func items(title: String, base: URL) -> [MediaItem] {
            func video(_ link: String?, _ title: String?, season: String? = nil) -> MediaItem? {
                guard let link, let source = MediaItem.webURL(link, relativeTo: base) else { return nil }
                let url = Catalog.circleStreamURL(source)
                let name = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                return MediaItem(title: name.isEmpty ? url.lastPathComponent : name, url: url, detail: season)
            }

            switch self {
            case .movie(let link):
                return [video(link, title)].compactMap { $0 }
            case .seasons(let seasons):
                return seasons.flatMap { season in
                    season.episodes.compactMap { episode -> MediaItem? in
                        guard var item = video(episode.link, episode.title, season: season.seasonName) else { return nil }
                        item.posterTitle = title
                        return item
                    }
                }
            }
        }
    }

    let title: String
    let content: Content
}

actor PosterCache<Value: Sendable> {
    private final class Entry {
        let value: Value?
        let expires: Date
        init(_ value: Value?) {
            self.value = value
            expires = Date().addingTimeInterval(value == nil ? 60 : 3600)
        }
    }

    private var pending: [String: Task<Value?, Never>] = [:]
    private let results = NSCache<NSString, Entry>()

    init(limit: Int) {
        results.countLimit = limit
    }

    func resolve(_ key: String, lookup: @escaping @Sendable () async -> Value?) async -> Value? {
        if let hit = results.object(forKey: key as NSString), hit.expires > Date() { return hit.value }
        if let task = pending[key] { return await task.value }
        guard !Task.isCancelled else { return nil }
        // A disappearing card must not cancel another episode's lookup.
        let task = Task { await lookup() }
        pending[key] = task
        let result = await task.value
        pending[key] = nil
        results.setObject(Entry(result), forKey: key as NSString)
        return result
    }
}
