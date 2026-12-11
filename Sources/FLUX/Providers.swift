import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

enum MediaServer: String, CaseIterable, Identifiable {
    case dhaka = "Dhaka Flix"
    case icc = "ICC FTP"
    case circle = "Circle FTP"
    var id: String { rawValue }
    var categories: [Catalog.Category] {
        switch self {
        case .dhaka: return Catalog.dhaka
        case .icc: return Catalog.icc
        case .circle: return Catalog.circle
        }
    }
    var kind: MediaItem.Kind {
        switch self {
        case .dhaka: return .directory
        case .icc: return .icc
        case .circle: return .circleCategory
        }
    }
}

extension Catalog {
    static let videoExtensions: Set<String> = ["mp4", "mkv", "avi", "mov", "webm", "wmv", "m4v", "ts", "mpg", "mpeg", "flv", "m3u8", "rmvb", "ogv"]

    static func request(_ request: URLRequest) async throws -> Data {
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let response = response as? HTTPURLResponse, (200..<300).contains(response.statusCode)
        else { throw URLError(.badServerResponse) }
        return data
    }

    static func h5ai(_ url: URL, query: String?) async throws -> [MediaItem] {
        // The desktop posts each search to the category URL itself. `href`
        // remains the encoded category path in the JSON payload.
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let key = query == nil ? "items" : "search"
        var options: [String: Any] = ["href": URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedPath ?? url.path]
        if let query {
            options["pattern"] = query.trimmingCharacters(in: .whitespacesAndNewlines)
            options["ignorecase"] = true
        } else { options["what"] = 1 }
        request.httpBody = try JSONSerialization.data(withJSONObject: ["action": "get", key: options])
        let data = try await self.request(request)
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let entries = object[key] as? [[String: Any]] else { throw URLError(.cannotParseResponse) }
        return unique(entries.compactMap { entry in
            guard let href = entry["href"] as? String,
                  let target = MediaItem.webURL(href, relativeTo: url),
                  target.host == url.host
            else { return nil }
            if query == nil {
                // h5ai includes the requested directory and other tree nodes.
                // A folder listing must contain only its immediate children.
                let parent = url.standardized.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                let child = target.standardized.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                let prefix = parent.isEmpty ? "" : parent + "/"
                guard child.hasPrefix(prefix) else { return nil }
                let relative = String(child.dropFirst(prefix.count))
                guard !relative.isEmpty, !relative.contains("/") else { return nil }
            }
            let directory = entry["size"] == nil || entry["size"] is NSNull
            guard directory || videoExtensions.contains(target.pathExtension.lowercased()) else { return nil }
            return MediaItem(title: target.lastPathComponent, url: target, kind: directory ? .directory : .video)
        })
    }

    static func unique(_ items: [MediaItem]) -> [MediaItem] {
        var seen = Set<URL>()
        return items.filter { seen.insert($0.url).inserted }.sorted {
            $0.title.localizedStandardCompare($1.title) == .orderedAscending
        }
    }

    static func captures(_ pattern: String, in html: String) -> [[String]] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators]) else { return [] }
        return regex.matches(in: html, range: NSRange(html.startIndex..., in: html)).map { match in
            (1..<match.numberOfRanges).map { index in
                guard let range = Range(match.range(at: index), in: html) else { return "" }
                return String(html[range]).replacingOccurrences(of: "&amp;", with: "&")
                    .replacingOccurrences(of: "&quot;", with: "\"")
                    .replacingOccurrences(of: "&#39;", with: "'")
            }
        }
    }

    static func iccItems(_ html: String, base: URL) -> [MediaItem] {
        if base.lastPathComponent == "player.php" {
            let links = captures(#"<a\b[^>]*href=["']([^"']+)["'][^>]*download[^>]*>(.*?)</a>"#, in: html)
                + captures(#"<source\b[^>]*src=["']([^"']+)["']([^>]*)>"#, in: html)
            return unique(links.compactMap { row in
                guard let url = MediaItem.webURL(row[0], relativeTo: base) else { return nil }
                return MediaItem(title: url.lastPathComponent, url: url)
            })
        }
        return unique(captures(#"<a\b[^>]*href=["']([^"']*play=\d+[^"']*)["'][^>]*>\s*<img[^>]*src=["']([^"']+)["'][^>]*alt=["']([^"']*)["']"#, in: html).compactMap { row in
            guard let url = MediaItem.webURL(row[0], relativeTo: base) else { return nil }
            return MediaItem(title: row[2], url: url, kind: .icc, poster: MediaItem.webURL(row[1], relativeTo: base))
        })
    }

    static func search(_ query: String, server: MediaServer, category: Category?) async throws -> [MediaItem] {
        switch server {
        case .dhaka:
            let roots = category.map { [$0] } ?? dhaka
            let outcome = await withTaskGroup(of: Result<[MediaItem], Error>.self) { group in
                for root in roots {
                    group.addTask {
                        do { return .success(try await h5ai(root.url, query: query)) }
                        catch { return .failure(error) }
                    }
                }
                var results: [MediaItem] = []
                var failures = 0
                for await result in group {
                    switch result { case .success(let items): results += items; case .failure: failures += 1 }
                }
                return (results, failures)
            }
            let results = outcome.0
            let failures = outcome.1
            if failures > 0 { throw CatalogSearchError.partial(unique(results), failures) }
            return unique(results)
        case .circle:
            var url = URLComponents(string: "http://new.circleftp.net:5000/api/posts")!
            url.queryItems = [URLQueryItem(name: "searchTerm", value: query)]
            return try await listing(MediaItem(title: query, url: url.url!, kind: .circleCategory))
        case .icc:
            let base = URL(string: "http://10.16.100.244/")!
            var request = URLRequest(url: base.appendingPathComponent("command.php"), timeoutInterval: 20)
            request.httpMethod = "POST"
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            var allowed = CharacterSet.alphanumerics
            allowed.insert(charactersIn: "-._~")
            request.httpBody = ("cSearch=" + (query.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")).data(using: .utf8)
            let data = try await self.request(request)
            guard let entries = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { throw URLError(.cannotParseResponse) }
            return unique(entries.compactMap { row in
                guard let name = row["name"] as? String, let id = row["id"] else { return nil }
                var url = URLComponents(url: base.appendingPathComponent("player.php"), resolvingAgainstBaseURL: false)!
                url.queryItems = [URLQueryItem(name: "play", value: String(describing: id))]
                return MediaItem(title: name, url: url.url!, kind: .icc)
            })
        }
    }
}

enum CatalogSearchError: Error {
    case partial([MediaItem], Int)
}
