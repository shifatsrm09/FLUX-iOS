import SwiftUI
import CryptoKit

private final class SyncTransport: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

struct SyncMember: Decodable, Identifiable { let id: String }
struct SyncReply: Decodable {
    var rows: [SyncRow]?
    var members: [SyncMember]?
    var more: Bool?
    var revoked: Bool?
}

@MainActor
final class DeviceSync: ObservableObject {
    static let shared = DeviceSync()
    @Published var link: SyncLink?
    @Published var members: [SyncMember] = []
    @Published var status = ""
    @Published var pairing = false
    @Published var code = ""
    @Published var comparison = ""
    @Published var canApprove = false
    @Published var openSettings = false
    @Published var pairStatus = ""
    private(set) var hosting = false
    private var pairSocket: URLSessionWebSocketTask?
    private var peer = ""
    private var agreed = false
    private var secret: SyncKey?
    private var events: URLSessionWebSocketTask?
    private var retry: Task<Void, Never>?
    private var delay = 2
    private var active = false
    private var busy = false
    private var again = false
    var journal = SyncJournal()
    private let session = URLSession(configuration: .ephemeral, delegate: SyncTransport(), delegateQueue: nil)
    private static let endpoint = "flux-sync.flux-desktop.workers.dev/v1/"

    private init() {
        do {
            if let saved = try SyncLink.load() {
                link = saved
                journal = SyncJournal.load(saved)
                if journal.cursor == 0 { seed(saved) }
            }
        } catch { status = "Unlock your device and reopen FLUX to access Sync." }
    }

    private func request(_ path: String, _ group: SyncLink? = nil, socket: Bool = false) -> URLRequest {
        var req = URLRequest(url: URL(string: (socket ? "wss://" : "https://") + Self.endpoint + path)!)
        if let group {
            req.setValue(group.room, forHTTPHeaderField: "X-Room")
            req.setValue("Bearer " + group.token, forHTTPHeaderField: "Authorization")
        }
        return req
    }

    private func post<T: Encodable>(_ path: String, _ group: SyncLink, _ body: T) async throws -> SyncReply {
        var req = request(path, group)
        req.httpMethod = "POST"
        req.timeoutInterval = 15
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONEncoder().encode(body)
        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse else { throw SyncFailure.unavailable }
        if http.statusCode == 403, (try? JSONDecoder().decode(SyncReply.self, from: data))?.revoked == true {
            if link?.id == group.id { try disconnect() }
            throw SyncFailure.revoked
        }
        guard http.statusCode == 200 else { throw SyncFailure.http(http.statusCode) }
        return try JSONDecoder().decode(SyncReply.self, from: data)
    }

    private func failure(_ error: Error, step: String, socket: URLSessionWebSocketTask? = nil) -> String {
        let code: Int?
        if case SyncFailure.http(let status) = error {
            code = status
        } else {
            code = (socket?.response as? HTTPURLResponse)?.statusCode
        }
        if let code, code >= 400 {
            let reason: String
            switch code {
            case 409 where step == "Add device": reason = "The group has 10 devices. Disconnect one first."
            case 409, 410: reason = "Code expired, already used or unavailable. Create a new code."
            case 429: reason = "Too many requests. Wait one minute and retry."
            case 401, 403: reason = "Access denied. Start pairing again."
            default: reason = "The service rejected the request. Try again."
            }
            return "\(step) failed (HTTP \(code)). \(reason)"
        }
        switch error {
        case SyncFailure.storage: return "Couldn’t save the device link in Keychain. Unlock your device and try again."
        case SyncFailure.revoked: return "This device no longer has access to the sync group."
        case SyncFailure.invalid: return "\(step) failed. The encrypted data couldn’t be verified."
        case is DecodingError: return "\(step) failed. The response was incomplete or invalid."
        default: break
        }
        if let socket, socket.closeCode == .normalClosure {
            return "The pairing session ended. Create a new code and try again."
        }
        return "\(step) failed. \(error.localizedDescription)"
    }

    static func valid(_ code: String) -> Bool {
        code.utf8.count == 10 && code.utf8.allSatisfy { (48...57).contains($0) }
    }

