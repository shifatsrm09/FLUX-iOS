import SwiftUI
import UIKit
import ImageIO

private struct FeatureInfo: Decodable {
    let imdbId: String
    let displayName: String
    let synopsis: String

    static let titles = Catalog.bundled("features", as: [String: FeatureInfo].self) ?? [:]

    func image(_ kind: String) -> URL? {
        URL(string: "https://images.metahub.space/\(kind)/medium/\(imdbId)/img")
    }
}

struct HomeFeature: View {
    let movie: MediaItem
    let upcoming: MediaItem?
    @State private var logo: UIImage?
    let play: (MediaItem) -> Void
    let openFolder: (MediaItem) -> Void
    @State private var resolving = false

    // A single launch selection survives tab switches and navigation.
    private static let selection: Int = {
        let count = max(1, Catalog.picks(for: .dhaka).count)
        let defaults = UserDefaults.standard
        let last = defaults.object(forKey: "home.lastFeatured") as? Int
        let next = last.map { ($0 + 1) % count } ?? Int.random(in: 0..<count)
        defaults.set(next, forKey: "home.lastFeatured")
        return next
    }()

    static func movie(for server: MediaServer, nextLaunch: Bool = false) -> MediaItem? {
        let items = Catalog.picks(for: server)
        let count = max(1, Catalog.picks(for: .dhaka).count)
        let index = nextLaunch ? (selection + 1) % count : selection
        return items.isEmpty ? nil : items[index % items.count]
    }

    var body: some View {
        let info = FeatureInfo.titles[movie.title]
        let name = info?.displayName ?? movie.title
        VStack(alignment: .leading, spacing: 10) {
            Group {
                if let logo {
                    Image(uiImage: logo).resizable().scaledToFit().accessibilityLabel(name)
                } else {
                    Text(name).font(.largeTitle.bold()).lineLimit(2).minimumScaleFactor(0.65)
                }
            }
            .task(id: upcoming?.id) {
                let cache = FeaturedArtworkCache.shared
                if let url = info?.image("logo") {
                    let result = await cache.load(url)
                    guard !Task.isCancelled else { return }
                    logo = result
                }
                if let upcoming, let next = FeatureInfo.titles[upcoming.title]?.image("logo") {
                    _ = await cache.load(next, prefetch: true)
                }
            }
            .frame(maxWidth: 260, maxHeight: 78, alignment: .bottomLeading)
            .shadow(color: .black.opacity(0.7), radius: 4)
            if let info {
                Text(info.synopsis).font(.subheadline).lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .shadow(color: .black.opacity(0.7), radius: 4)
            }
            Button {
                if movie.kind == .video { play(movie) }
                else { resolving = true }
            } label: {
                Label("Play", systemImage: "play.fill")
                    .font(.subheadline.bold())
                    .foregroundStyle(.black)
                    .frame(width: 108, height: 44)
                    .background(.white, in: RoundedRectangle(cornerRadius: 4))
            }
            .buttonStyle(.plain)
            .disabled(resolving)
            .task(id: resolving) {
                guard resolving else { return }
                defer { resolving = false }
                let items = try? await Catalog.listing(movie)
                guard !Task.isCancelled else { return }
                if let video = items?.first(where: { $0.kind == .video }) {
                    play(video)
                } else {
                    openFolder(movie)
                }
            }
            .accessibilityLabel("Play " + name)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 16)
        .padding(.bottom, 12)
    }
}

struct HomeBackdrop: View {
    let movie: MediaItem
    let progress: CGFloat

    let upcoming: MediaItem?

    private var wideArtwork: some View {
        AsyncImage(url: FeatureInfo.titles[movie.title]?.image("background")) { phase in
            if let image = phase.image {
                image.resizable().scaledToFill()
            } else {
                PosterArtwork(item: movie)
            }
        }
    }

