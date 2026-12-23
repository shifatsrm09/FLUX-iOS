import SwiftUI
import UIKit

struct MediaPackage: Decodable {
    let title: String
    let poster: URL
    let phases: [Phase]

    static let catalogs: [MediaPackage] = {
        var packages = [Catalog.bundled("mcu", as: MediaPackage.self)].compactMap { $0 }
        if let dc = Catalog.bundled("dcu", as: MediaPackage.self) {
            let animation = Phase(title: "Animation", poster: dc.poster, entries: [], sections: dc.phases)
            let live = Catalog.bundled("dcu-live", as: Phase.self)
            packages.append(MediaPackage(title: dc.title, poster: dc.poster,
                                         phases: [animation, live].compactMap { $0 }))
        }
        return packages
    }()

    // The first available URL is the stable identity used by history,
    // episode navigation and Teleparty, even when VLC uses a backup.
    static let sources: [URL: [URL]] = {
        var result: [URL: [URL]] = [:]
        for phase in catalogs.flatMap(\.phases) {
            for entry in phase.allEntries {
                for group in entry.sourceGroups {
                    if let first = group.first { result[first] = group }
                }
            }
        }
        return result
    }()

    struct Phase: Decodable {
        let title: String
        let poster: URL
        let entries: [Entry]
        let sections: [Phase]?

        var allEntries: [Entry] {
            entries + (sections ?? []).flatMap { $0.allEntries }
        }
    }

    struct Episode: Decodable {
        let season: Int
        let number: Int
        let dhk: URL?
        let circle: URL?
        let icc: URL?

        var sources: [URL] { [dhk, circle, icc].compactMap { $0 } }
    }

    struct Entry: Decodable, Identifiable {
        let id: Int
        let title: String
        let date: String
        let poster: URL
        let season: Int?
        let series: Bool?
        let short: Bool?
        let comingSoon: Bool?
        let dhkFiles: [URL]
        let circleFiles: [URL]
        let iccFiles: [URL]
        let episodes: [Episode]?

        var sourceGroups: [[URL]] {
            guard comingSoon != true else { return [] }
            if let episodes { return episodes.map(\.sources) }
            let servers = [dhkFiles, circleFiles, iccFiles]
            guard let count = servers.map(\.count).max(), count > 0 else { return [] }
            // Each list is in episode order. Never substitute a season
            // compilation or a partial list for an individual episode.
            let aligned = servers.filter { $0.count == count }
            return (0..<count).map { index in aligned.map { $0[index] } }
        }

        var available: Bool {
            comingSoon != true && (episodes?.isEmpty == false || !dhkFiles.isEmpty || !circleFiles.isEmpty || !iccFiles.isEmpty)
        }

        var label: String {
            if let season { return "\(title) · Season \(season)" }
            return short == true ? title + " · One-shot" : title
        }

        var videos: [MediaItem] {
            if let episodes {
                return episodes.compactMap { episode in
                    guard let url = episode.sources.first else { return nil }
                    return MediaItem(title: url.lastPathComponent, url: url, poster: poster,
                                     posterTitle: title, detail: "Season \(episode.season)")
                }
            }
            let detail = series == true ? "Season \(season ?? 1)" : nil
            return sourceGroups.compactMap(\.first).map {
                MediaItem(title: $0.lastPathComponent, url: $0, poster: poster,
                          posterTitle: title, detail: detail)
            }
        }

        var singleVideo: MediaItem? {
            guard (episodes?.count ?? sourceGroups.count) == 1, let video = videos.first else { return nil }
            return playable(video)
        }

        func playable(_ video: MediaItem, queue: [MediaItem]? = nil) -> MediaItem {
            guard series == true else { return video }
            var selected = video
            selected.episodes = (queue ?? videos).map {
                MediaItem.EpisodeReference(title: $0.title, url: $0.url, season: $0.detail)
            }
            return selected
        }
    }
}

// Package folders are local catalog nodes, never poster or server URLs.
extension MediaPackage {
    var root: MediaItem {
        MediaItem(title: title, url: URL(string: "flux-package://catalog")!.appendingPathComponent(title),
                  kind: .directory, poster: poster)
    }

    static func folder(_ title: String, poster: URL, parent: MediaItem, key: String? = nil) -> MediaItem {
        MediaItem(title: title, url: parent.url.appendingPathComponent(key ?? title),
                  kind: .directory, poster: poster)
    }

    static func entryFolder(_ entry: Entry, parent: MediaItem) -> MediaItem {
        folder(entry.label, poster: entry.poster, parent: parent, key: "entry-\(entry.id)")
    }

    static let listings: [URL: () -> [MediaItem]] = {
        var index: [URL: () -> [MediaItem]] = [:]
        func register(_ phases: [Phase], under parent: MediaItem) {
            var folders: [MediaItem] = []
            for phase in phases {
                let node = folder(phase.title, poster: phase.poster, parent: parent)
                folders.append(node)
                if let sections = phase.sections {
                    register(sections, under: node)
                    continue
                }
                var titles: [MediaItem] = []
                for entry in phase.entries where entry.available {
                    if let video = entry.singleVideo {
                        titles.append(video)
                        continue
                    }
                    let series = entryFolder(entry, parent: node)
                    titles.append(series)
                    let seasons = Set(entry.episodes?.map(\.season) ?? []).sorted()
                    if seasons.count > 1 {
                        let children = seasons.map { number -> MediaItem in
                            let season = folder("Season \(number)", poster: entry.poster, parent: series)
                            index[season.url] = { entry.videos.filter { $0.detail == season.title } }
                            return season
                        }
                        index[series.url] = { children }
                    } else {
                        index[series.url] = { entry.videos }
                    }
                }
                index[node.url] = { [titles] in titles }
            }
            index[parent.url] = { [folders] in folders }
        }
        for package in catalogs { register(package.phases, under: package.root) }
        return index
    }()
}

