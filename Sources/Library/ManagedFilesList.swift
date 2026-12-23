import SwiftUI

/// Shared file actions keep Library and Downloads consistent; selection uses stable record IDs.
struct ManagedFilesList: View {
    @ObservedObject var offline: OfflineLibrary
    var completedOnly = true
    var includeCache = true
    var query = ""
    var play: ((MediaItem) -> Void)? = nil
    @Binding var libraryTarget: UUID?
    var reveal: ((UUID) -> Void)? = nil
    @State private var selecting = false
    @State private var selected = Set<UUID>()
    @State private var deletion: [UUID] = []
    @State private var confirmDelete = false
    @State private var renaming: DownloadRecord?
    @State private var name = ""
    @State private var sortNewest = false

    @State private var path: [DownloadFolder] = []

    private var page: FilePage {
        let records = offline.records.filter {
            (includeCache || !$0.cached) &&
            (completedOnly ? offline.localItem($0.id) != nil : !$0.item.url.isFileURL)
        }
        var result = FilePage(records, path: path, query: query, newest: sortNewest)
        if !completedOnly {
            result.files = result.files.filter { $0.status == "Downloading" } + result.files.filter { $0.status != "Downloading" }
            result.folders = result.folders.filter { $0.active } + result.folders.filter { !$0.active }
        }
        return result
    }

