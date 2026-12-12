// Linux harness: production session/media/protocol code, deterministic transport and player.
import Foundation

@propertyWrapper struct Published<Value> {
    var wrappedValue: Value
    init(wrappedValue: Value) { self.wrappedValue = wrappedValue }
}
protocol ObservableObject: AnyObject {}
enum SHA256 {
    static func hash(data: Data) -> [UInt8] {
        let process = Process(), input = Pipe(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sha256sum")
        process.standardInput = input; process.standardOutput = output
        try! process.run(); input.fileHandleForWriting.write(data); try! input.fileHandleForWriting.close()
        let hex = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).prefix(64)
        process.waitUntilExit()
        return stride(from: 0, to: 64, by: 2).map { offset in
            let start = hex.index(hex.startIndex, offsetBy: offset)
            return UInt8(hex[start..<hex.index(start, offsetBy: 2)], radix: 16)!
        }
    }
}
extension Bundle {
    static var module: Bundle { Bundle(path: FileManager.default.currentDirectoryPath + "/Sources")! }
}
final class TelepartyTransport {
    static var latest: TelepartyTransport!
    var received: (([String: Any]) -> Void)?
    var failed: ((String) -> Void)?
    var sent: [[String: Any]] = []
    var username = "", room = ""
    init() { Self.latest = self }
    func connect(username: String, room: String) { self.username = username; self.room = room }
    func close() { }
    func send(_ object: [String: Any]) { sent.append(object) }
    func incoming(_ object: [String: Any], sender: String = "FX_desktop") throws {
        for frame in try TelepartyProtocol.chatFrames(object, messageID: UUID().uuidString.prefix(8).description) {
            received?(["Chat": ["username": sender, "message": frame]])
        }
    }
    func events() -> [[String: Any]] {
        var decoder = TelepartyDecoder()
        return sent.compactMap { message in
            guard let chat = message["Chat"] as? String else { return nil }
            return decoder.receive(sender: username, chat: chat)
        }
    }
}