    var body: some View {
        let fade = 1 - pow(1 - Double(progress), 2)
        let t = max(0, (fade - 0.1) / 0.9)
        GeometryReader { bounds in
            let portrait = bounds.size.height > bounds.size.width
            Color.black.overlay(alignment: .top) {
                if bounds.size.width == 0 {
                    Color.clear
                } else if portrait, let poster = movie.poster {
                    FeaturedPoster(poster: poster, upcoming: upcoming?.poster) { wideArtwork }
                } else {
                    wideArtwork
                }
            }
            .id(movie.id)
            .overlay {
                if portrait {
                    // Subdue printed poster credits behind the FLUX title and controls.
                    LinearGradient(stops: [
                        .init(color: .clear, location: 0.36),
                        .init(color: .black.opacity(0.48), location: 0.63),
                        .init(color: .black, location: 0.91)
                    ], startPoint: .top, endPoint: .bottom)
                }
            }
        }
        .clipped()
        .overlay {
            LinearGradient(stops: [
                .init(color: .black.opacity(0.68), location: 0),
                .init(color: .black.opacity(0.42), location: 0.16),
                .init(color: .clear, location: 0.34),
                .init(color: .black.opacity(0.58), location: 0.65),
                .init(color: .black, location: 1)
            ], startPoint: .top, endPoint: .bottom)
        }
        .overlay(Color.black.opacity(fade))
        .overlay(alignment: .top) {
            LinearGradient(colors: [.black, .black, .clear], startPoint: .top, endPoint: .bottom)
                .frame(height: 180)
                .opacity(t * t * (3 - 2 * t))
        }
        .accessibilityHidden(true)
    }
}

private struct FeaturedPoster<Fallback: View>: View {
    let poster: URL
    let upcoming: URL?
    @ViewBuilder let fallback: () -> Fallback
    @State private var image: UIImage?
    @State private var failed = false

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else if failed {
                fallback()
            } else {
                LinearGradient(colors: [Color(white: 0.16), Color(red: 0.18, green: 0.24, blue: 0.32), .black],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            }
        }
        .task(id: poster) {
            let cache = FeaturedArtworkCache.shared
            let result = await cache.load(poster)
            guard !Task.isCancelled else { return }
            image = result
            failed = result == nil
            if let upcoming, upcoming != poster, result != nil {
                _ = await cache.load(upcoming, prefetch: true)
            }
        }
    }
}

// Only the bundled Top Picks use this cache. Artwork filenames change with the poster.
private actor FeaturedArtworkCache {
    static let shared = FeaturedArtworkCache()
    private let folder = URL.cachesDirectory.appendingPathComponent("FeaturedPosters", isDirectory: true)
    private static let posterIDs: [URL: String] = {
        var ids: [URL: String] = [:]
        for item in Catalog.picks(for: .dhaka) {
            if let url = item.poster, let info = FeatureInfo.titles[item.title] {
                ids[url] = info.imdbId
            }
        }
        return ids
    }()
    private let memory = NSCache<NSURL, UIImage>()
    private var pending: [URL: Task<UIImage?, Never>] = [:]

    private init() {
        memory.countLimit = 6
        memory.totalCostLimit = 40 * 1024 * 1024
    }

    func load(_ asset: URL, prefetch: Bool = false) async -> UIImage? {
        if let image = memory.object(forKey: asset as NSURL) { return image }
        if let task = pending[asset] { return await task.value }
        let task = Task(priority: prefetch ? .utility : .userInitiated) {
            await self.fetch(asset)
        }
        pending[asset] = task
        let image = await task.value
        pending[asset] = nil
        if let image, let pixels = image.cgImage {
            memory.setObject(image, forKey: asset as NSURL, cost: pixels.bytesPerRow * pixels.height)
        }
        return image
    }

    private func fetch(_ asset: URL) async -> UIImage? {
        let id = Self.posterIDs[asset]
        let oldName = asset.host == "images.metahub.space"
            ? "logo-" + asset.deletingLastPathComponent().lastPathComponent
            : asset.lastPathComponent
        let legacy = folder.appendingPathComponent(oldName)
        let file = id.map { folder.appendingPathComponent("original-" + $0) } ?? legacy
        if let data = try? Data(contentsOf: file), let image = decode(data) { return image }

        var sources = [asset]
        if let id {
            let original = asset.host == "image.tmdb.org"
                ? asset.absoluteString.replacingOccurrences(of: "/t/p/w500/", with: "/t/p/original/")
                : "https://images.metahub.space/poster/original/\(id)/img"
            if let url = URL(string: original) { sources.insert(url, at: 0) }
        }
        for (index, url) in sources.enumerated() {
            if index > 0, let data = try? Data(contentsOf: legacy), let image = decode(data) {
                return image
            }
            guard let (data, response) = try? await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 10)),
                  (response as? HTTPURLResponse)?.statusCode == 200,
                  let image = decode(data) else { continue }
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            // Never let a fallback thumbnail satisfy a later original-art request.
            try? data.write(to: index == 0 ? file : legacy, options: .atomic)
            return image
        }
        return nil
    }

    private func decode(_ data: Data) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: 2304
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: image)
    }
}
