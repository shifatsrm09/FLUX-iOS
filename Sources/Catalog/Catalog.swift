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
    var detail: String? = nil
    var episodes: [EpisodeReference]? = nil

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
    static let picks = (bundled("topPicks", as: [Pick].self) ?? []).map {
        MediaItem(title: $0.title, url: $0.url, poster: $0.posterUrl)
    }

    static func bundled<T: Decodable>(_ name: String, as type: T.Type) -> T? {
        guard let url = Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Resources"),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    static func picks(for server: MediaServer) -> [MediaItem] {
        (bundled("topPicks", as: [Pick].self) ?? []).compactMap { pick in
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

    static func poster(for item: MediaItem) async -> URL? {
        let raw = item.title.removingPercentEncoding ?? item.title
        let year = raw.range(of: #"\b(19|20)\d{2}\b"#, options: .regularExpression).map { String(raw[$0]) }
        let isSeries = item.kind == .directory || raw.localizedCaseInsensitiveContains("series") || raw.localizedCaseInsensitiveContains("season")
        let clean = raw.replacingOccurrences(of: #"\[[^\]]*\]|\([^\)]*\d{4}[^\)]*\)|\b\d{4}\b|\b(1080p|720p|2160p|BluRay|WEBRip|x265|HEVC|Dual Audio)\b"#, with: "", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return nil }
        for type in isSeries ? ["series", "movie"] : ["movie", "series"] {
            guard let encoded = clean.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed), let url = URL(string: "https://v3-cinemeta.strem.io/catalog/\(type)/top/search=\(encoded).json") else { continue }
            do {
                let (data, _) = try await URLSession.shared.data(from: url)
                guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any], let metas = object["metas"] as? [[String: Any]] else { continue }
                for meta in metas {
                    guard let name = meta["name"] as? String, name.localizedCaseInsensitiveContains(clean), let poster = meta["poster"] as? String, let result = URL(string: poster) else { continue }
                    if let year, let release = meta["releaseInfo"] as? String, !release.contains(year) { continue }
                    return result
                }
            } catch { continue }
        }
        return nil
    }

    static func listing(_ item: MediaItem) async throws -> [MediaItem] {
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

    static func directoryItems(_ html: String, base: URL) -> [MediaItem] {
        let links = #"<a\b[^>]*\bhref\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+))"#
        guard let expression = try? NSRegularExpression(pattern: links, options: .caseInsensitive) else { return [] }
        let videoExtensions: Set<String> = ["mp4", "mkv", "avi", "mov", "webm", "wmv", "m4v", "ts", "mpg", "mpeg", "flv", "m3u8", "rmvb", "ogv"]
        let parent = base.standardized.path
        let prefix = parent.hasSuffix("/") ? parent : parent + "/"
        var seen = Set<URL>()
        return expression.matches(in: html, range: NSRange(html.startIndex..., in: html)).compactMap { match in
            guard let capture = (1...3).compactMap({ Range(match.range(at: $0), in: html) }).first else { return nil }
            let link = html[capture].replacingOccurrences(of: "&amp;", with: "&")
            guard let url = MediaItem.webURL(link, relativeTo: base), url.host == base.host,
                  url.port == base.port, url.scheme == base.scheme, url.fragment == nil,
                  url.standardized.path.hasPrefix(prefix), url.standardized.path != parent else { return nil }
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
                var url = source
                if source.host?.lowercased() == "index.circleftp.net",
                   var components = URLComponents(url: source, resolvingAgainstBaseURL: false) {
                    // The desktop client's Circle API adapter uses this BDIX endpoint.
                    components.host = "15.1.4.2"
                    url = components.url ?? source
                }
                let name = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                return MediaItem(title: name.isEmpty ? url.lastPathComponent : name, url: url, detail: season)
            }

            switch self {
            case .movie(let link):
                return [video(link, title)].compactMap { $0 }
            case .seasons(let seasons):
                return seasons.flatMap { season in
                    season.episodes.compactMap { video($0.link, $0.title, season: season.seasonName) }
                }
            }
        }
    }

    let title: String
    let content: Content
}
