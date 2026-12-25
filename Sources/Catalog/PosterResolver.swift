import Foundation

enum PosterResolver {
    struct Match<Image> {
        let image: Image
        let direct: Bool
    }

    static func resolve<Image: Sendable>(_ item: MediaItem, lookup: Bool, index: PosterIndex = .shared,
                                          load: (URL) async -> Image?) async -> Match<Image>? {
        var tried = Set<URL>()
        func fetch(_ url: URL?) async -> Image? {
            guard let url, !Task.isCancelled, tried.insert(url).inserted else { return nil }
            return await load(url)
        }
        let info = PosterInfo(item)
        func direct(_ url: URL) async -> Match<Image>? {
            guard let image = await fetch(url) else { return nil }
            await index.remember(url, for: item)
            return Match(image: image, direct: true)
        }
        // Provider artwork and exact catalog URLs are attached to the item itself.
        if let url = await Catalog.poster(for: item, info: info, lookup: false),
           let match = await direct(url) { return match }
        guard lookup, !Task.isCancelled, !info.conflicting else { return nil }
        switch await Catalog.posterDecision(info) {
        case .ambiguous?: return nil
        case .matched(let url)?:
            if let match = await direct(url) { return match }
            // Never substitute another title after identifying a specific work.
            return nil
        case nil: break
        }

        let node = PosterNode(item)
        func borrowed(_ image: Image) -> Match<Image> { Match(image: image, direct: false) }
        if let image = await fetch(await index.own(node)) { return borrowed(image) }
        for parent in item.posterParents where info.related(to: parent) {
            if let image = await fetch(parent.poster) { return borrowed(image) }
            if let image = await fetch(await index.own(parent)) { return borrowed(image) }
        }
        if let image = await fetch(await index.descendant(node)) { return borrowed(image) }
        let known = await index.children(of: node)
        for child in (item.artworkChildren ?? known).prefix(3) where info.related(to: child) {
            if let image = await fetch(child.poster) { return borrowed(image) }
            if let image = await fetch(await index.own(child)) { return borrowed(image) }
        }
        return nil
    }
}
