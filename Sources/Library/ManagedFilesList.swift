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

    private var visible: [DownloadRecord] {
        let records = offline.records.filter {
            (includeCache || !$0.cached) &&
            (completedOnly ? offline.localItem($0.id) != nil : !$0.item.url.isFileURL) &&
            (query.isEmpty || $0.item.title.localizedCaseInsensitiveContains(query))
        }
        let sorted = sortNewest ? Array(records.reversed()) : records.sorted { $0.item.title.localizedStandardCompare($1.item.title) == .orderedAscending }
        guard !completedOnly else { return sorted }
        // Keep current transfers above finished files, preserving the chosen sort in each group.
        let active = sorted.filter { $0.status == "Downloading" }
        return active + sorted.filter { $0.status != "Downloading" }
    }
    private var chosen: [DownloadRecord] {
        offline.records.filter { selected.contains($0.id) && (includeCache || !$0.cached) && (completedOnly || $0.file == nil) }
    }
    var body: some View {
        let visible = self.visible
        let chosen = selected.isEmpty ? [] : self.chosen
        let sharedURLs = chosen.compactMap { offline.localItem($0.id)?.url }
        VStack(spacing: 0) {
            HStack {
                if selecting {
                    Text("\(chosen.count) selected").font(.subheadline)
                    Spacer()
                    Menu("Selection") {
                        Button("Select all shown") { selected.formUnion(visible.filter { completedOnly || $0.file == nil }.map(\.id)) }
                            .disabled(visible.isEmpty)
                        Button("Clear selection") { selected.removeAll() }.disabled(selected.isEmpty)
                    }
                } else {
                    Text("\(visible.count) items").font(.subheadline).foregroundStyle(.secondary)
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
                List {
                    if !completedOnly && offline.collecting {
                        ProgressView("Finding videos in folder")
                        Button("Stop finding videos") { offline.stopFolderCollection() }
                    }
                    if visible.isEmpty {
                        Text(query.isEmpty ? (completedOnly ? "No files yet" : "No downloads yet") : "No matching files").foregroundStyle(.secondary)
                    }
                    ForEach(visible) { record in
                        HStack(spacing: 12) {
                            Button {
                                if !completedOnly && record.file != nil {
                                    if !selecting, offline.localItem(record.id) != nil { reveal?(record.id) }
                                }
                                else if selecting || play == nil { selecting = true; toggle(record.id) }
                                else if let item = offline.localItem(record.id) { play?(item) }
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: selecting && (completedOnly || record.file == nil) ? (selected.contains(record.id) ? "checkmark.circle.fill" : "circle") : (record.file == nil ? "arrow.down.circle" : "film"))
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
                                if let reveal {
                                    Button { reveal(record.id) } label: {
                                        Image(systemName: "doc.text.magnifyingglass")
                                            .frame(width: 44, height: 44)
                                    }
                                    .buttonStyle(.borderless)
                                    .disabled(offline.localItem(record.id) == nil)
                                    .accessibilityLabel("Show in Library")
                                    .accessibilityValue(record.item.title)
                                }
                                if completedOnly || record.file == nil {
                                    Menu { actions(record) } label: {
                                        Image(systemName: "ellipsis").frame(width: 44, height: 44)
                                    }
                                    .accessibilityLabel("Actions for \(record.item.title)")
                                }
                            }
                        }
                        .contextMenu { actions(record) }
                        .id(record.id)
                        .listRowBackground(record.id == libraryTarget ? Color.fluxAccent.opacity(0.32) : Color.clear)
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            if completedOnly || record.file == nil {
                                Button("Delete", role: .destructive) { askDelete([record.id]) }
                                Button("Rename") { beginRename(record) }
                            }
                        }
                    }
                }
                .listStyle(.plain)
                .task(id: libraryTarget) {
                    guard let id = libraryTarget, completedOnly else { return }
                    selecting = false
                    selected.removeAll()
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
        .confirmationDialog("Delete \(deletion.count) \(deletion.count == 1 ? "item" : "items") permanently?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete permanently", role: .destructive) {
                offline.remove(Set(deletion))
                selected.formIntersection(offline.records.map(\.id))
                deletion = []
            }
            Button("Cancel", role: .cancel) { deletion = [] }
        } message: {
            let titles = offline.records.filter { deletion.contains($0.id) }.map(\.item.title)
            Text(titles.prefix(6).joined(separator: "\n") + (titles.count > 6 ? "\n…and \(titles.count - 6) more" : "") + "\n\nDownloaded and imported copies will be permanently removed from this iPhone. Unfinished transfers will be cancelled. This cannot be undone; original files on servers or outside FLUX are kept.")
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

    private func toggle(_ id: UUID) {
        if !selected.insert(id).inserted { selected.remove(id) }
    }
    private func askDelete(_ ids: [UUID]) { deletion = ids; confirmDelete = !ids.isEmpty }
    private func beginRename(_ record: DownloadRecord) { name = record.item.title; renaming = record }

    @ViewBuilder private func actions(_ record: DownloadRecord) -> some View {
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
                    } else { ProgressView() }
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
