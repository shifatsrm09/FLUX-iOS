import Foundation

struct MediaStorage {
    let documents: URL
    private let files = FileManager.default
    // Files already labels the app's Documents directory "FLUX".
    var nested: URL { documents.appendingPathComponent("FLUX", isDirectory: true) }
    var legacy: URL { documents.appendingPathComponent("FLUX Downloads", isDirectory: true) }

    private let noteName = "Put your media here.txt"
    private let noteData = Data("Put your media here. Videos in this folder and its subfolders appear in the FLUX Library.\n".utf8)

    func prepare() throws {
        let note = documents.appendingPathComponent(noteName)
        if !files.fileExists(atPath: note.path) {
            try noteData.write(to: note, options: .withoutOverwriting)
        }
    }

    func removeOldNote() {
        let old = nested.appendingPathComponent(noteName)
        guard (try? validate(nested)) != nil, (try? validate(old)) != nil,
              (try? Data(contentsOf: old)) == noteData else { return }
        try? files.removeItem(at: old)
    }

    func pruneEmptyParents(of source: URL, under base: URL) {
        var folder = source.deletingLastPathComponent()
        while folder.path.hasPrefix(base.path + "/"), rmdir(folder.path) == 0 {
            folder.deleteLastPathComponent()
        }
    }

    // Only allow paths within Documents. The old manifest was visible in Files.
    func url(_ record: DownloadRecord) -> URL? {
        guard let path = record.file else { return nil }
        let base = record.relativeToDocuments == false ? nested : documents
        let names = path.components(separatedBy: "/")
        guard names.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." && !$0.contains("\0") }) else { return nil }
        return names.reduce(base) { $0.appendingPathComponent($1, isDirectory: false) }
    }

    func validate(_ url: URL) throws {
        // Resolve the existing parent first. A nonexistent leaf can prevent
        // Foundation from resolving aliases higher up the path.
        let base = documents.resolvingSymlinksInPath().standardizedFileURL
        let parent = url.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL
        guard parent.path == base.path || parent.path.hasPrefix(base.path + "/"),
              (try? files.destinationOfSymbolicLink(atPath: url.path)) == nil else {
            throw CocoaError(.fileWriteNoPermission)
        }
    }

    private func ensureDirectory(_ folder: URL) throws {
        try validate(folder)
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    private func clean(_ title: String, limit: Int) -> String {
        let forbidden = CharacterSet(charactersIn: "/\\:").union(.controlCharacters)
        var name = title.components(separatedBy: forbidden).joined(separator: "-")
            .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
        while name.utf8.count > limit { name.removeLast() }
        return name.isEmpty ? "Video" : name
    }

    func destination(for record: DownloadRecord) throws -> (url: URL, file: String) {
        var folder = documents
        var parts: [String] = []
        for group in record.folders ?? [] {
            let part = clean(group.title, limit: 120)
            folder.appendPathComponent(part, isDirectory: true)
            try ensureDirectory(folder)
            parts.append(part)
        }
        let original = record.preferredFilename ?? record.item.title
        let suffix = (original as NSString).pathExtension
        let hasExtension = Catalog.videoExtensions.contains(suffix.lowercased())
        let remote = record.item.url.pathExtension
        let ext = hasExtension ? suffix : (Catalog.videoExtensions.contains(remote.lowercased()) ? remote : "mp4")
        let stem = clean(hasExtension ? (original as NSString).deletingPathExtension : original, limit: 210)
        var n = 1
        while true {
            let filename = (n == 1 ? stem : "\(stem) (\(n))") + "." + ext
            let target = folder.appendingPathComponent(filename, isDirectory: false)
            if !files.fileExists(atPath: target.path) {
                return (target, (parts + [filename]).joined(separator: "/"))
            }
            n += 1
        }
    }
}
