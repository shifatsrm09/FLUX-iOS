import SwiftUI

struct BookmarksTab: View {
    let bookmarks: [MediaItem]
    let play: (MediaItem) -> Void
    let actions: (MediaItem) -> AnyView

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack {
                    Text("Bookmarks")
                        .font(.title2.bold())
                        .foregroundStyle(.primary)
                    Spacer()
                }
                .frame(height: 36)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)

                ScrollView {
                    LazyVGrid(columns: PosterGrid.columns, spacing: 14) {
                        ForEach(bookmarks) { item in
                            Group {
                                if item.kind == .video {
                                    Button { play(item) } label: { SearchCard(item: item, folder: false, compact: true) }
                                } else {
                                    NavigationLink {
                                        CatalogFolder(item: item, play: play, actions: actions, useMediaTitle: true)
                                    } label: { SearchCard(item: item, folder: true, compact: true) }
                                }
                            }
                            .buttonStyle(.plain)
                            .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: 10))
                            .contextMenu { actions(item) }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 12)
                }
                    .overlay {
                        if bookmarks.isEmpty { Text("No bookmarks yet").foregroundStyle(.secondary) }
                    }
            }
            .toolbar(.hidden, for: .navigationBar)
        }
    }
}
