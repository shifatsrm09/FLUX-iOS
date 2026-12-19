import Foundation
import Network
import Security

// Syncplay starts with one plaintext request. Insert TLS above this framer on
// the same socket so NWConnection.ready includes certificate verification.
private final class SyncplayUpgrade: NWProtocolFramerImplementation {
    static let label = "Syncplay StartTLS"
    static let host = "syncplay.pl"
    static let definition = NWProtocolFramer.Definition(implementation: SyncplayUpgrade.self)
    private var reply = Data()

    init(framer: NWProtocolFramer.Instance) {}

    func start(framer: NWProtocolFramer.Instance) -> NWProtocolFramer.StartResult {
        framer.writeOutput(data: Data("{\"TLS\":{\"startTLS\":\"send\"}}\r\n".utf8))
        return .willMarkReady
    }

    func handleInput(framer: NWProtocolFramer.Instance) -> Int {
        var complete = false
        _ = framer.parseInput(minimumIncompleteLength: 1, maximumLength: 4096) { buffer, _ in
            guard let buffer else { return 0 }
            let count = buffer.firstIndex(of: 10).map { $0 + 1 } ?? buffer.count
            reply.append(contentsOf: buffer.prefix(count))
            complete = reply.last == 10
            return count
        }
        guard reply.count <= 4096 else {
            framer.markFailed(error: .posix(.EMSGSIZE))
            return 0
        }
        guard complete else { return 1 }
        guard let object = try? JSONSerialization.jsonObject(with: reply) as? [String: Any],
              (object["TLS"] as? [String: Any])?["startTLS"] as? String == "true" else {
            framer.markFailed(error: .posix(.EPROTO))
            return 0
        }
        let tls = NWProtocolTLS.Options()
        sec_protocol_options_set_min_tls_protocol_version(tls.securityProtocolOptions, .TLSv12)
        sec_protocol_options_set_tls_server_name(tls.securityProtocolOptions, Self.host)
        do {
            try framer.prependApplicationProtocol(options: tls)
            framer.passThroughInput()
            framer.passThroughOutput()
            framer.markReady()
        } catch {
            framer.markFailed(error: .posix(.EPROTO))
        }
        return 0
    }

    func handleOutput(framer: NWProtocolFramer.Instance, message: NWProtocolFramer.Message,
                      messageLength: Int, isComplete: Bool) {
        // No application data may be written before TLS takes over.
        framer.markFailed(error: .posix(.EPROTO))
    }

    func wakeup(framer: NWProtocolFramer.Instance) {}
    func stop(framer: NWProtocolFramer.Instance) -> Bool { true }
    func cleanup(framer: NWProtocolFramer.Instance) {}
}

final class TelepartyTransport {
    var received: (([String: Any]) -> Void)?
    var failed: ((String) -> Void)?
    private var connection: NWConnection?
    private var incoming = Data()
    private var pendingBytes = 0
    private var timeout: Timer?
    private var ready = false
    private let limit = 262144

    func connect(username: String, room: String) {
        close()
        let parameters = NWParameters.tcp
        let upgrade = NWProtocolFramer.Options(definition: SyncplayUpgrade.definition)
        parameters.defaultProtocolStack.applicationProtocols.insert(upgrade, at: 0)
        let link = NWConnection(host: NWEndpoint.Host(SyncplayUpgrade.host), port: 8995, using: parameters)
        connection = link
        link.stateUpdateHandler = { [weak self, weak link] state in
            guard let self, let link, self.connection === link else { return }
            switch state {
            case .ready:
                guard !self.ready else { return }
                self.ready = true
                self.send(["Hello": ["username": username, "room": ["name": room],
                    "version": "1.2.255", "realversion": "1.7.6",
                    "features": ["sharedPlaylists": true, "chat": true, "featureList": true,
                                 "readiness": true, "managedRooms": true, "persistentRooms": false, "uiMode": "GUI"]]])
                self.read(link)
            case .failed(let error):
                self.fail(error.localizedDescription)
            case .waiting(let error) where self.ready:
                self.fail(error.localizedDescription)
            default: break
            }
        }
        timeout = Timer.scheduledTimer(withTimeInterval: 20, repeats: false) { [weak self, weak link] _ in
            guard let self, let link, self.connection === link else { return }
            self.fail("The Teleparty relay did not complete its secure connection. Try again.")
        }
        link.start(queue: .main)
    }

    func close() {
        timeout?.invalidate()
        timeout = nil
        connection?.stateUpdateHandler = nil
        connection?.cancel()
        connection = nil
        ready = false
        incoming.removeAll()
        pendingBytes = 0
    }

    func send(_ object: [String: Any]) {
        guard ready, let link = connection,
              var bytes = try? JSONSerialization.data(withJSONObject: object) else { return }
        bytes.append(contentsOf: [13, 10])
        let count = bytes.count
        guard pendingBytes + count <= limit else { fail("Relay write queue is full"); return }
        pendingBytes += count
        link.send(content: bytes, completion: .contentProcessed { [weak self, weak link] error in
            guard let self, let link, self.connection === link else { return }
            self.pendingBytes -= count
            if let error { self.fail(error.localizedDescription) }
        })
    }

    private func read(_ link: NWConnection) {
        link.receive(minimumIncompleteLength: 1, maximumLength: 16384) { [weak self, weak link] data, _, done, error in
            guard let self, let link, self.connection === link else { return }
            if let data { self.incoming.append(data) }
            while let end = self.incoming.firstIndex(of: 10) {
                let line = self.incoming.prefix(upTo: end)
                guard line.count <= self.limit else { self.fail("Relay message exceeded the size limit"); return }
                self.incoming.removeSubrange(...end)
                guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { continue }
                if object["Hello"] != nil { self.timeout?.invalidate(); self.timeout = nil }
                if let error = object["Error"] { self.fail("Relay: \(error)"); return }
                self.received?(object)
                guard self.connection === link else { return }
            }
            guard self.incoming.count <= self.limit else { self.fail("Relay message exceeded the size limit"); return }
            if let error { self.fail(error.localizedDescription) }
            else if done { self.fail("Teleparty connection closed. Rejoin to reconnect.") }
            else { self.read(link) }
        }
    }

    private func fail(_ message: String) {
        close()
        failed?(message)
    }
}
