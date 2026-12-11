import Foundation

/// Wire envelopes shared with desktop FLUX's Syncplay chat transport.
enum TelepartyProtocol {
    enum EncodingError: Error { case oversized }
    static func event(_ name: String, member: String, sequence: Int, data: [String: Any]) -> [String: Any] {
        ["v": 1, "t": "event", "f": member, "i": sequence, "e": name, "d": data]
    }

    static func chatFrames(_ payload: [String: Any], messageID: String) throws -> [String] {
        let bytes = try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
        guard bytes.count <= 8192 else { throw EncodingError.oversized }
        let single = "FLUX|" + String(decoding: bytes, as: UTF8.self)
        if single.utf8.count <= 150 { return [single] }
        let encoded = bytes.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        let characters = Array(encoded)
        let slices = stride(from: 0, to: characters.count, by: 70).map {
            String(characters[$0..<min($0 + 70, characters.count)])
        }
        guard slices.count <= 64 else { throw EncodingError.oversized }
        return try slices.enumerated().map { index, slice in
            let chunk: [String: Any] = ["t": "c", "m": messageID, "i": index, "n": slices.count, "d": slice]
            let json = try JSONSerialization.data(withJSONObject: chunk, options: [.sortedKeys])
            let frame = "FLUX|" + String(decoding: json, as: UTF8.self)
            guard frame.utf8.count <= 150 else { throw EncodingError.oversized }
            return frame
        }
    }
}

/// Reassembly is sender-scoped, bounded and expires incomplete messages.
struct TelepartyDecoder {
    private struct Partial {
        let count: Int
        let created: Date
        var slices: [Int: String] = [:]
    }
    private var partials: [String: Partial] = [:]

    mutating func receive(sender: String, chat: String, now: Date = Date()) -> [String: Any]? {
        partials = partials.filter { now.timeIntervalSince($0.value.created) < 10 }
        guard !sender.isEmpty, sender.count <= 32, chat.hasPrefix("FLUX|"), chat.utf8.count <= 4096,
              let bytes = String(chat.dropFirst(5)).data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: bytes) as? [String: Any] else { return nil }
        if object["t"] as? String != "c" { return validated(object, sender: sender) }
        guard let id = object["m"] as? String, !id.isEmpty, id.count <= 32,
              let index = object["i"] as? Int, let count = object["n"] as? Int,
              count > 0, count <= 64, index >= 0, index < count,
              let slice = object["d"] as? String, !slice.isEmpty, slice.utf8.count <= 4096 else { return nil }
        let key = sender + ":" + id
        if partials[key] == nil {
            guard partials.count < 32 else { return nil }
            partials[key] = Partial(count: count, created: now)
        }
        guard var part = partials[key], part.count == count else { partials[key] = nil; return nil }
        if let old = part.slices[index], old != slice { partials[key] = nil; return nil }
        part.slices[index] = slice
        guard part.slices.values.reduce(0, { $0 + $1.utf8.count }) <= 12288 else { partials[key] = nil; return nil }
        partials[key] = part
        guard part.slices.count == count else { return nil }
        partials[key] = nil
        var encoded = (0..<count).compactMap { part.slices[$0] }.joined()
            .replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        encoded += String(repeating: "=", count: (4 - encoded.count % 4) % 4)
        guard let data = Data(base64Encoded: encoded), data.count <= 8192,
              let result = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return validated(result, sender: sender)
    }

    private func validated(_ object: [String: Any], sender: String) -> [String: Any]? {
        guard object["v"] as? Int == 1, object["f"] as? String == sender else { return nil }
        return object
    }
}
