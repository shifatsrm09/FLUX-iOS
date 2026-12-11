import Foundation
import CFNetwork
import Security

/// Syncplay's newline-delimited TCP protocol, upgraded in-place before sending identity.
final class TelepartyTransport: NSObject, StreamDelegate {
    var received: (([String: Any]) -> Void)?
    var failed: ((String) -> Void)?
    private var input: InputStream?
    private var output: OutputStream?
    private var incoming = Data()
    private var outgoing = Data()
    private var waitingTLS = true
    private var hello: [String: Any] = [:]
    private var timeout: Timer?
    private let host = "syncplay.pl"

    func connect(username: String, room: String) {
        close()
        waitingTLS = true
        hello = ["Hello": ["username": username, "room": ["name": room],
            "version": "1.2.255", "realversion": "1.7.6",
            "features": ["sharedPlaylists": true, "chat": true, "featureList": true,
                         "readiness": true, "managedRooms": true, "persistentRooms": false, "uiMode": "GUI"]]]
        Stream.getStreamsToHost(withName: host, port: 8995, inputStream: &input, outputStream: &output)
        for stream in [input as Stream?, output as Stream?].compactMap({ $0 }) {
            stream.delegate = self
            stream.schedule(in: .main, forMode: .common)
            stream.open()
        }
        send(["TLS": ["startTLS": "send"]])
        timeout = Timer.scheduledTimer(withTimeInterval: 20, repeats: false) { [weak self] _ in
            self?.fail("The Teleparty relay did not complete its secure connection. Try again.")
        }
    }

    func close() {
        timeout?.invalidate(); timeout = nil
        for stream in [input as Stream?, output as Stream?].compactMap({ $0 }) {
            stream.delegate = nil
            stream.close()
            stream.remove(from: .main, forMode: .common)
        }
        input = nil; output = nil
        incoming.removeAll(); outgoing.removeAll()
    }

    func send(_ object: [String: Any]) {
        guard let bytes = try? JSONSerialization.data(withJSONObject: object), outgoing.count + bytes.count < 262144 else { return }
        outgoing.append(bytes); outgoing.append(contentsOf: [13, 10])
        flush()
    }

    private func flush() {
        guard let output else { return }
        while !outgoing.isEmpty && output.hasSpaceAvailable {
            let count = outgoing.withUnsafeBytes { output.write($0.bindMemory(to: UInt8.self).baseAddress!, maxLength: outgoing.count) }
            if count < 0 { fail(output.streamError?.localizedDescription ?? "Connection write failed"); return }
            if count == 0 { return }
            outgoing.removeFirst(count)
        }
    }

    private func fail(_ message: String) { close(); failed?(message) }

    func stream(_ aStream: Stream, handle eventCode: Stream.Event) {
        switch eventCode {
        case .hasSpaceAvailable: flush()
        case .hasBytesAvailable:
            guard let input else { return }
            var buffer = [UInt8](repeating: 0, count: 4096)
            while input.hasBytesAvailable {
                let count = input.read(&buffer, maxLength: buffer.count)
                guard count > 0 else { break }
                incoming.append(contentsOf: buffer.prefix(count))
                guard incoming.count <= 262144 else { fail("Relay message exceeded the size limit"); return }
                while let end = incoming.firstIndex(of: 10) {
                    let line = incoming.prefix(upTo: end)
                    incoming.removeSubrange(...end)
                    guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { continue }
                    if waitingTLS {
                        guard (object["TLS"] as? [String: Any])?["startTLS"] as? String == "true",
                              let context = SSLCreateContext(nil, .clientSide, .streamType) else {
                            fail("The relay rejected StartTLS"); return
                        }
                        SSLSetProtocolVersionMin(context, .tlsProtocol12)
                        let status = host.withCString { SSLSetPeerDomainName(context, $0, host.utf8.count) }
                        guard status == noErr,
                              input.setProperty(context, forKey: Stream.PropertyKey(rawValue: kCFStreamPropertySSLContext as String)) else {
                            fail("Could not enable verified TLS"); return
                        }
                        // Socket stream pairs share their SSL context; never disable certificate validation.
                        waitingTLS = false
                        send(hello)
                        return
                    }
                    if object["Hello"] != nil { timeout?.invalidate(); timeout = nil }
                    if let error = object["Error"] { fail("Relay: \(error)"); return }
                    received?(object)
                }
            }
        case .errorOccurred: fail(aStream.streamError?.localizedDescription ?? "Secure connection failed")
        case .endEncountered: fail("Teleparty connection closed. Rejoin to reconnect.")
        default: break
        }
    }
}
