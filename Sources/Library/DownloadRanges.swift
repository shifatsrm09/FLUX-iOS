import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// Persist a separate generation so a late callback cannot complete a replacement transfer.
struct DownloadRanges: Codable {
    let generation: UUID
    let size: Int64
    let validator: String
    static let slots = 0..<4

    static func probe(_ url: URL, cellular: Bool) async -> Self? {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 5)
        request.httpMethod = "HEAD"
        request.allowsCellularAccess = cellular
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        guard let (_, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse else { return nil }
        return plan(http)
    }

    static func plan(_ http: HTTPURLResponse) -> Self? {
        guard http.statusCode == 200, http.expectedContentLength >= 64 * 1024 * 1024,
              http.value(forHTTPHeaderField: "Accept-Ranges")?.lowercased() == "bytes" else { return nil }
        let tag = http.value(forHTTPHeaderField: "ETag")
        guard let validator = tag?.hasPrefix("\"") == true ? tag : http.value(forHTTPHeaderField: "Last-Modified"),
              !validator.isEmpty else { return nil }
        return Self(generation: UUID(), size: http.expectedContentLength, validator: validator)
    }

    func range(_ slot: Int) -> Range<Int64> {
        let chunk = size / Int64(Self.slots.count)
        let start = Int64(slot) * chunk
        return start..<(slot == Self.slots.last ? size : start + chunk)
    }

    func request(_ url: URL, slot: Int, cellular: Bool) -> URLRequest {
        let bytes = range(slot)
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.allowsCellularAccess = cellular
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        request.setValue("bytes=\(bytes.lowerBound)-\(bytes.upperBound - 1)", forHTTPHeaderField: "Range")
        request.setValue(validator, forHTTPHeaderField: "If-Range")
        return request
    }

    func accepts(_ http: HTTPURLResponse, slot: Int, length: Int64) -> Bool {
        let bytes = range(slot)
        let field = validator.hasPrefix("\"") ? "ETag" : "Last-Modified"
        return http.statusCode == 206 && length == bytes.count &&
            http.value(forHTTPHeaderField: "Content-Range") == "bytes \(bytes.lowerBound)-\(bytes.upperBound - 1)/\(size)" &&
            http.value(forHTTPHeaderField: field) == validator &&
            (http.value(forHTTPHeaderField: "Content-Encoding") ?? "identity") == "identity" &&
            !["text/html", "application/json"].contains(http.mimeType ?? "")
    }

    func part(_ slot: Int, in directory: URL) -> URL {
        directory.appendingPathComponent("\(generation.uuidString).\(slot)")
    }

    func completed(in directory: URL) -> Set<Int> {
        Set(Self.slots.filter { slot in
            let attrs = try? FileManager.default.attributesOfItem(atPath: part(slot, in: directory).path)
            return (attrs?[.size] as? NSNumber)?.int64Value == Int64(range(slot).count)
        })
    }

    // Keep the parts intact until the final move. A suspended app can restart the join.
    func assemble(in directory: URL) async throws -> URL {
        let output = directory.appendingPathComponent(generation.uuidString + ".joined")
        let files = FileManager.default
        try? files.removeItem(at: output)
        try files.copyItem(at: part(0, in: directory), to: output)
        do {
            let writer = try FileHandle(forWritingTo: output)
            defer { try? writer.close() }
            try writer.seekToEnd()
            for slot in Self.slots.dropFirst() {
                let reader = try FileHandle(forReadingFrom: part(slot, in: directory))
                defer { try? reader.close() }
                while let bytes = try reader.read(upToCount: 1024 * 1024), !bytes.isEmpty {
                    try Task.checkCancellation()
                    try writer.write(contentsOf: bytes)
                }
            }
            guard try writer.offset() == UInt64(size) else { throw CocoaError(.fileReadCorruptFile) }
            try writer.synchronize()
            return output
        } catch {
            try? files.removeItem(at: output)
            throw error
        }
    }

