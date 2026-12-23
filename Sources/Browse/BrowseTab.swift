import SwiftUI
import UIKit

struct BrowseTab: View {
    @Binding var browsePath: NavigationPath
    @Binding var showTeleparty: Bool
    @Binding var query: String
    @Binding var showSearch: Bool
    @Binding var requestSearchFocus: Bool
    @Binding var showAllTopPicks: Bool
    @FocusState.Binding var searchFocused: Bool
    let dismissSearchKeyboard: () -> Void
    let continueWatching: [MediaItem]
    let play: (MediaItem) -> Void
    let actions: (MediaItem) -> AnyView
    let partyConnected: Bool

    @AppStorage("activeServer") private var serverName = MediaServer.dhaka.rawValue
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private static let revealDuration = 0.28
    @State private var viewportFrame = CGRect.zero
    @State private var bannerProgress: CGFloat = 0
    @State private var searchPull = SearchPull()
    @State private var serverRowVisible = false
    @AppStorage("showContinueWatching") private var showRecent = true
    @AppStorage("showTopPicks") private var showPicks = true
    @StateObject private var searchStore = SearchStore()

    @EnvironmentObject private var connections: ServerConnections
    private var server: MediaServer {
        let preferred = MediaServer(rawValue: serverName) ?? .dhaka
        return connections.available.contains(preferred) ? preferred : connections.available.first ?? preferred
    }

