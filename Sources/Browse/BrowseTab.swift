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
    @State private var searchPull = SearchPull()
    @State private var serverRowVisible = false
    @State private var homeScroll = 0.0
    @State private var featuredID: URL?
    @AppStorage("showContinueWatching") private var showRecent = true
    @AppStorage("showTopPicks") private var showPicks = true
    @StateObject private var searchStore = SearchStore()

    @EnvironmentObject private var connections: ServerConnections
    private var server: MediaServer {
        let preferred = MediaServer(rawValue: serverName) ?? .dhaka
        return connections.available.contains(preferred) ? preferred : connections.available.first ?? preferred
    }

    var body: some View {
        let homeMode = query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let request = connections.offline || query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? nil : SearchRequest(query: query, server: server)
        NavigationStack(path: $browsePath) {
            VStack(spacing: 0) {
                browseHeader
                searchHeader
                // A List cell lifts all its children together during a context menu.
                ScrollView {
                    VStack(spacing: 0) {
                        GeometryReader { geometry in
                            Color.clear.preference(key: BrowseScrollOffset.self,
                                value: max(0, -geometry.frame(in: .named("fluxBrowseHome")).minY))
                        }
                        .frame(height: 0)
                        LazyVStack(alignment: .leading, spacing: 12) {
                        if let request {
                            SearchResultsView(request: request, store: searchStore, play: play, actions: actions, openFolder: openBrowseFolder)
                                .padding(.horizontal, 16)
                        } else if request == nil {
                            homeSections.padding(.top, max(0, homeFeatureHeight - headerHeight))
                        }
                        }
                    }
                    .padding(.bottom, 16)
                    // Keep scrolling available but prevent a dismissal tap from
                    // opening a result, a menu, or a server picker underneath.
                    .allowsHitTesting(!searchFocused)
                }
                .coordinateSpace(name: "fluxBrowseHome")
                .onPreferenceChange(BrowseScrollOffset.self) { homeScroll = $0 }
                .overlay {
                    if let request, searchStore.results(for: request) == nil {
                        LoadingIndicator(label: "Searching " + request.server.rawValue)
                    }
                }
                .scrollDismissesKeyboard(.never)
                .contentShape(Rectangle())
                .simultaneousGesture(TapGesture().onEnded { dismissSearchKeyboard() })
                .animation(request == nil ? .easeInOut(duration: 0.2) : nil, value: serverName)
            }
            .background(alignment: .top) {
                if homeMode {
                    homeBackdrop
                        .frame(height: homeFeatureHeight + headerHeight)
                        .offset(y: -headerHeight)
                        .ignoresSafeArea(edges: .top)
                }
            }
            .onAppear { rotateFeaturedPick() }
            .onChange(of: serverName) { _ in rotateFeaturedPick() }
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

    private var homeBackdrop: some View {
        let picks = Catalog.picks(for: server)
        let featured = picks.first(where: { $0.url == featuredID }) ?? picks.first
        let height = homeFeatureHeight + headerHeight
        let progress = min(1, max(0, homeScroll / height))
        return GeometryReader { proxy in
            ZStack(alignment: .bottomLeading) {
                if let featured {
                    PosterArtwork(item: featured)
                        .frame(width: proxy.size.width, height: height, alignment: .top)
                        .clipped()
                }
                LinearGradient(stops: [
                    .init(color: .black.opacity(0.05), location: 0),
                    .init(color: .black.opacity(0.12), location: 0.35),
                    .init(color: Color(white: 0.035).opacity(0.78), location: 0.72),
                    .init(color: Color(white: 0.035), location: 1)
                ], startPoint: .top, endPoint: .bottom)
                Color(white: 0.035).opacity(progress)
                if let featured {
                    VStack(alignment: .leading, spacing: 7) {
                        MediaTitle(item: featured)
                            .font(.title2.bold())
                            .foregroundStyle(.white)
                            .lineLimit(2)
                        Button { play(featured) } label: {
                            Label("Play", systemImage: "play.fill")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.black)
                                .padding(.horizontal, 20)
                                .frame(height: 42)
                                .background(.white, in: Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 24)
                    .opacity(max(0, 1 - progress * 1.6))
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: height, alignment: .top)
            .clipped()
        }
        .frame(height: height)
    }

    private var headerHeight: CGFloat { 52 }

    private var homeFeatureHeight: CGFloat {
        let shelfHeight = (showRecent && !continueWatching.isEmpty) ? 220.0 : 18.0
        let available = UIScreen.main.bounds.height - headerHeight - shelfHeight - 10
        return max(300, min(UIScreen.main.bounds.height * 0.73, available))
    }

    private func rotateFeaturedPick() {
        let picks = Catalog.picks(for: server)
        let choices = picks.filter { $0.url != featuredID }
        featuredID = choices.randomElement()?.url ?? picks.first?.url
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
                    .padding(.vertical, 6)
                }
            } header: {
                Text("Continue Watching")
                    .font(.headline.weight(.bold))
                    .foregroundStyle(.white)
                    .textCase(nil)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.top, 4)
                    .padding(.bottom, 0)
            }
        }
        let picks = showPicks ? Catalog.picks(for: server) : []
        if !picks.isEmpty {
            let visiblePicks = showAllTopPicks ? picks : Array(picks.prefix(6))
            Section {
                VStack(alignment: .leading, spacing: 4) {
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
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 6)
            } header: {
                Text("Top Picks")
                    .font(.headline.weight(.bold))
                    .foregroundStyle(.white)
                    .textCase(nil)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.top, 4)
                    .padding(.bottom, 0)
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

private struct BrowseScrollOffset: PreferenceKey {
    static var defaultValue = 0.0
    static func reduce(value: inout Double, nextValue: () -> Double) { value = nextValue() }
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
