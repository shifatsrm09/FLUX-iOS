import SwiftUI
import UIKit
import VLCKit

extension PlayerScreen {
    var episodeSidebar: some View {
        GeometryReader { geo in
            let isPortrait = geo.size.height > geo.size.width
            ZStack(alignment: .trailing) {
                Color.black.opacity(0.45)
                    .ignoresSafeArea()
                    .onTapGesture {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.86)) {
                            showPlaylist = false
                        }
                        scheduleControlsAutoHide()
                    }

                VStack(spacing: 0) {
                    HStack {
                        Text("Episodes")
                            .font(.headline.weight(.semibold))
                            .foregroundStyle(.white)
                        Spacer()
                        Button {
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.86)) {
                                showPlaylist = false
                            }
                            scheduleControlsAutoHide()
                        } label: {
                            Image(systemName: "xmark")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.white.opacity(0.85))
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.top, isPortrait ? 8 : 12)
                    .padding(.horizontal, 14)
                    .padding(.bottom, 12)


                    Divider().background(Color.white.opacity(0.12))

                    ScrollView {
                        LazyVStack(spacing: 2) {
                            let list = sortedEpisodes.isEmpty ? [currentItem ?? item] : sortedEpisodes
                            ForEach(list) { ep in
                                let isCurrent = ep.url == (currentItem ?? item).url
                                Button {
                                    playEpisode(ep)
                                    withAnimation(.spring(response: 0.3, dampingFraction: 0.86)) {
                                        showPlaylist = false
                                    }
                                    scheduleControlsAutoHide()
                                } label: {
                                    HStack(spacing: 10) {
                                        Text(ep.title.withoutMediaExtension)
                                            .font(.subheadline)
                                            .fontWeight(isCurrent ? .medium : .regular)
                                            .foregroundStyle(.white.opacity(isCurrent ? 1 : 0.75))
                                            .lineLimit(3)
                                            .multilineTextAlignment(.leading)
                                        Spacer()
                                        if isCurrent {
                                            Image(systemName: "speaker.wave.2.fill")
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(.white.opacity(0.7))
                                        }
                                    }
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 10)
                                    .frame(minHeight: 52)
                                    .background(isCurrent ? Color.white.opacity(0.07) : Color.clear)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 6)
                    }
                    .padding(.bottom, geo.safeAreaInsets.bottom)
                }
                .frame(width: min(380, geo.size.width * (isPortrait ? 0.85 : 0.5)))
                .frame(maxHeight: .infinity)

                .background(Color(white: 0.08).ignoresSafeArea())
                .transition(.move(edge: .trailing))
            }
        }
        .zIndex(20)
    }

    func playEpisode(_ episode: MediaItem) {
        var selected = episode
        // Folder rows carry lightweight references. Restore the series context
        // so resuming a card can rebuild the same episode sidebar.
        if let references = item.episodes, references.contains(where: { $0.url == episode.url }) {
            selected.episodes = references
            selected.poster = selected.poster ?? item.poster
            selected.posterTitle = selected.posterTitle ?? item.posterTitle
        }
        currentItem = selected
        playback.start(selected.url)
        onEpisodeChange(selected)
    }

    private var sortedEpisodes: [MediaItem] {
        episodes.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    var previousEpisode: MediaItem? {
        let current = currentItem ?? item
        let sorted = sortedEpisodes
        guard let index = sorted.firstIndex(where: { $0.url == current.url }), index > 0 else { return nil }
        return sorted[index - 1]
    }

    var nextEpisode: MediaItem? {
        let current = currentItem ?? item
        let sorted = sortedEpisodes
        guard let index = sorted.firstIndex(where: { $0.url == current.url }), index + 1 < sorted.count else { return nil }
        let next = sorted[index + 1]
        if let season = current.detail, !season.isEmpty, next.detail == season { return next }
        // Require the same series name to avoid autoplaying an unrelated movie.
        let pattern = #"(?i)(s\d{1,2}e\d{1,3}|episode\s*\d+|ep\s*\d+)"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: current.title, range: NSRange(current.title.startIndex..., in: current.title)),
              let range = Range(match.range, in: current.title) else { return nil }
        let prefix = current.title[..<range.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prefix.isEmpty, next.title.lowercased().hasPrefix(prefix.lowercased()) else { return nil }
        return next
    }
}
