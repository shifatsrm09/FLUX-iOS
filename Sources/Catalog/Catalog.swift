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

    static let icc = bundled("icc_library", as: [Category].self) ?? []
    static let dhaka = bundled("media_library", as: [Category].self) ?? []
    static let circle = bundled("circle_library", as: [Category].self) ?? []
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

    private static let posterCache = PosterCache<URL>(limit: 512)

    static func poster(for item: MediaItem, info: PosterInfo, lookup: Bool = true) async -> URL? {
        if let poster = item.poster { return poster }
        let source = item.artworkSource ?? item.url
        if let poster = posters[circleStreamURL(source)] ?? posters[source] { return poster }
        guard lookup else { return nil }

        return await lookupPoster(info)
    }

    static func lookupPoster(_ info: PosterInfo) async -> URL? {
        guard UserDefaults.standard.object(forKey: "posterLookup") as? Bool ?? true else { return nil }
        let key = PosterInfo.key(info.name)
        guard !key.isEmpty else { return nil }
        let cacheKey = "\(info.series):\(key):\(info.year ?? "")"
        guard !Task.isCancelled else { return nil }
        return await posterCache.resolve(cacheKey) { await lookup(info, key: key) }
    }

    private static func lookup(_ info: PosterInfo, key: String) async -> URL? {
        guard let encoded = info.name.addingPercentEncoding(withAllowedCharacters: .alphanumerics) else { return nil }
        for type in info.series ? ["series", "movie"] : ["movie", "series"] {
            guard !Task.isCancelled,
                  let url = URL(string: "https://v3-cinemeta.strem.io/catalog/\(type)/top/search=\(encoded).json") else { return nil }
            do {
                let data = try await request(URLRequest(url: url, timeoutInterval: 10))
                guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let metas = object["metas"] as? [[String: Any]] else { continue }
                for meta in metas {
                    guard let name = meta["name"] as? String, PosterInfo.key(name) == key,
                          let poster = meta["poster"] as? String, let result = MediaItem.webURL(poster) else { continue }
                    if let year = info.year, let release = meta["releaseInfo"] as? String, !release.hasPrefix(year) { continue }
                    return result
                }
            } catch { continue }
        }
        return nil
    }

    static func listing(_ item: MediaItem) async throws -> [MediaItem] {
        let children = try await rawListing(item).map { $0.withPosterParent(item) }
        await PosterIndex.shared.register(children, under: item)
        return children
    }

    private static func rawListing(_ item: MediaItem) async throws -> [MediaItem] {
        if item.kind == .directory,
           let items = try? await h5ai(item.url, query: nil), !items.isEmpty { return items }

        var target = item.url
        if item.kind == .icc,
           let token = UserDefaults.standard.string(forKey: "iccSession"), !token.isEmpty,
           var components = URLComponents(url: target, resolvingAgainstBaseURL: false) {
            components.queryItems = (components.queryItems ?? []).filter { $0.name != "session" } + [URLQueryItem(name: "session", value: token)]
            target = components.url ?? target
        }
        let request = URLRequest(url: target, timeoutInterval: 20)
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
