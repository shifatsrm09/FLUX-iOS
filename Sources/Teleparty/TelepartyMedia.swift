import Foundation

enum TelepartyMedia {
    static func safe(_ text: String) -> Bool {
        let decoded = text.removingPercentEncoding ?? text
        return text.utf8.count <= 2048 && !decoded.contains("\\") &&
            !decoded.unicodeScalars.contains { $0.value < 32 || $0.value == 127 } &&
            !decoded.split(separator: "/").contains { $0 == "." || $0 == ".." }
    }

    // Both directions must agree on the provider. Compare complete IPv4
    // octets and DNS labels, never a partial host string.
    private static func nodePrefix(_ host: String) -> String? {
        let labels = host.lowercased().split(separator: ".", omittingEmptySubsequences: false)
        if labels.count == 4, labels.allSatisfy({ part in
            guard let byte = UInt8(part) else { return false }
            return String(byte) == part
        }) {
            switch labels.prefix(3).joined(separator: ".") {
            case "10.16.100": return "icc:node:"
            case "15.1.4": return "circle:node:"
            case "172.16.50": return "df:node:"
            default: return nil
            }
        }
        guard labels.suffix(2).joined(separator: ".") == "circleftp.net",
              labels.allSatisfy({ !$0.isEmpty && $0.count <= 63 && $0.first != "-" && $0.last != "-" &&
                  $0.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
              }) else { return nil }
        return "circle:node:"
    }

    static func encode(_ url: URL) -> String? {
        guard safe(url.absoluteString), url.scheme == "http", let host = url.host,
              let prefix = nodePrefix(host), url.user == nil, url.password == nil,
              url.query == nil, url.fragment == nil, !url.lastPathComponent.isEmpty, !url.hasDirectoryPath,
              url.port == nil || url.port == 80 || (prefix == "circle:node:" && url.port == 5000)
        else { return nil }
        let authority = host + (url.port.map { ":\($0)" } ?? "")
        let path = URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedPath ?? url.path
        return prefix + authority + path
    }

    static func acceptsResolvedVideo(_ video: MediaItem, from page: MediaItem) -> Bool {
        guard video.kind == .video, let id = encode(video.url) else { return false }
        switch page.kind {
        case .icc: return id.hasPrefix("icc:node:")
        case .circlePost: return id.hasPrefix("circle:node:")
        default: return false
        }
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
            let node = id.dropFirst(prefix.count)
            guard let slash = node.firstIndex(of: "/"),
                  let url = MediaItem.webURL("http://" + node),
                  let canonical = encode(url),
                  prefix == "bdix:" || canonical.hasPrefix(prefix),
                  let host = url.host,
                  node[..<slash].lowercased() == host.lowercased() + (url.port.map { ":\($0)" } ?? "")
            else { return nil }
            return MediaItem(title: title.isEmpty ? url.lastPathComponent : String(title.prefix(300)), url: url)
        }
        if let split = id.firstIndex(of: ":") {
            let rootID = String(id[..<split]), path = String(id[id.index(after: split)...])
            guard let root = Catalog.dhaka.first(where: { $0.id == rootID }), !path.hasPrefix("/"),
                  !path.contains("?"), !path.contains("#"), !(path.removingPercentEncoding ?? path).contains(":"),
                  let url = MediaItem.webURL(root.url.absoluteString + path), encode(url) != nil else { return nil }
            return MediaItem(title: title.isEmpty ? url.lastPathComponent : String(title.prefix(300)), url: url)
        }
        // These short identifiers are part of the desktop wire protocol.
        if let entry = Catalog.bundled("teleparty_builtin", as: [String: String].self)?[id], let url = MediaItem.webURL(entry) {
            return MediaItem(title: title.isEmpty ? url.lastPathComponent : title, url: url)
        }
        return nil
    }
}
