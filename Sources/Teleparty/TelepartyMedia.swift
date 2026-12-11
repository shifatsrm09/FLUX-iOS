import Foundation

enum TelepartyMedia {
    static func safe(_ text: String) -> Bool {
        let decoded = text.removingPercentEncoding ?? text
        return text.utf8.count <= 2048 && !decoded.contains("\\") &&
            !decoded.unicodeScalars.contains { $0.value < 32 || $0.value == 127 } &&
            !decoded.split(separator: "/").contains { $0 == "." || $0 == ".." }
    }

    static func encode(_ url: URL) -> String? {
        guard safe(url.absoluteString), url.scheme == "http", let host = url.host,
              url.user == nil, url.password == nil, url.query == nil else { return nil }
        let authority = host + (url.port.map { ":\($0)" } ?? "")
        let path = URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedPath ?? url.path
        if host.hasPrefix("10.16.100.") { return "icc:node:" + authority + path }
        if host.hasPrefix("15.1.4.") || host.hasSuffix("circleftp.net") { return "circle:node:" + authority + path }
        if host.hasPrefix("172.16.50.") { return "df:node:" + authority + path }
        return nil
    }

    static func decode(_ id: String, title: String) -> MediaItem? {
        guard safe(id) else { return nil }
        for (prefix, base, kind) in [
            ("icc:play:", "http://10.16.100.244/player.php?play=", MediaItem.Kind.icc),
            ("circle:post:", "http://new.circleftp.net:5000/api/posts/", MediaItem.Kind.circlePost)
        ] where id.hasPrefix(prefix) {
            let number = id.dropFirst(prefix.count)
            guard !number.isEmpty, number.allSatisfy({ $0.isASCII && $0.isNumber }),
                  let url = MediaItem.webURL(base + number) else { return nil }
            return MediaItem(title: title.isEmpty ? "Teleparty video" : String(title.prefix(300)), url: url, kind: kind)
        }
        for prefix in ["icc:node:", "circle:node:", "df:node:", "bdix:"] where id.hasPrefix(prefix) {
            guard let url = MediaItem.webURL("http://" + id.dropFirst(prefix.count)) else { return nil }
            return MediaItem(title: title.isEmpty ? url.lastPathComponent : String(title.prefix(300)), url: url)
        }
        if let split = id.firstIndex(of: ":") {
            let rootID = String(id[..<split]), path = String(id[id.index(after: split)...])
            guard let root = Catalog.dhaka.first(where: { $0.id == rootID }), !path.hasPrefix("/"),
                  !path.contains("?"), !path.contains("#"), !(path.removingPercentEncoding ?? path).contains(":"),
                  let url = MediaItem.webURL(root.url.absoluteString + path) else { return nil }
            return MediaItem(title: title.isEmpty ? url.lastPathComponent : String(title.prefix(300)), url: url)
        }
        // These short identifiers are part of the desktop wire protocol.
        if let entry = Catalog.bundled("teleparty_builtin", as: [String: String].self)?[id], let url = MediaItem.webURL(entry) {
            return MediaItem(title: title.isEmpty ? url.lastPathComponent : title, url: url)
        }
        return nil
    }
}