struct PackageSection: View {
    let play: (MediaItem) -> Void
    let actions: (MediaItem) -> AnyView

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Package").font(.headline.bold())
            LazyVGrid(columns: PosterGrid.columns) {
                ForEach(MediaPackage.catalogs, id: \.title) { package in
                    NavigationLink {
                        groups(package.root, package.phases)
                    } label: {
                        VStack(spacing: 7) {
                            Color.clear
                                .aspectRatio(2.0 / 3.0, contentMode: .fit)
                                .overlay {
                                    if let cover = Self.covers[package.title] {
                                        Image(uiImage: cover).resizable().scaledToFill()
                                    } else {
                                        PosterArtwork(item: MediaItem(title: package.title, url: package.poster,
                                                                      kind: .directory, poster: package.poster))
                                    }
                                }
                                .clipped()
                                .accessibilityHidden(true)
                            Text(package.title)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                        }
                    }
                    .posterMenu(item: package.root, actions: actions)
                }
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }

    private func groups(_ parent: MediaItem, _ phases: [MediaPackage.Phase]) -> AnyView {
        AnyView(grid(parent.title) {
            ForEach(phases, id: \.title) { phase in
                let node = MediaPackage.folder(phase.title, poster: phase.poster, parent: parent)
                NavigationLink {
                    if let sections = phase.sections {
                        groups(node, sections)
                    } else {
                        titles(phase, parent: node)
                    }
                } label: { folder(phase.title, poster: phase.poster) }
                .posterMenu(item: node, actions: actions)
            }
        })
    }

    private func titles(_ phase: MediaPackage.Phase, parent: MediaItem) -> some View {
        grid(phase.title) {
            ForEach(phase.entries) { entry in
                if !entry.available {
                    entryCard(entry)
                } else if let video = entry.singleVideo {
                    Button { play(video) } label: { entryCard(entry) }
                        .posterMenu(item: video, actions: actions)
                } else {
                    let node = MediaPackage.entryFolder(entry, parent: parent)
                    NavigationLink { series(entry, parent: node) } label: { entryCard(entry) }
                        .posterMenu(item: node, actions: actions)
                }
            }
        }
    }

    @ViewBuilder private func series(_ entry: MediaPackage.Entry, parent: MediaItem) -> some View {
        let videos = entry.videos
        let seasons = Set(entry.episodes?.map(\.season) ?? []).sorted()
        if seasons.count > 1 {
            grid(entry.title) {
                ForEach(seasons, id: \.self) { number in
                    let title = "Season \(number)"
                    NavigationLink {
                        episodes(entry, title: title, videos: videos.filter { $0.detail == title })
                    } label: { folder(title, poster: entry.poster) }
                    .posterMenu(item: MediaPackage.folder(title, poster: entry.poster, parent: parent), actions: actions)
                }
            }
        } else {
            episodes(entry, title: entry.label, videos: videos)
        }
    }

    private func episodes(_ entry: MediaPackage.Entry, title: String, videos: [MediaItem]) -> some View {
        grid(title) {
            ForEach(videos) { video in
                Button { play(entry.playable(video, queue: videos)) } label: {
                    PosterCard(item: video, flexible: true, useMediaTitle: true)
                }
                .posterMenu(item: video, actions: actions)
            }
        }
    }

    private static let covers: [String: UIImage] = [
        "MCU": "marvel_vertical",
        "DCU": "DCEU_vertical"
    ].compactMapValues { name in
        Bundle.module.url(forResource: name, withExtension: "jpg", subdirectory: "Resources")
            .flatMap { try? Data(contentsOf: $0) }
            .flatMap { UIImage(data: $0) }
    }

    private func grid<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        ScrollView {
            LazyVGrid(columns: PosterGrid.columns, spacing: 14, content: content)
                .padding(16)
        }
        .buttonStyle(.plain)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
    }

    private func folder(_ title: String, poster: URL) -> some View {
        PosterCard(item: MediaItem(title: title, url: poster, kind: .directory, poster: poster),
                   flexible: true)
    }

    private func entryCard(_ entry: MediaPackage.Entry) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            folder(entry.title, poster: entry.poster)
                .overlay(alignment: .topLeading) {
                    Text(String(entry.id))
                        .font(.caption2.bold().monospacedDigit())
                        .padding(.horizontal, 6).padding(.vertical, 3)
                        .background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 4))
                        .padding(5)
                }
            if let season = entry.season {
                Text("Season \(season)").font(.caption2.bold())
            } else if entry.short == true {
                Text("One-shot").font(.caption2.bold())
            }
            Text(entry.date).font(.caption2).foregroundStyle(.secondary)
            if entry.comingSoon == true && entry.date != "Coming Soon" {
                Text("Coming Soon").font(.caption2.bold()).foregroundStyle(.secondary)
            } else if !entry.available && entry.comingSoon != true {
                Text("Unavailable").font(.caption2.bold()).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