    func clean(in directory: URL) {
        for slot in Self.slots { try? FileManager.default.removeItem(at: part(slot, in: directory)) }
        try? FileManager.default.removeItem(at: directory.appendingPathComponent(generation.uuidString + ".joined"))
    }
}

@MainActor
final class RangeTransfers {
    private var tasks: [UUID: [Int: URLSessionDownloadTask]] = [:]
    private var finished: [UUID: Set<Int>] = [:]
    private var joining: [UUID: Task<Void, Never>] = [:]
    var assembling: Bool { !joining.isEmpty }
    func isJoining(_ plan: DownloadRanges) -> Bool { joining[plan.generation] != nil }

    static func identity(_ task: URLSessionTask) -> (UUID, Int)? {
        let fields = (task.taskDescription ?? "").split(separator: ":")
        guard fields.count == 2, let id = UUID(uuidString: String(fields[0])),
              let slot = Int(fields[1]), DownloadRanges.slots.contains(slot) else { return nil }
        return (id, slot)
    }

    func attach(_ task: URLSessionDownloadTask, id: UUID, slot: Int) {
        if let active = tasks[id]?[slot], active.taskIdentifier != task.taskIdentifier {
            task.cancel()
            return
        }
        tasks[id, default: [:]][slot] = task
        if task.state == .suspended { task.resume() }
    }

    func start(_ plan: DownloadRanges, url: URL, session: URLSession, directory: URL,
               cellular: Bool, completion: @escaping (Result<URL, Error>) -> Void) {
        let id = plan.generation
        guard joining[id] == nil else { return }
        let done = plan.completed(in: directory)
        finished[id] = done
        if done.count == DownloadRanges.slots.count {
            joining[id] = Task {
                do {
                    let result = try await plan.assemble(in: directory)
                    guard !Task.isCancelled else { return }
                    joining[id] = nil
                    completion(.success(result))
                } catch {
                    guard !Task.isCancelled else { return }
                    joining[id] = nil
                    completion(.failure(error))
                }
            }
            return
        }
        for slot in DownloadRanges.slots where !done.contains(slot) && tasks[id]?[slot] == nil {
            let task = session.downloadTask(with: plan.request(url, slot: slot, cellular: cellular))
            task.taskDescription = "\(id.uuidString):\(slot)"
            attach(task, id: id, slot: slot)
        }
    }

    func active(_ task: URLSessionTask, id: UUID, slot: Int) -> Bool {
        tasks[id]?[slot]?.taskIdentifier == task.taskIdentifier
    }

    func accept(_ task: URLSessionDownloadTask, plan: DownloadRanges, slot: Int, location: URL, directory: URL) throws {
        let files = FileManager.default
        let size = (try files.attributesOfItem(atPath: location.path)[.size] as? NSNumber)?.int64Value ?? 0
        guard let http = task.response as? HTTPURLResponse, plan.accepts(http, slot: slot, length: size)
        else { throw URLError(.badServerResponse) }
        let destination = plan.part(slot, in: directory)
        if files.fileExists(atPath: destination.path) { try files.removeItem(at: destination) }
        try files.moveItem(at: location, to: destination)
        tasks[plan.generation]?[slot] = nil
    }

    func progress(_ plan: DownloadRanges) -> Int64 {
        let id = plan.generation
        return DownloadRanges.slots.reduce(Int64(0)) { total, slot in
            let bytes = finished[id]?.contains(slot) == true ? Int64(plan.range(slot).count)
                : tasks[id]?[slot]?.countOfBytesReceived ?? 0
            return total + bytes
        }
    }

    func stop(_ plan: DownloadRanges) {
        let id = plan.generation
        joining.removeValue(forKey: id)?.cancel()
        tasks.removeValue(forKey: id)?.values.forEach { $0.cancel() }
        finished[id] = nil
    }
}
