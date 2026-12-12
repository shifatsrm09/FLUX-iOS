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
    static func request(_ request: URLRequest) async throws -> Data {
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let response = response as? HTTPURLResponse, (200..<300).contains(response.statusCode)
        else { throw URLError(.badServerResponse) }
        return data
    }

    // h5ai matches a regular expression on the server. Allow title separators
    // between characters even when the user types a single joined word.
    static func dhakaSearchPattern(_ query: String, allowTypo: Bool = false) -> String? {
        let separators = CharacterSet(charactersIn: "- ._’'():&+–—,!?").union(.whitespacesAndNewlines)
        let parts = query.components(separatedBy: separators).joined()
        guard !parts.isEmpty else { return nil }
        let gap = "[- ._’'():&+–—,!?]*"
        let letters = parts.map { NSRegularExpression.escapedPattern(for: String($0)) }
        guard allowTypo else { return letters.joined(separator: gap) }
        // One edit per title. Bound regex size and keep episode numbers exact.
        guard (5...24).contains(letters.count), parts.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }),
              parts.filter({ $0.isLetter }).count >= 4 else { return nil }
        var alternatives = Set<String>()
        for i in letters.indices where letters[i].first?.isLetter == true {
            var variant = letters
            // A typed letter can be extra or replace a different letter.
            variant[i] = "[a-z]?"
            alternatives.insert(variant.joined(separator: gap))
            if i > 0 {
                variant = letters
                variant.insert("[a-z]", at: i)
                alternatives.insert(variant.joined(separator: gap))
                if letters[i - 1].first?.isLetter == true && letters[i - 1] != letters[i] {
                    variant = letters
                    variant.swapAt(i - 1, i)
                    alternatives.insert(variant.joined(separator: gap))
                }
            }
        }
        return "(?:" + alternatives.sorted().joined(separator: "|") + ")"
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
            options["pattern"] = query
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
            if query == nil && !isImmediateChild(target, of: url) { return nil }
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
            guard let exact = dhakaSearchPattern(query) else { return [] }
            func fetch(_ pattern: String) async -> ([MediaItem], Set<String>) {
                await withTaskGroup(of: (String, [MediaItem]?).self) { group in
                    var remaining = roots.makeIterator()
                    for _ in 0..<4 {
                        guard !Task.isCancelled, let root = remaining.next() else { break }
                        group.addTask { (root.id, try? await h5ai(root.url, query: pattern)) }
                    }
                    var results: [MediaItem] = []
                    var failures = Set<String>()
                    for await (id, items) in group {
                        if Task.isCancelled { group.cancelAll(); break }
                        if let root = remaining.next() {
                            group.addTask { (root.id, try? await h5ai(root.url, query: pattern)) }
                        }
                        if let items { results += items } else { failures.insert(id) }
                    }
                    return (results, failures)
                }
            }
            var (results, failures) = await fetch(exact)
            try Task.checkCancellation()
            if results.isEmpty, failures.count < roots.count,
               let fuzzy = dhakaSearchPattern(query, allowTypo: true) {
                try await Task.sleep(for: .milliseconds(200))
                let retry = await fetch(fuzzy)
                try Task.checkCancellation()
                results = retry.0
                failures = retry.1
            }
            if !failures.isEmpty { throw CatalogSearchError.partial(unique(results), failures.count) }
            return unique(results)
        case .circle, .icc:
            return try await tolerantSearch(query, server: server)
        }
    }

    private static func tolerantSearch(_ query: String, server: MediaServer) async throws -> [MediaItem] {
        let words = query.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
        let key = words.joined()
        guard !key.isEmpty else { return [] }
        var requested = Set<String>()
        var candidates: [MediaItem] = []
        var failure: Error?
        var succeeded = false
        func collect(_ terms: [String]) async throws {
            // Reserve room for a corrected full title after the discovery probes.
            var fresh: [String] = []
            for term in terms where !term.isEmpty && requested.count < 12 {
                if requested.insert(term.lowercased()).inserted { fresh.append(term) }
            }
            try Task.checkCancellation()
            await withTaskGroup(of: Result<[MediaItem], Error>.self) { group in
                for term in fresh {
                    group.addTask {
                        do { return .success(try await probe(term, server: server, direct: term == query)) }
                        catch { return .failure(error) }
                    }
                }
                for await result in group {
                    switch result {
                    case .success(let items): succeeded = true; candidates += items
                    case .failure(let error): failure = error
                    }
                }
            }
            try Task.checkCancellation()
        }
        func exactMatches() -> [MediaItem] {
            unique(candidates.filter { $0.title.lowercased().filter { $0.isLetter || $0.isNumber }.contains(key) })
        }
        // The providers cap their result lists. Probe a prefix to discover word
        // boundaries even when the original spelling already returned a few hits.
        try await collect([query])
        var terms = [key, words.joined(separator: " "), words.joined(separator: "-")]
        if key.count >= 5 { terms.append(String(key.prefix(4))) }
        try await collect(terms)
        var splits = Set<Int>()
        for item in candidates {
            for word in item.title.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber })
                where word.count >= 2 && word.count < key.count && key.hasPrefix(word) {
                splits.insert(word.count)
            }
        }
        for index in splits.sorted(by: >).prefix(2) {
            let left = String(key.prefix(index)), right = String(key.dropFirst(index))
            try await collect([left + " " + right, left + "-" + right])
        }
        let exact = exactMatches()
        if !succeeded, let failure { throw failure }
        guard exact.isEmpty, let pattern = dhakaSearchPattern(key, allowTypo: true) else { return exact }
        let matcher = try NSRegularExpression(pattern: pattern, options: .caseInsensitive)
        func nearby() -> [MediaItem] {
            unique(candidates.filter { item in
                let title = item.title.filter { $0.isLetter || $0.isNumber }
                return matcher.firstMatch(in: title, range: NSRange(title.startIndex..., in: title)) != nil
            })
        }
        try await Task.sleep(for: .milliseconds(150))
        try await collect([String(key.prefix(3)), String(key.suffix(4)), String(key.dropFirst().prefix(5))])
        let partialHits = exactMatches()
        if !partialHits.isEmpty { return partialHits }
        if nearby().isEmpty {
            // Recover a mistyped first word when the short probes hit the result cap.
            let prefix = Array(key.prefix(7))
            try await collect(prefix.indices.prefix(max(0, 9 - requested.count)).map { i in
                var letters = prefix
                letters.remove(at: i)
                return String(letters)
            })
            let deletionHits = exactMatches()
            if !deletionHits.isEmpty { return deletionHits }
        }
        // Use the spelling found in actual titles to retrieve more than the
        // first page of broad prefix matches. Never recurse into typo search.
        for item in nearby() {
            let title = item.title.lowercased().filter { $0.isLetter || $0.isNumber }
            guard let match = matcher.firstMatch(in: title, range: NSRange(title.startIndex..., in: title)),
                  let range = Range(match.range, in: title) else { continue }
            let corrected = String(title[range])
            guard corrected != key else { continue }
            let tokens = item.title.lowercased().split { !$0.isLetter && !$0.isNumber }
            if let first = tokens.first(where: { $0.count >= 2 && $0.count < corrected.count && corrected.hasPrefix($0) }) {
                let rest = String(corrected.dropFirst(first.count))
                try await collect([corrected, String(first) + " " + rest, String(first) + "-" + rest])
            } else { try await collect([corrected]) }
            break
        }
        let recovered = exactMatches()
        return recovered.isEmpty ? nearby() : recovered
    }

    private static let probes = SearchProbes()

    private static func probe(_ term: String, server: MediaServer, direct: Bool) async throws -> [MediaItem] {
        try Task.checkCancellation()
        if direct { return try await providerSearch(term, server: server) }
        let key = server.rawValue + ":" + term
        if let cached = await probes.get(key) { return cached }
        let items = try await providerSearch(term, server: server)
        try Task.checkCancellation()
        await probes.store(items, for: key)
        return items
    }

    private static func providerSearch(_ query: String, server: MediaServer) async throws -> [MediaItem] {
        switch server {
        case .dhaka: return []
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

// Only auxiliary spelling probes are reusable. Always fetch the user's query.
private actor SearchProbes {
    private var entries: [String: (items: [MediaItem], expires: Date)] = [:]

    func get(_ key: String) -> [MediaItem]? {
        guard let entry = entries[key], entry.expires > Date() else { return nil }
        return entry.items
    }

    func store(_ items: [MediaItem], for key: String) {
        guard items.count <= 200 else { return }
        if entries.count >= 48, let oldest = entries.min(by: { $0.value.expires < $1.value.expires }) {
            entries[oldest.key] = nil
        }
        entries[key] = (items, Date().addingTimeInterval(20))
    }
}
