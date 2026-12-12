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
        func own(_ source: MediaItem) async -> Image? {
            guard !Task.isCancelled else { return nil }
            let info = PosterInfo(source)
            if let url = await Catalog.poster(for: source, info: info, lookup: lookup), let image = await fetch(url) {
                await index.remember(url, for: source)
                return image
            }
            // A provider may advertise a missing image. Try the title itself
            // before considering any relative's poster.
            if lookup, let url = await Catalog.lookupPoster(info), let image = await fetch(url) {
                await index.remember(url, for: source)
                return image
            }
            return nil
        }

        let node = PosterNode(item)
        if let image = await own(item) {
            return Match(image: image, direct: true)
        }
        guard lookup, !Task.isCancelled else { return nil }
        func borrowed(_ image: Image) -> Match<Image> { Match(image: image, direct: false) }
        if let image = await fetch(await index.own(node)) { return borrowed(image) }
        for parent in item.posterParents {
            if let image = await fetch(await index.own(parent)) { return borrowed(image) }
            if let image = await own(parent.item) { return borrowed(image) }
        }
        if let title = item.posterTitle, title != item.title {
            let series = MediaItem(title: title, url: item.url, kind: .directory)
            if let image = await fetch(await Catalog.lookupPoster(PosterInfo(series))) { return borrowed(image) }
        }
        if let image = await fetch(await index.descendant(node)) { return borrowed(image) }
        let known = await index.children(of: node)
        for child in (item.artworkChildren ?? known).prefix(3) {
            if let image = await fetch(await index.own(child)) { return borrowed(image) }
            if let image = await fetch(await index.descendant(child)) { return borrowed(image) }
            if let image = await own(child.item) { return borrowed(image) }
        }
        return nil
    }
}
