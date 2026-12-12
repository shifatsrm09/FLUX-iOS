import SwiftUI

struct MediaRow: View {
    let item: MediaItem
    let play: (MediaItem) -> Void
    let actions: (MediaItem) -> AnyView
    var openFolder: ((MediaItem) -> Void)? = nil
    var showPoster = false

    var body: some View {
        Group {
            if item.kind == .video {
                Button { play(item) } label: { label }
            } else if let openFolder {
                Button { openFolder(item) } label: {
                    HStack {
                        label
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } else {
                NavigationLink {
                    CatalogFolder(item: item, play: play, actions: actions)
                } label: { label }
            }
        }
        .foregroundStyle(.primary)
        .contextMenu { actions(item) }
    }

    private var label: some View {
        HStack(spacing: 12) {
            if showPoster {
                PosterArtwork(item: item)
                    .frame(width: 62, height: 93)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            } else {
                Image(systemName: item.kind == .video ? "play.rectangle" : "folder")
                    .foregroundStyle(Color.fluxAccent)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title)
                if let detail = item.detail, detail != item.title {
                    Text(detail).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }
}

struct CatalogFolder: View {
    let item: MediaItem
    let play: (MediaItem) -> Void
    let actions: (MediaItem) -> AnyView
    var openFolder: ((MediaItem) -> Void)? = nil
    @State private var items: [MediaItem]?
    @State private var error = false
    @State private var query = ""

    var body: some View {
        Group {
            if error {
                VStack(spacing: 12) {
                    Text("Couldn’t load this listing. Check your connection to the media server.")
                        .multilineTextAlignment(.center)
                    Button("Retry") { Task { await load() } }
                }
                .padding()
            } else if let items {
                List {
                    let matches = query.isEmpty ? items : items.filter { $0.title.localizedCaseInsensitiveContains(query) }
                    if matches.isEmpty {
                        Text(query.isEmpty ? "No videos or folders found" : "No matching videos or folders")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(matches) { row in
                        MediaRow(item: row, play: { selected in
                            var selected = selected
                            if selected.poster == nil { selected.poster = item.poster }
                            if item.kind == .icc || item.kind == .circlePost {
                                selected.posterTitle = item.title
                            }
                            selected.episodes = items.filter { $0.kind == .video }.map {
                                MediaItem.EpisodeReference(title: $0.title, url: $0.url, season: $0.detail)
                            }
                            play(selected)
                        }, actions: actions, openFolder: openFolder)
                    }
                }
                .searchable(text: $query, prompt: "Filter this listing")
                .refreshable { await load() }
            } else {
                ProgressView("Loading")
            }
        }
        .navigationTitle(item.title)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: item.url) { if items == nil { await load() } }
    }

    private func load() async {
        error = false
        do {
            items = try await Catalog.listing(item)
        } catch {
            if !Task.isCancelled { self.error = true }
        }
    }
}