    var body: some View {
        let request = connections.offline || query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? nil : SearchRequest(query: query, server: server)
        NavigationStack(path: $browsePath) {
            let feature = showPicks && !showSearch && request == nil ? HomeFeature.movie(for: server) : nil
            let upcoming = feature == nil ? nil : HomeFeature.movie(for: server, nextLaunch: true)
            // Reserve the same first shelf whether history exists or not.
            let height = max(180, viewportFrame.height - 52 - 244)
            let progress = bannerProgress
            VStack(spacing: 0) {
                browseHeader
                    .shadow(color: .black.opacity(feature == nil ? 0 : 0.9), radius: 3, y: 1)
                searchHeader
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 0) {
                        if let feature {
                            HomeFeature(movie: feature, upcoming: upcoming, play: play, openFolder: openBrowseFolder)
                                .id(feature.id)
                                .frame(maxWidth: .infinity, minHeight: height, alignment: .bottomLeading)
                                .opacity(max(0, 1 - progress / 0.64))
                                .allowsHitTesting(progress < 0.64)
                        }
                        LazyVStack(alignment: .leading, spacing: 6) {
                            if let request {
                                SearchResultsView(request: request, store: searchStore, play: play, actions: actions, openFolder: openBrowseFolder)
                                    .padding(.horizontal, 16)
                            } else {
                                homeSections
                            }
                        }
                    }
                    // Track the entire scroll content even after the title fades out.
                    .onGeometryChange(for: CGFloat.self) { geometry in
                        let y = geometry.frame(in: .named("browseViewport")).minY
                        return min(1, max(0, -y / height))
                    } action: { value in
                        bannerProgress = value
                    }
                    .padding(.bottom, 16)
                    .allowsHitTesting(!searchFocused)
                }
                .overlay {
                    if let request, searchStore.results(for: request) == nil {
                        LoadingIndicator(label: "Searching " + request.server.rawValue)
                    }
                }
                .coordinateSpace(name: "browseViewport")
                .scrollDismissesKeyboard(.never)
                .contentShape(Rectangle())
                .simultaneousGesture(TapGesture().onEnded { dismissSearchKeyboard() })
            }
            .onGeometryChange(for: CGRect.self) { geometry in
                geometry.frame(in: .global)
            } action: { frame in
                viewportFrame = frame
            }
            .background(alignment: .top) {
                if let feature {
                    let top = max(0, viewportFrame.minY)
                    HomeBackdrop(movie: feature, progress: progress, upcoming: upcoming)
                        .frame(width: viewportFrame.width, height: top + 52 + height + 125)
                        .offset(y: -top)
                        .allowsHitTesting(false)
                }
            }
            .task(id: request) {
                guard !Task.isCancelled else { return }
                searchStore.search(request)
            }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: MediaItem.self) { item in
                CatalogFolder(item: item, play: play, actions: actions, openFolder: openBrowseFolder)
            }
        }
    }

    private var browseHeader: some View {
        HStack {
            Text("FLUX")
                .font(.title2.bold())
                .foregroundStyle(.primary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture { dismissSearchKeyboard() }
            Button {
                dismissSearchKeyboard()
                showTeleparty = true
            } label: {
                Image(systemName: partyConnected ? "person.2.fill" : "person.2")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(partyConnected ? Color.green : Color.primary)
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Teleparty")
            Button {
                if showSearch {
                    hideSearch()
                    query = ""
                } else {
                    revealSearch()
                }
            } label: {
                Image(systemName: showSearch ? "xmark" : "magnifyingglass")
                    .font(.body.weight(.semibold))
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(connections.offline)
            .accessibilityLabel(showSearch ? "Close search" : "Search")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .overlay {
            if searchFocused {
                Color.clear.contentShape(Rectangle())
                    .onTapGesture { dismissSearchKeyboard() }
            }
        }
        .background {
            Color.clear.contentShape(Rectangle())
                .onTapGesture { dismissSearchKeyboard() }
        }
    }

    private var searchHeader: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("Search movies and shows", text: $query)
                    .focused($searchFocused)
                    .task(id: requestSearchFocus) {
                        guard requestSearchFocus else { return }
                        // Keep keyboard resizing out of the header animation.
                        if !reduceMotion {
                            try? await Task.sleep(for: .seconds(Self.revealDuration))
                        }
                        guard !Task.isCancelled, requestSearchFocus, showSearch else { return }
                        searchFocused = true
                        requestSearchFocus = false
                    }
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                if !query.isEmpty {
                    Button {
                        query = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
            .contentShape(Rectangle())
            .onTapGesture { searchFocused = true }
            .padding(.horizontal, 16)
            .padding(.bottom, 6)
            .background {
                Color.clear.contentShape(Rectangle())
                    .onTapGesture { dismissSearchKeyboard() }
            }

            SearchServerPicker(serverName: Binding(get: { server.rawValue }, set: { serverName = $0 }),
                               servers: connections.available) { dismissSearchKeyboard() }
                .padding(.horizontal, 16)
                .padding(.bottom, 12)
                // Reserve the row's full height throughout the pull. Only
                // fade in once the expanding header can fit the whole menu.
                .opacity(showSearch && serverRowVisible ? 1 : 0)
                .transaction { transaction in
                    if !showSearch { transaction.animation = nil }
                }
                .task(id: showSearch) {
                    guard showSearch else {
                        serverRowVisible = false
                        return
                    }
                    if !reduceMotion {
                        try? await Task.sleep(for: .seconds(Self.revealDuration))
                    }
                    guard !Task.isCancelled, showSearch else { return }
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.12)) {
                        serverRowVisible = true
                    }
                }
                .overlay {
                    if searchFocused {
                        Color.clear.contentShape(Rectangle())
                            .onTapGesture { dismissSearchKeyboard() }
                    }
                }
        }
        .fixedSize(horizontal: false, vertical: true)
        .modifier(SearchReveal(pull: searchPull, expanded: showSearch))
        .allowsHitTesting(showSearch)
        .accessibilityHidden(!showSearch)
    }

    @ViewBuilder
    private var homeSections: some View {
        if showRecent && !continueWatching.isEmpty {
            Section {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        ForEach(continueWatching) { item in
                            Button { play(item) } label: {
                                PosterCard(item: item, useMediaTitle: true)
                            }
                            .buttonStyle(.plain)
                            .posterMenu(item: item, actions: actions)
                        }
                    }
                    .padding(.horizontal, 16)
                }
            } header: {
                Text("Continue Watching")
                    .font(.headline.weight(.bold))
                    .foregroundStyle(.white)
                    .textCase(nil)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.top, 4)
            }
        }
        let picks = showPicks ? Catalog.picks(for: server) : []
        if !picks.isEmpty {
            let visiblePicks = showAllTopPicks ? picks : Array(picks.prefix(6))
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    LazyVGrid(columns: PosterGrid.columns, spacing: 14) {
                        ForEach(visiblePicks) { item in
                            Button {
                                if item.kind == .video { play(item) }
                                else { openBrowseFolder(item) }
                            } label: {
                                PosterCard(item: item, flexible: true, useMediaTitle: true)
                            }
                            .buttonStyle(.plain)
                            .posterMenu(item: item, actions: actions)
                        }
                    }

                    if picks.count > 6 {
                        Button {
                            withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                                showAllTopPicks.toggle()
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Text(showAllTopPicks ? "Show Less" : "Show More")
                                Image(systemName: showAllTopPicks ? "chevron.up" : "chevron.down")
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Color.fluxAccent)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(Color.fluxAccent.opacity(0.14), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .frame(maxWidth: .infinity, alignment: .center)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 6)
            } header: {
                Text("Popular on FLUX")
                    .font(.headline.weight(.bold))
                    .foregroundStyle(.white)
                    .textCase(nil)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.top, showRecent && !continueWatching.isEmpty ? 8 : 4)
            }
        }
        if !MediaPackage.catalogs.isEmpty {
            PackageSection(play: play, actions: actions)
        }
    }

    private func revealSearch() {
        guard !connections.offline, !searchFocused, !requestSearchFocus else { return }
        if showSearch {
            searchFocused = true
            return
        }
        withAnimation(reduceMotion ? nil : .easeOut(duration: Self.revealDuration)) {
            showSearch = true
            searchPull.distance = 0
        }
        requestSearchFocus = true
    }

    private func hideSearch() {
        dismissSearchKeyboard()
        withAnimation(reduceMotion ? nil : .easeOut(duration: Self.revealDuration)) {
            showSearch = false
        }
    }

    private func openBrowseFolder(_ item: MediaItem) {
        dismissSearchKeyboard()
        browsePath.append(item)
    }
}

extension View {
    func posterMenu(item: MediaItem, actions: @escaping (MediaItem) -> AnyView) -> some View {
        contentShape(.interaction, Rectangle())
            .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: 10))
            .contextMenu {
                actions(item)
            } preview: {
                PosterCard(item: item, flexible: true, useMediaTitle: true)
                    .frame(width: 200)
                    .padding(12)
                    .background(Color(white: 0.08))
            }
    }
}

enum PosterGrid {
    static let columns = Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: 3)
}

struct PosterCard: View {
    let item: MediaItem
    var flexible = false
    var useMediaTitle = false

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Group {
                if flexible {
                    Color.clear
                        .aspectRatio(2.0 / 3.0, contentMode: .fit)
                        .overlay {
                            posterImage
                        }
                        .clipped()
                } else {
                    posterImage
                        .frame(width: 116, height: 174)
                        .clipped()
                }
            }
            .clipShape(Rectangle())
            Group {
                if useMediaTitle { MediaTitle(item: item) }
                else { Text(item.title.withoutMediaExtension) }
            }
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white)
                .lineLimit(2)
        }
        .frame(maxWidth: flexible ? .infinity : 116, alignment: .leading)
    }

    private var posterImage: some View {
        PosterArtwork(item: item)
    }
}
