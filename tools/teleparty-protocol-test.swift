import Foundation

@main struct TelepartyProtocolTest {
    static func main() throws {
        let payload = TelepartyProtocol.event("open", member: "FX_ios_test", sequence: 1,
            data: ["id": "df:node:172.16.50.14/" + String(repeating: "Dexter%20", count: 70) + ".mkv", "n": "Dexter বাংলা", "t": 12000, "rev": 1, "ht": 45000])
        let frames = try TelepartyProtocol.chatFrames(payload, messageID: "1")
        precondition(frames.count > 1 && frames.count <= 64)
        precondition(frames.allSatisfy { $0.utf8.count <= 150 })
        var decoder = TelepartyDecoder()
        var result: [String: Any]?
        for frame in frames.reversed() { result = decoder.receive(sender: "FX_ios_test", chat: frame) ?? result }
        precondition(tryJSON(result ?? [:]) == tryJSON(payload))
        precondition(decoder.receive(sender: "spoof", chat: "FLUX|{\"v\":1,\"f\":\"FX_ios_test\",\"t\":\"hello\"}") == nil)
        let start = Date()
        _ = decoder.receive(sender: "FX_ios_test", chat: frames[0], now: start)
        for frame in frames.dropFirst() { precondition(decoder.receive(sender: "FX_ios_test", chat: frame, now: start.addingTimeInterval(11)) == nil) }
        do {
            _ = try TelepartyProtocol.chatFrames(["x": String(repeating: "x", count: 9000)], messageID: "2")
            fatalError("Oversized payload accepted")
        } catch TelepartyProtocol.EncodingError.oversized { }
        if CommandLine.arguments.count > 1 {
            let url = URL(fileURLWithPath: CommandLine.arguments[1])
            try JSONSerialization.data(withJSONObject: ["payload": payload, "frames": frames]).write(to: url)
        }
        if CommandLine.arguments.count > 2 {
            let bytes = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[2]))
            let capture = try JSONSerialization.jsonObject(with: bytes) as! [String: Any]
            let expected = capture["payload"] as! [String: Any]
            var desktopDecoder = TelepartyDecoder()
            var decoded: [String: Any]?
            for frame in capture["frames"] as! [String] {
                decoded = desktopDecoder.receive(sender: "FX_desktop", chat: frame) ?? decoded
            }
            precondition(tryJSON(decoded ?? [:]) == tryJSON(expected))
            print("PASS: actual desktop-encoded frames decoded by iOS protocol")
        }
        print("PASS: Unicode chunk round-trip, reverse ordering, sender validation, expiration, size bounds")
    }
    static func tryJSON(_ object: [String: Any]) -> Data {
        try! JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
    }
}
