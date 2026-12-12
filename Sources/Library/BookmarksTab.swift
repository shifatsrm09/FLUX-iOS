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

                List { rows(bookmarks) }
                    .listStyle(.plain)
                    .overlay {
                        if bookmarks.isEmpty { Text("No bookmarks yet").foregroundStyle(.secondary) }
                    }
            }
            .toolbar(.hidden, for: .navigationBar)
        }
    }

    private func rows(_ items: [MediaItem]) -> some View {
        ForEach(items) { item in
            MediaRow(item: item, play: play, actions: actions)
        }
    }
}
