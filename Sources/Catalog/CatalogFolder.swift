import SwiftUI

struct CategoryRow: View {
    let item: MediaItem
    let actions: (MediaItem) -> AnyView
    let openFolder: (MediaItem) -> Void

    var body: some View {
        Button { openFolder(item) } label: {
            HStack(spacing: 12) {
                Image(systemName: "folder").foregroundStyle(Color.fluxAccent)
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.title)
                    if let detail = item.detail, detail != item.title {
                        Text(detail).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.primary)
        .contextMenu { actions(item) }
    }
}

struct CatalogFolder: View {
    let item: MediaItem
    let play: (MediaItem) -> Void
    let actions: (MediaItem) -> AnyView
    var openFolder: ((MediaItem) -> Void)? = nil
    var useMediaTitle = false
    @AppStorage("mediaTitleNormalization") private var normalizeTitles = true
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
                let matches = query.isEmpty ? items : items.filter { $0.title.localizedCaseInsensitiveContains(query) }
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        if matches.isEmpty {
                            Text(query.isEmpty ? "No videos or folders found" : "No matching videos or folders")
                                .foregroundStyle(.secondary)
                        }
                        CatalogCards(items: matches, play: { selected in
                            playVideo(selected, among: items)
                        }, actions: actions, openFolder: openFolder, useMediaTitle: useMediaTitle)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                }
                .searchable(text: $query, prompt: "Filter this listing")
                .refreshable { await load() }
            } else {
                LoadingIndicator(label: "Loading \(item.title)")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .navigationTitle(useMediaTitle && normalizeTitles ? (MediaTitleFormatter.normalized(item)?.title ?? item.title) : item.title)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: item.url) { if items == nil { await load() } }
    }

    private func playVideo(_ video: MediaItem, among items: [MediaItem]) {
        var selected = video
        if item.kind == .icc || item.kind == .circlePost {
            selected.posterTitle = item.title
        }
        // Filtering the grid must not shorten the episode queue.
        selected.episodes = items.filter { $0.kind == .video }.map {
            MediaItem.EpisodeReference(title: $0.title, url: $0.url, season: $0.detail)
        }
        play(selected)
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
