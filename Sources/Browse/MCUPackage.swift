import SwiftUI
import UIKit

struct MCUPackage: Decodable {
    let title: String
    let poster: URL
    let phases: [Phase]

    static let catalog = Catalog.bundled("mcu", as: MCUPackage.self)

    // The first available URL is the stable identity used by history,
    // episode navigation and Teleparty, even when VLC uses a backup.
    static let sources: [URL: [URL]] = {
        var result: [URL: [URL]] = [:]
        for phase in catalog?.phases ?? [] {
            for entry in phase.entries {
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

        var sourceGroups: [[URL]] {
            guard comingSoon != true else { return [] }
            let servers = [dhkFiles, circleFiles, iccFiles]
            guard let count = servers.map(\.count).max(), count > 0 else { return [] }
            // Each list is in episode order. Never substitute a season
            // compilation or a partial list for an individual episode.
            let aligned = servers.filter { $0.count == count }
            return (0..<count).map { index in aligned.map { $0[index] } }
        }

        var available: Bool {
            comingSoon != true && (!dhkFiles.isEmpty || !circleFiles.isEmpty || !iccFiles.isEmpty)
        }

        var label: String {
            if let season { return "\(title) · Season \(season)" }
            return short == true ? title + " · One-shot" : title
        }

        var videos: [MediaItem] {
            let detail = series == true ? "Season \(season ?? 1)" : nil
            return sourceGroups.compactMap(\.first).map {
                MediaItem(title: $0.lastPathComponent, url: $0, poster: poster,
                          posterTitle: title, detail: detail)
            }
        }

        var singleVideo: MediaItem? {
            guard sourceGroups.count == 1, let video = videos.first else { return nil }
            return playable(video)
        }

        func playable(_ video: MediaItem) -> MediaItem {
            guard series == true else { return video }
            var selected = video
            selected.episodes = videos.map {
                MediaItem.EpisodeReference(title: $0.title, url: $0.url, season: $0.detail)
            }
            return selected
        }
    }
}

struct PackageSection: View {
    let package: MCUPackage
    let play: (MediaItem) -> Void
    let actions: (MediaItem) -> AnyView

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Package").font(.headline.bold())
            LazyVGrid(columns: PosterGrid.columns) {
                NavigationLink {
                    grid(package.title) {
                        ForEach(package.phases, id: \.title) { phase in
                            NavigationLink {
                                grid(phase.title) {
                                    ForEach(phase.entries) { entry in
                                        if !entry.available {
                                            entryCard(entry)
                                        } else if let video = entry.singleVideo {
                                            Button { play(video) } label: { entryCard(entry) }
                                                .posterMenu(item: video, actions: actions)
                                        } else {
                                            NavigationLink {
                                                grid(entry.label) {
                                                    ForEach(entry.videos) { video in
                                                        Button { play(entry.playable(video)) } label: {
                                                            PosterCard(item: video, flexible: true, useMediaTitle: true)
                                                        }
                                                        .posterMenu(item: video, actions: actions)
                                                    }
                                                }
                                            } label: { entryCard(entry) }
                                        }
                                    }
                                }
                            } label: { folder(phase.title, poster: phase.poster) }
                        }
                    }
                } label: {
                    if let cover = Self.cover {
                        VStack(spacing: 7) {
                            Color.clear
                                .aspectRatio(2.0 / 3.0, contentMode: .fit)
                                .overlay {
                                    Image(uiImage: cover).resizable().scaledToFill()
                                        .accessibilityHidden(true)
                                }
                                .clipped()
                            Text(package.title)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity, alignment: .center)
                        }
                    } else {
                        folder(package.title, poster: package.poster)
                    }
                }
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }

    private static let cover = Bundle.module.url(forResource: "marvel_vertical", withExtension: "jpg",
                                                 subdirectory: "Resources")
        .flatMap { UIImage(contentsOfFile: $0.path) }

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
        // Virtual folders never enter the network browser or download manager.
        PosterCard(item: MediaItem(title: title, url: poster, kind: .directory, poster: poster),
                   flexible: true)
    }

    private func entryCard(_ entry: MCUPackage.Entry) -> some View {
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
            if !entry.available && entry.comingSoon != true {
                Text("Unavailable").font(.caption2.bold()).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
