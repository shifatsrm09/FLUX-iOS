import Foundation

struct EnglishTrack: Equatable {
    let name: String
    let language: String?
    let selected: Bool

    // Prefer full dialogue over commentary, descriptive audio or partial captions.
    static func preferred(in tracks: [Self]) -> Int? {
        var best: Int?
        var highest = -1
        for (index, track) in tracks.enumerated() {
            let words = Set(track.name.lowercased().split { !$0.isLetter && !$0.isNumber })
            let tag = track.language?.lowercased().split { $0 == "-" || $0 == "_" || $0.isWhitespace }.first
            let english: Set<Substring> = ["en", "eng", "english"]
            let tagged = tag.map(english.contains) ?? false
            if !tagged {
                guard tag == nil || tag == "und" || tag == "unknown" || tag == "unk",
                      !words.isDisjoint(with: english) else { continue }
            }
            let alternate = !words.isDisjoint(with: ["commentary", "description", "descriptive", "described",
                                                      "forced", "sign", "signs", "songs", "song", "sdh"])
            let score = (alternate ? 0 : 4) + (tagged ? 2 : 0) + (track.selected ? 1 : 0)
            if score > highest { highest = score; best = index }
        }
        return best
    }
}