    static func pairingCode(_ value: String) -> String? {
        let prefix = "flux://sync/pair?code="
        guard value.hasPrefix(prefix) else { return nil }
        let pin = String(value.dropFirst(prefix.count))
        return valid(pin) ? pin : nil
    }

    func open(_ url: URL) {
        guard let pin = Self.pairingCode(url.absoluteString) else { return }
        openSettings = true
        if link != nil { status = "Already linked. Disconnect before joining a different group." }
        else if !pairing { start(pin) }
    }

    private struct Peer: Decodable { let pub, id: String }
    private struct Invitation: Codable { let room, key: String }

    func start(_ input: String? = nil) {
        guard !pairing, input.map({ Self.valid($0) && link == nil }) ?? true else { return }
        let pin = input ?? (0..<10).map { _ in String(Int.random(in: 0...9)) }.joined()
        let token = link?.token ?? Data.randomBytes(32).syncHex
        let group = link ?? SyncLink(room: Data(("flux:" + token).utf8).sha256.syncHex,
                                     token: token, key: .randomBytes(32))
        hosting = input == nil
        status = ""
        pairing = true
        pairStatus = "Connecting…"
        let local = Curve25519.KeyAgreement.PrivateKey()
        let pub = local.publicKey.rawRepresentation
        var req = request(hosting ? "pair/host" : "pair/join", socket: true)
        req.setValue(pin, forHTTPHeaderField: "X-Room")
        req.setValue(pub.syncHex, forHTTPHeaderField: "X-Public")
        req.setValue(group.id, forHTTPHeaderField: "X-Device")
        let socket = session.webSocketTask(with: req)
        pairSocket = socket
        Task {
            var step = "Create group"
            do {
                if hosting && link == nil { _ = try await post("create", group, [String:String]()) }
                guard pairSocket === socket else { return }
                step = "Pairing connection"
                socket.resume()
                while pairSocket === socket {
                    let frame = try await socket.receive()
                    guard pairSocket === socket else { return }
                    guard case .string(let message) = frame else { throw SyncFailure.invalid }
                    if hosting && message == "ready" {
                        code = pin
                        pairStatus = "Valid for five minutes. Keep this code private. Anyone with it can join."
                    } else if let secret {
                        if hosting && message == "confirmed" && !agreed {
                            // Only the joining device asks the user to compare codes.
                            agreed = true
                            pairStatus = "Linking…"
                            step = "Add device"
                            _ = try await post("add", group, ["id": peer])
                            guard pairSocket === socket else { return }
                            if link == nil { try install(group) }
                            step = "Send invitation"
                            let invite = Invitation(room: group.room, key: group.key.syncHex)
                            try await socket.send(.string(try secret.seal(invite, binding: pin)))
                        } else if hosting && agreed && message == "sent" {
                            cancel()
                            exchange()
                        } else if !hosting && agreed {
                            step = "Verify invitation"
                            let invite: Invitation = try secret.open(message, binding: pin)
                            _ = try Data(syncHex: invite.room)
                            let joined = SyncLink(room: invite.room, token: token, key: try Data(syncHex: invite.key))
                            step = "Check group access"
                            let reply = try await post("sync", joined, SyncBatch(since: 0, rows: []))
                            guard reply.members?.contains(where: { $0.id == joined.id }) == true else {
                                throw SyncFailure.revoked
                            }
                            guard pairSocket === socket else { return }
                            try install(joined)
                            cancel()
                        } else { throw SyncFailure.invalid }
                    } else {
                        step = "Verify device"
                        let other = try JSONDecoder().decode(Peer.self, from: Data(message.utf8))
                        _ = try Data(syncHex: other.id)
                        let remote = try Data(syncHex: other.pub)
                        let key = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: remote)
                        let raw = try local.sharedSecretFromKeyAgreement(with: key)
                        var context = Data("FLUX/link/v1".utf8)
                        context.append(raw.withUnsafeBytes { Data($0) })
                        context.append(Data(pin.utf8))
                        context.append(hosting ? pub + remote : remote + pub)
                        context.append(Data((hosting ? group.id + other.id : other.id + group.id).utf8))
                        peer = other.id
                        secret = SyncKey(bytes: context.sha256)
                        let match = (Data("compare".utf8) + context.sha256).sha256.syncHex
                        comparison = [0,4,8].map { String(match.dropFirst($0).prefix(4)) }.joined(separator: " ").uppercased()
                        step = "Pairing connection"
                        pairStatus = hosting ? "Confirm on the joining device. Cancel if the codes differ." : "Confirm only if both screens match."
                        canApprove = !hosting
                    }
                }
            } catch {
                if pairSocket === socket { cancel(failure(error, step: step, socket: socket)) }
            }
        }
    }

    func approve() {
        guard !hosting, canApprove, let socket = pairSocket else { return }
        canApprove = false
        agreed = true
        pairStatus = "Linking…"
        Task {
            guard pairSocket === socket else { return }
            do {
                try await socket.send(.string("confirmed"))
            } catch {
                if pairSocket === socket { cancel(failure(error, step: "Send confirmation", socket: socket)) }
            }
        }
    }

    func cancel(_ reason: String = "") {
        pairSocket?.cancel(with: .goingAway, reason: nil)
        pairSocket = nil
        secret = nil
        agreed = false
        canApprove = false
        peer = ""
        comparison = ""
        code = ""
        pairing = false
        status = reason
    }

    private func install(_ group: SyncLink) throws {
        try group.save()
        link = group
        journal = SyncJournal()
        seed(group)
        listen()
        exchange()
    }

    func remove(_ id: String) async {
        guard let group = link else { return }
        do {
            let result = try await post("remove", group, ["id": id])
            guard link?.id == group.id else { return }
            if id == group.id { try disconnect() }
            else { members = result.members ?? [] }
        } catch { if link != nil { status = failure(error, step: "Remove device") } }
    }

    private func disconnect() throws {
        try SyncLink.erase()
        cancel()
        stopListening()
        link = nil
        members = []
        journal = SyncJournal()
        UserDefaults.standard.removeObject(forKey: SyncJournal.storage)
        status = "Disconnected. Local media data was kept."
    }

    func setActive(_ value: Bool) {
        active = value
        if value { listen() } else { stopListening() }
    }

    private func stopListening() {
        retry?.cancel()
        events?.cancel(with: .goingAway, reason: nil)
        events = nil
    }

    private func listen() {
        guard active, let group = link, events == nil else { return }
        let socket = session.webSocketTask(with: request("events", group, socket: true))
        events = socket
        socket.resume()
        Task {
            do {
                while events === socket {
                    let frame = try await socket.receive()
                    guard events === socket else { return }
                    if case .string(let value) = frame, value == "ready" || value == "changed" {
                        delay = 2
                        exchange()
                    }
                }
            } catch {
                guard events === socket else { return }
                events = nil
                exchange() // Detect revocation even if the socket upgrade was denied.
                scheduleRetry()
            }
        }
    }

    private func scheduleRetry() {
        guard active, link != nil else { return }
        retry?.cancel()
        let seconds = delay
        delay = min(60, delay * 2)
        retry = Task {
            do { try await Task.sleep(nanoseconds: UInt64(seconds) * 1_000_000_000) }
            catch { return }
            if events == nil { listen() } else { exchange() }
        }
    }

    func exchange() {
        guard let group = link else { return }
        if busy { again = true; return }
        busy = true
        Task {
            defer {
                busy = false
                if again { again = false; exchange() }
            }
            do {
                repeat {
                    again = false
                    let rows = Array(journal.pending.values.prefix(25))
                    let result = try await post("sync", group, SyncBatch(since: journal.cursor, rows: rows))
                    guard link?.id == group.id else { return }
                    members = result.members ?? []
                    try merge(result.rows ?? [], group)
                    for row in rows where journal.pending[row.k]?.t == row.t { journal.pending[row.k] = nil }
                    try journal.save(group)
                    again = again || result.more == true || !journal.pending.isEmpty
                } while again
                status = "Up to date"
            } catch {
                guard link?.id == group.id else { return }
                status = failure(error, step: "Sync") + " Changes will retry automatically."
                scheduleRetry()
            }
        }
    }
}
