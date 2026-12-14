import SwiftUI
import UIKit
import ImageIO

struct PosterInfo {
    let name: String
    let year: String?
    let episode: String?
    let series: Bool

    static func key(_ text: String) -> String {
        text.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    init(_ item: MediaItem) {
        let source = item.title
        let raw = (source.removingPercentEncoding ?? source).withoutMediaExtension
            .replacingOccurrences(of: "[._]+", with: " ", options: .regularExpression)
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
    private static let images = PosterCache<UIImage>(limit: 32)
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
        await PosterResolver.resolve(item, lookup: lookup) { url in
            await Self.images.resolve(url.absoluteString) { await Self.thumbnail(url) }
        }
    }

    // Decode once off the main actor and keep card-sized pixels in the shared cache.
    nonisolated private static func thumbnail(_ url: URL) async -> UIImage? {
        guard let data = try? await Catalog.request(URLRequest(url: url, timeoutInterval: 15)),
              let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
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