    private var chosen: [DownloadRecord] {
        offline.records.filter { selected.contains($0.id) && (includeCache || !$0.cached) && (completedOnly || $0.file == nil) }
    }
    var body: some View {
        let page = self.page
        let visible = page.files
        let count = visible.count + page.folders.count
        let chosen = selected.isEmpty ? [] : self.chosen
        let sharedURLs = chosen.compactMap { offline.localItem($0.id)?.url }
        VStack(spacing: 0) {
            if let current = path.last {
                Button {
                    path.removeLast()
                    selected.removeAll()
                    selecting = false
                } label: {
                    Label(current.title, systemImage: "chevron.left")
                        .lineLimit(1).font(.headline)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16).frame(minHeight: 44)
                }
                .accessibilityHint("Back to parent folder")
            }
            HStack {
                if selecting {
                    Text("\(chosen.count) selected").font(.subheadline)
                    Spacer()
                    Menu("Selection") {
                        Button("Select all shown") {
                            for group in page.folders { selected.formUnion(selectable(group)) }
                            selected.formUnion(visible.filter { completedOnly || $0.file == nil }.map(\.id))
                        }
                        .disabled(count == 0)
                        Button("Clear selection") { selected.removeAll() }.disabled(selected.isEmpty)
                    }
                } else {
                    Text("\(count) items").font(.subheadline).foregroundStyle(.secondary)
                    Spacer()
                    Menu {
                        Button("Name") { sortNewest = false }
                        Button("Recently added") { sortNewest = true }
                    } label: { Label("Sort", systemImage: "arrow.up.arrow.down") }
                }
                Button(selecting ? "Done" : "Select") {
                    selecting.toggle()
                    selected.removeAll()
                }
            }
            .font(.subheadline)
            .padding(.horizontal, 16)
            .frame(minHeight: 44)

            ScrollViewReader { proxy in
                Group {
                    if completedOnly {
                        ScrollView {
                            if count == 0 { emptyLabel }
                            LazyVGrid(columns: PosterGrid.columns, spacing: 14) {
                                ForEach(page.folders) { group in
                                    folderCard(group)
                                }
                                ForEach(visible) { record in
                                    fileCard(record)
                                        .id(record.id)
                                }
                            }
                            .padding(.horizontal, 16)
                            .padding(.bottom, 12)
                        }
                    } else {
                        transfers(page)
                    }
                }
                .id(path)
                .task(id: libraryTarget) {
                    guard let id = libraryTarget, completedOnly else { return }
                    selecting = false
                    selected.removeAll()
                    path = offline.records.first { $0.id == id }?.folders ?? []
                    await Task.yield()
                    guard !Task.isCancelled else { return }
                    proxy.scrollTo(id, anchor: .center)
                    try? await Task.sleep(for: .seconds(2))
                    guard !Task.isCancelled, libraryTarget == id else { return }
                    withAnimation { libraryTarget = nil }
                }
            }

            if selecting {
                HStack {
                    if !completedOnly {
                        Menu("Transfers") {
                            Button("Pause selected") {
                                for record in chosen where ["Downloading", "Queued"].contains(record.status) { offline.pause(record.id) }
                            }
                            Button("Resume selected") {
                                for record in chosen where ["Paused", "Failed", "Queued", "Missing"].contains(record.status) { offline.resume(record.id) }
                            }
                        }
                        .disabled(chosen.isEmpty)
                    }
                    if completedOnly {
                        Button("Rename") { if let record = chosen.first { beginRename(record) } }
                            .disabled(chosen.count != 1)
                    }
                    Spacer()
                    if completedOnly {
                        ShareLink(items: sharedURLs) { Image(systemName: "square.and.arrow.up") }
                            .disabled(sharedURLs.isEmpty)
                            .accessibilityLabel("Share selected files")
                    }
                    Button("Delete", role: .destructive) { askDelete(chosen.map(\.id)) }
                        .disabled(chosen.isEmpty)
                }
                .font(.subheadline)
                .padding(.horizontal, 16)
                .frame(minHeight: 52)
                .background(Color.white.opacity(0.05))
            }
        }
        .onChange(of: offline.records.map(\.id)) { ids in selected.formIntersection(ids) }
        .alert("Delete \(deletion.count) \(deletion.count == 1 ? "item" : "items")?", isPresented: $confirmDelete) {
            Button("Delete", role: .destructive) {
                offline.remove(Set(deletion))
                while let folder = path.last, !offline.records.contains(where: { record in
                    (!completedOnly || offline.localItem(record.id) != nil) &&
                    record.folders?.contains(where: { $0.id == folder.id }) == true
                }) {
                    path.removeLast()
                    selecting = false
                    selected.removeAll()
                }
                selected.formIntersection(offline.records.map(\.id))
                deletion = []
            }
            Button("Cancel", role: .cancel) { deletion = [] }
        } message: {
            Text("This can’t be undone.")
        }
        .alert("Rename file", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("File name", text: $name)
            Button("Save") {
                if let record = renaming { offline.rename(record.id, to: name) }
                renaming = nil
            }
            .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            Button("Cancel", role: .cancel) { renaming = nil }
        } message: { Text("The file extension is preserved.") }
        .alert("Files", isPresented: Binding(get: { !completedOnly && offline.error != nil }, set: { if !$0 { offline.error = nil } })) {
            Button("OK") { offline.error = nil }
        } message: { Text(offline.error ?? "") }
    }

    private var emptyLabel: some View {
        Text(query.isEmpty ? (completedOnly ? "No files yet" : "No downloads yet") : "No matching files")
            .foregroundStyle(.secondary)
    }

    private func selectable(_ group: FolderGroup) -> Set<UUID> {
        Set(group.records.filter { completedOnly || $0.file == nil }.map(\.id))
    }

    private func open(_ group: FolderGroup) {
        if selecting {
            let ids = selectable(group)
            if ids.isSubset(of: selected) { selected.subtract(ids) }
            else { selected.formUnion(ids) }
        } else {
            path.append(group.folder)
        }
    }

    private func selectionMark(_ marked: Bool) -> some View {
        Image(systemName: marked ? "checkmark.circle.fill" : "circle")
            .font(.title2).foregroundStyle(.white)
            .padding(8).background(.black.opacity(0.6), in: Circle()).padding(4)
    }

    private func folderCard(_ group: FolderGroup) -> some View {
        Button { open(group) } label: {
            PosterCard(item: group.card, flexible: true, useMediaTitle: true)
                .overlay(alignment: .topLeading) {
                    Image(systemName: "folder.fill").foregroundStyle(.white)
                        .padding(8).background(.black.opacity(0.6), in: Circle()).padding(6)
                }
                .overlay(alignment: .topTrailing) {
                    if selecting { selectionMark(selectable(group).isSubset(of: selected)) }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Select folder contents") {
                selecting = true
                selected.formUnion(selectable(group))
            }
            Button("Delete folder contents", role: .destructive) { askDelete(group.records.map(\.id)) }
        }
    }

    @ViewBuilder private func fileCard(_ record: DownloadRecord) -> some View {
        if let item = offline.localItem(record.id) {
            Button {
                if selecting { toggle(record.id) }
                else { play?(item) }
            } label: {
                PosterCard(item: item, flexible: true, useMediaTitle: true)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .contextMenu { actions(record) }
            .overlay(alignment: .topTrailing) {
                if selecting { selectionMark(selected.contains(record.id)) }
                else {
                    Menu { actions(record) } label: {
                        Image(systemName: "ellipsis").foregroundStyle(.white)
                            .frame(width: 32, height: 32).background(.black.opacity(0.6), in: Circle())
                            .frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("Actions for \(record.item.title)")
                }
            }
            .overlay {
                if libraryTarget == record.id {
                    Rectangle().stroke(Color.fluxAccent, lineWidth: 3).allowsHitTesting(false)
                }
            }
        }
    }

    private func transfers(_ page: FilePage) -> some View {
        let visible = page.files
        return List {
            if let root = offline.collectingFolder {
                if !page.folders.contains(where: { $0.id == root.id }) && path.isEmpty {
                    HStack(spacing: 12) {
                        LoadingIndicator(label: "Finding videos", size: 20)
                        Text("Finding videos in \(root.title)")
                    }
                }
                Button("Stop finding videos") { offline.stopFolderCollection() }
            }
            if visible.isEmpty && page.folders.isEmpty && !offline.collecting { emptyLabel }
            ForEach(page.folders) { group in
                HStack {
                    Button { open(group) } label: {
                        HStack(spacing: 12) {
                            Image(systemName: selecting && !selectable(group).isEmpty
                                  ? (selectable(group).isSubset(of: selected) ? "checkmark.circle.fill" : "circle") : "folder")
                                .font(.title3).frame(width: 28)
                            VStack(alignment: .leading, spacing: 5) {
                                Text(group.folder.title).lineLimit(2)
                                let finding = offline.collectingFolder?.id == group.id
                                Text("\(finding ? "Finding videos" : group.status) · \(group.completed)/\(group.records.count) files")
                                    .font(.caption).foregroundStyle(.secondary)
                                if finding { LoadingIndicator(label: "Finding videos", size: 16) }
                                else if group.completed < group.records.count {
                                    FolderProgress(offline: offline, group: group)
                                }
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right").foregroundStyle(.secondary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if !selecting && group.completed < group.records.count && offline.collectingFolder?.id != group.id {
                        Menu {
                            Button("Select unfinished files") {
                                selecting = true
                                selected.formUnion(selectable(group))
                            }
                            if group.records.contains(where: { ["Downloading", "Queued"].contains($0.status) }) {
                                Button("Pause folder") {
                                    for record in group.records { offline.pause(record.id) }
                                }
                            }
                            if group.records.contains(where: { ["Paused", "Failed", "Missing"].contains($0.status) }) {
                                Button("Resume folder") {
                                    for record in group.records where ["Paused", "Failed", "Missing"].contains(record.status) {
                                        offline.resume(record.id)
                                    }
                                }
                            }
                        } label: { Image(systemName: "ellipsis").frame(width: 44, height: 44) }
                    }
                }
            }
            ForEach(visible) { record in
                HStack(spacing: 12) {
                    Button {
                        if record.file != nil {
                            if !selecting, offline.localItem(record.id) != nil { reveal?(record.id) }
                        }
                        else { selecting = true; toggle(record.id) }
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: selecting && record.file == nil ? (selected.contains(record.id) ? "checkmark.circle.fill" : "circle") : (record.file == nil ? "arrow.down.circle" : "film"))
                                .font(.title3)
                                .frame(width: 28)
                            VStack(alignment: .leading, spacing: 5) {
                                Text(record.item.title).foregroundStyle(.primary).lineLimit(2)
                                    .multilineTextAlignment(.leading)
                                TransferStatus(offline: offline, record: record)
                            }
                            Spacer(minLength: 0)
                        }
                        .frame(minHeight: 52)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if !selecting {
                        if record.file == nil {
                            transferControls(record)
                        } else if let reveal {
                            Button { reveal(record.id) } label: {
                                Image(systemName: "doc.text.magnifyingglass")
                                    .frame(width: 44, height: 44)
                            }
                            .buttonStyle(.borderless)
                            .disabled(offline.localItem(record.id) == nil)
                            .accessibilityLabel("Show in Library")
                            .accessibilityValue(record.item.title)
                        }
                    }
                }
                .contextMenu { actions(record) }
                .id(record.id)
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    if record.file == nil {
                        Button("Delete", role: .destructive) { askDelete([record.id]) }
                        Button("Rename") { beginRename(record) }
                    }
                }
            }
        }
        .listStyle(.plain)
    }

    @ViewBuilder private func transferControls(_ record: DownloadRecord) -> some View {
        if ["Downloading", "Queued", "Pausing", "Paused"].contains(record.status) {
            let paused = record.status == "Paused"
            HStack(spacing: 0) {
                Button {
                    if paused { offline.resume(record.id) }
                    else { offline.pause(record.id) }
                } label: {
                    Image(systemName: paused ? "play.fill" : "pause.fill")
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .disabled(record.status == "Pausing")
                .accessibilityLabel(paused ? "Resume download" : "Pause download")
                .accessibilityValue(record.item.title)

                Button {
                    offline.cancelDownload(record.id)
                } label: {
                    Image(systemName: "xmark")
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Cancel download")
                .accessibilityValue(record.item.title)
            }
            .font(.subheadline.weight(.semibold))
            .buttonStyle(.plain)
        } else {
            Menu { actions(record) } label: {
                Image(systemName: "ellipsis").frame(width: 44, height: 44)
            }
            .accessibilityLabel("Actions for \(record.item.title)")
        }
    }

    private func toggle(_ id: UUID) {
        if !selected.insert(id).inserted { selected.remove(id) }
    }
    private func askDelete(_ ids: [UUID]) { deletion = ids; confirmDelete = !ids.isEmpty }
    private func beginRename(_ record: DownloadRecord) { name = record.item.title; renaming = record }

    @ViewBuilder private func actions(_ record: DownloadRecord) -> some View {
        if completedOnly {
            let size = ByteCountFormatter.string(fromByteCount: record.received, countStyle: .file)
            Text(record.cached ? "Viewing cache · \(size)" : size)
        }
        if let reveal, record.file != nil {
            Button("Show in Library") { reveal(record.id) }
                .disabled(offline.localItem(record.id) == nil)
        } else {
            if let item = offline.localItem(record.id) {
                if let play { Button("Play") { play(item) } }
                ShareLink(item: item.url) { Label("Share file", systemImage: "square.and.arrow.up") }
            } else if record.status == "Downloading" || record.status == "Queued" {
                Button("Pause download") { offline.pause(record.id) }
            } else if record.status == "Missing" {
                Button("Download again") { offline.resume(record.id) }
            } else if ["Paused", "Failed"].contains(record.status) {
                Button(record.resumeData == nil ? "Restart download" : "Resume download") { offline.resume(record.id) }
            }
            Button("Rename") { beginRename(record) }
            Button("Select") { selecting = true; selected.insert(record.id) }
            Button("Delete permanently", role: .destructive) { askDelete([record.id]) }
        }
    }
}

private struct FolderProgress: View {
    let offline: OfflineLibrary
    let group: FolderGroup

    var body: some View {
        let complete = Double(group.completed)
        let total = Double(group.records.count)
        let active = group.records.filter { $0.status == "Downloading" }
        if active.isEmpty {
            ProgressView(value: complete, total: total)
        } else {
            TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                let progress = active.reduce(complete) { sum, record in
                    let bytes = offline.transferBytes(record)
                    guard bytes.expected > 0 else { return sum }
                    return sum + min(1, Double(bytes.received) / Double(bytes.expected))
                }
                ProgressView(value: min(total, progress), total: total)
            }
        }
    }
}

private struct TransferStatus: View {
    let offline: OfflineLibrary
    let record: DownloadRecord

    var body: some View {
        if record.status == "Downloading" {
            TimelineView(.periodic(from: .now, by: 0.25)) { _ in
                let bytes = offline.transferBytes(record)
                VStack(alignment: .leading, spacing: 5) {
                    label(bytes.received)
                    if bytes.expected > 0 {
                        ProgressView(value: Double(min(bytes.received, bytes.expected)), total: Double(bytes.expected))
                    } else { LoadingIndicator(label: "Downloading", size: 16) }
                }
            }
        } else { label(record.received) }
    }

    private func label(_ bytes: Int64) -> some View {
        let status = record.cached && record.file != nil ? "Viewing cache" : record.status
        return Text("\(status) · \(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))")
            .font(.caption).foregroundStyle(.secondary)
    }
}