@main struct TelepartySessionTest {
    static func main() throws {
        let previousRooms = UserDefaults.standard.object(forKey: "telepartyRooms")
        defer {
            if let previousRooms { UserDefaults.standard.set(previousRooms, forKey: "telepartyRooms") }
            else { UserDefaults.standard.removeObject(forKey: "telepartyRooms") }
        }
        let session = TelepartySession(), transport = TelepartyTransport.latest!
        session.join("12345")
        precondition(transport.room == "FLUX-TP-" + SHA256.hash(data: Data("flux-teleparty-v1:12345".utf8)).prefix(8).map { String(format: "%02x", $0) }.joined())
        transport.received?(["Hello": ["username": transport.username]])
        try transport.incoming(["v": 1, "t": "presence", "f": "FX_desktop", "h": 1])
        precondition(session.active && !session.isHost && session.memberCount == 2)
        var applied: [(Double, Bool)] = []
        session.applyPlayback = { applied.append(($0, $1)) }
        let id = "df:node:172.16.50.14/TV/Dexter/Season%201/Episode01.mkv"
        func send(_ name: String, seq: Int, _ data: [String: Any]) throws {
            try transport.incoming(TelepartyProtocol.event(name, member: "FX_desktop", sequence: seq, data: data))
        }
        try send("open", seq: 1, ["id": id, "n": "Dexter", "t": 12000, "rev": 1])
        precondition(session.requestedMedia?.title == "Dexter")
        session.opened(session.currentMedia!)
        session.ready(false); precondition(applied.isEmpty)
        session.ready(true); precondition(applied.count == 1 && applied[0].0 >= 12000 && applied[0].1)
        try send("pause", seq: 2, ["t": 45000, "rev": 2])
        session.ready(true); precondition(applied.last!.0 == 45000 && !applied.last!.1)
        let before = applied.count
        try send("play", seq: 2, ["t": 0, "rev": 9]) // duplicate sequence
        try send("play", seq: 3, ["t": 0, "rev": 1]) // stale revision
        session.ready(true); precondition(applied.count == before)
        try send("seek", seq: 4, ["t": 90000, "rev": 3])
        session.ready(true); precondition(applied.last!.0 == 90000 && !applied.last!.1)
        session.localControl("play", position: 90000, playing: true)
        precondition(transport.events().last?["e"] as? String == "play")
        precondition((transport.events().last?["d"] as? [String: Any])?["rev"] as? Int == 4)
        let clock = transport.events().first { $0["e"] as? String == "ts" }!["d"] as! [String: Any]
        let q = clock["q"] as! Double
        precondition(q == floor(q))
        try send("ts", seq: 5, ["p": transport.username, "q": q, "r": q + 100000, "s": q + 100000])
        try send("state", seq: 6, ["id": id, "t": 15000, "p": 0, "rev": 5, "ht": q + 100000])
        session.ready(true); precondition(applied.last!.0 == 15000 && !applied.last!.1)
        let second = "df:node:172.16.50.14/TV/Dexter/Season%201/Episode02.mkv"
        try send("open", seq: 7, ["id": second, "n": "Episode 2", "rev": 6])
        let remote = session.requestedMedia!
        precondition(remote.title == "Episode 2")
        session.opened(remote)
        session.opened(TelepartyMedia.decode(id, title: "Episode 1")!)
        precondition(session.requestedMedia == nil && session.currentMedia?.title == "Episode 1")
        let appliedBeforeSuspension = applied.count
        session.suspendLocalPlayback()
        try send("pause", seq: 8, ["t": 73000, "rev": 8])
        session.ready(true)
        precondition(applied.count == appliedBeforeSuspension)
        session.resumeConnection()
        session.ready(true)
        precondition(applied.last!.0 == 73000 && !applied.last!.1)
        session.leave()
        try send("play", seq: 9, ["t": 0, "rev": 10])
        precondition(!session.active && session.currentMedia == nil)
        let host = TelepartySession(), hostTransport = TelepartyTransport.latest!
        let item = TelepartyMedia.decode(id, title: "Dexter")!
        host.playerMedia = item; host.snapshot = { (60000, 3600000, true) }
        host.host(); hostTransport.received?(["Hello": ["username": hostTransport.username]])
        RunLoop.current.run(until: Date().addingTimeInterval(1.4))
        precondition(host.active && host.isHost && host.currentMedia == item)
        precondition(hostTransport.events().contains { $0["e"] as? String == "state" })
        var restored: (Double, Bool)?
        host.applyPlayback = { restored = ($0, $1) }
        host.suspendLocalPlayback()
        host.snapshot = { (60000, 3600000, false) }
        let eventCount = hostTransport.events().count
        host.ready(true)
        host.resumeConnection()
        precondition(!hostTransport.events().dropFirst(eventCount).contains { ["state", "pause"].contains($0["e"] as? String ?? "") })
        host.ready(true)
        precondition(restored!.0 >= 60000 && restored!.1)
        host.localControl("pause", position: 64000, playing: false)
        precondition(hostTransport.events().last?["e"] as? String == "pause")
        host.suspendLocalPlayback()
        host.resumeConnection()
        host.ready(true)
        precondition(restored!.0 == 64000 && !restored!.1)
        host.leave()
        for valid in ["icc:node:10.16.100.244/a.mp4", "circle:node:index.circleftp.net/a.mkv",
                      "circle:node:15.1.4.2/a.mkv", "bdix:172.16.50.7/a.mp4", "icc:play:123", "circle:post:456"] {
            precondition(TelepartyMedia.decode(valid, title: "") != nil, valid)
        }
        for invalid in ["df:node:example.org/a.mkv", "icc:node:10.16.100.244.example.org/a.mp4",
                        "circle:node:notcircleftp.net/a.mkv", "bdix:example.org/a.mkv", "df:node:10.16.100.244/a.mp4",
                        "df:node:172.16.50.300/a.mkv", "df:node:172.16.50.14:9999/a.mkv",
                        "circle:node:15.1.4.2/a.mkv?x=1", "icc:node:10.16.100.244/a.mp4#fragment"] {
            precondition(TelepartyMedia.decode(invalid, title: "") == nil, invalid)
        }
        let page = TelepartyMedia.decode("icc:play:123", title: "")!
        precondition(!TelepartyMedia.acceptsResolvedVideo(item, from: page))
        print("PASS: episode supersession, background suspension, explicit pause, provider validation")
        precondition(TelepartyMedia.decode("df:node:172.16.50.14/%2e%2e/private", title: "") == nil)
        print("PASS: room hashing, host existing playback, join, remote open, buffering, pause/seek, duplicate/stale suppression, outgoing playback, clock exchange, leave, path validation")
    }
}
