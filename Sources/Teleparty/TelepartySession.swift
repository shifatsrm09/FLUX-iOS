import Foundation
#if canImport(Combine)
import Combine
#endif
#if canImport(CryptoKit)
import CryptoKit
#endif

final class TelepartySession: ObservableObject {
    static let shared = TelepartySession()
    @Published private(set) var status = "Not connected"
    @Published private(set) var code = ""
    @Published private(set) var active = false
    @Published private(set) var connecting = false
    @Published private(set) var isHost = false
    @Published private(set) var memberCount = 0
    @Published var error: String?
    @Published private(set) var currentMedia: MediaItem?
    @Published var requestedMedia: MediaItem?
    var snapshot: (() -> (position: Double, duration: Double, playing: Bool))?
    var applyPlayback: ((Double, Bool) -> Void)?
    var playerMedia: MediaItem?
    private let transport = TelepartyTransport()
    private var decoder = TelepartyDecoder()
    private var member = ""
    private var hostMember = ""
    private var peers: [String: Date] = [:]
    private var seen: [String: [Int]] = [:]
    private var timer: Timer?
    private var discovery: Timer?
    private var sequence = 0
    private var messageSequence = 0
    private var revision = 0
    private var offset: Double?
    private var pendingHostTimestamp: Double?
    private var ping: Double?
    private var ticks = 0
    private var position = 0.0
    private var timestamp = 0.0
    private var playing = false
    private var schedule: DispatchWorkItem?
    private var mediaResolution: Task<Void, Never>?
    private var generation = UUID()
    private var awaitingAlignment = false
    private var locallySuspended = false
    private var lastCorrection = 0.0
    private var lastReadiness = ""
    private var lastStateRequest = 0.0
    var now: Double { floor(ProcessInfo.processInfo.systemUptime * 1000) }
    private var hostNow: Double { now + (offset ?? 0) }
    var recentRooms: [String] { UserDefaults.standard.stringArray(forKey: "telepartyRooms") ?? [] }

    init() {
        transport.received = { [weak self] in self?.receive($0) }
        transport.failed = { [weak self] message in
            guard let self else { return }
            self.disconnect(); self.error = message; self.status = "Disconnected — rejoin to reconnect"
        }
    }

    func host() { connect(String(Int.random(in: 10000...99999)), hosting: true) }
    func join(_ code: String) { connect(code.trimmingCharacters(in: .whitespacesAndNewlines), hosting: false) }
    private func connect(_ roomCode: String, hosting: Bool) {
        guard roomCode.count == 5, roomCode.allSatisfy({ $0.isASCII && $0.isNumber }) else {
            error = "Enter the five-digit desktop room code."; return
        }
        leave()
        code = roomCode; isHost = hosting; connecting = true; error = nil
        member = "FX_" + UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(12)
        hostMember = hosting ? member : ""
        let hash = SHA256.hash(data: Data(("flux-teleparty-v1:" + code).utf8)).map { String(format: "%02x", $0) }.joined()
        status = "Connecting securely…"
        transport.connect(username: member, room: "FLUX-TP-" + hash.prefix(16))
    }

    func leave() {
        if active { publish(type: "bye") }
        disconnect(); code = ""; status = "Not connected"; error = nil
    }
    private func disconnect() {
        locallySuspended = false
        generation = UUID(); schedule?.cancel(); discovery?.invalidate(); timer?.invalidate()
        mediaResolution?.cancel(); mediaResolution = nil
        transport.close(); active = false; connecting = false; memberCount = 0
        peers.removeAll(); seen.removeAll(); decoder = TelepartyDecoder()
        offset = nil; pendingHostTimestamp = nil; ping = nil; revision = 0; sequence = 0; ticks = 0
        currentMedia = nil; requestedMedia = nil; awaitingAlignment = false; lastReadiness = ""
    }
    private func joined() {
        guard connecting else { return }
        discovery?.invalidate(); connecting = false; active = true
        status = isHost ? "Hosting" : "Joined"
        memberCount = peers.count + 1
        var recent = recentRooms.filter { $0 != code }; recent.insert(code, at: 0)
        UserDefaults.standard.set(Array(recent.prefix(3)), forKey: "telepartyRooms")
        publish(type: "presence"); event("syncme"); clockPing()
        if isHost, let item = playerMedia {
            opened(item)
            if let sample = snapshot?() {
                playing = sample.playing
                position = max(0, sample.position)
                timestamp = hostNow
            }
            sendState()
        }
    }
    private func publish(type: String, name: String? = nil, data: [String: Any] = [:]) {
        var object: [String: Any] = ["v": 1, "t": type, "f": member]
        if isHost && ["hello", "presence"].contains(type) { object["h"] = 1 }
        if let name { sequence += 1; object["i"] = sequence; object["e"] = name; object["d"] = data }
        do {
            messageSequence += 1
            for frame in try TelepartyProtocol.chatFrames(object, messageID: String(messageSequence, radix: 36)) {
                transport.send(["Chat": frame])
            }
        } catch { self.error = "The Teleparty message is too large." }
    }
    private func event(_ name: String, _ data: [String: Any] = [:]) {
        guard active else { return }; publish(type: "event", name: name, data: data)
    }
    private func heartbeat(_ echo: Double = 0) {
        var ping: [String: Any] = ["clientLatencyCalculation": Date().timeIntervalSince1970, "clientRtt": 0]
        if echo > 0 { ping["latencyCalculation"] = echo }
        transport.send(["State": ["ping": ping, "playstate": ["position": 0, "paused": true, "doSeek": false]]])
    }
    private func clockPing() {
        guard !isHost else { return }; ping = now; event("ts", ["q": ping!])
    }
    private func tick() {
        ticks += 1; heartbeat()
        if ticks % 10 == 0 { publish(type: "presence") }
        if ticks % 3 == 0 { clockPing() }
        let expired = peers.filter { Date().timeIntervalSince($0.value) > 32 }.map(\.key)
        for peer in expired { remove(peer) }
    }
    private func remove(_ peer: String) {
        peers[peer] = nil; seen[peer] = nil; memberCount = peers.count + (active ? 1 : 0)
        if peer == hostMember && active {
            position = expectedPosition
            timestamp = now
            pendingHostTimestamp = nil
            hostMember = (Array(peers.keys) + [member]).sorted().first ?? member
            isHost = hostMember == member; offset = nil
            status = isHost ? "Hosting" : "Joined"
            publish(type: "presence"); event("syncme")
        }
    }
    private func receive(_ object: [String: Any]) {
        if let hello = object["Hello"] as? [String: Any] {
            if let assigned = hello["username"] as? String { member = assigned; if isHost { hostMember = member } }
            heartbeat(); publish(type: "hello")
            status = "Finding room members…"
            timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
            discovery = Timer.scheduledTimer(withTimeInterval: isHost ? 1.2 : 3.5, repeats: false) { [weak self] _ in
                guard let self else { return }
                if self.isHost { self.joined() }
                else { self.disconnect(); self.error = "No FLUX host found in this room. Check the code and try again." }
            }
        }
        if let state = object["State"] as? [String: Any], let ping = state["ping"] as? [String: Any], let echo = ping["latencyCalculation"] as? Double { heartbeat(echo) }
        guard let chat = object["Chat"] as? [String: Any], let sender = chat["username"] as? String,
              sender != member, let message = chat["message"] as? String,
              let payload = decoder.receive(sender: sender, chat: message), let type = payload["t"] as? String else { return }
        if type == "bye" { remove(sender); return }
        guard ["hello", "presence", "event"].contains(type) else { return }
        peers[sender] = Date(); memberCount = peers.count + 1
        if connecting && isHost { disconnect(); error = "That room code is already occupied. Tap Host again."; return }
        if !isHost && (payload["h"] as? Int == 1 || hostMember.isEmpty) { hostMember = sender }
        if type == "hello" { seen[sender] = nil; publish(type: "presence"); sendState() }
        if type == "presence" { joined() }
        guard active, type == "event", let name = payload["e"] as? String else { return }
        let seq = payload["i"] as? Int ?? 0
        if seq > 0 {
            if seen[sender, default: []].contains(seq) { return }
            seen[sender, default: []].append(seq)
            seen[sender] = Array(seen[sender, default: []].suffix(256))
        }
        handle(name, payload["d"] as? [String: Any] ?? [:], sender: sender)
    }

    func opened(_ item: MediaItem) {
        playerMedia = item
        guard active else { return }
        if currentMedia?.url == item.url { awaitingAlignment = true; event("syncme"); return }
        // A local selection supersedes any previously published remote open.
        mediaResolution?.cancel()
        requestedMedia = nil
        guard TelepartyMedia.encode(item.url) != nil else {
            error = "This item cannot be shared with desktop Teleparty. Choose a media-server stream."; return
        }
        currentMedia = item; revision += 1; position = 0; timestamp = hostNow; playing = true
        var data = mediaData(); data["t"] = 0
        event("open", data)
    }
    // The room timeline keeps running while this device has no video output.
    func suspendLocalPlayback() {
        guard active, !locallySuspended, let currentMedia, currentMedia.url == playerMedia?.url else { return }
        if !awaitingAlignment, let sample = snapshot?(), sample.playing {
            position = max(0, sample.position)
            timestamp = hostNow
            pendingHostTimestamp = nil
        }
        locallySuspended = true
    }

    func resumeConnection() {
        guard active else { return }
        if locallySuspended {
            locallySuspended = false
            awaitingAlignment = true
        }
        publish(type: "presence")
        clockPing()
        if isHost {
            // Don't publish VLC's temporary local pause before realignment.
            if !awaitingAlignment { sendState() }
        } else { event("syncme") }
    }
    private func openRemote(_ item: MediaItem) {
        mediaResolution?.cancel()
        if item.kind == .video { requestedMedia = item; return }
        let token = generation
        mediaResolution = Task { @MainActor [weak self] in
            do {
                let items = try await Catalog.listing(item)
                guard let self, !Task.isCancelled, self.generation == token, self.currentMedia?.url == item.url else { return }
                guard let video = items.first(where: { TelepartyMedia.acceptsResolvedVideo($0, from: item) }) else {
                    self.error = "The shared media page did not contain a playable video. Open an episode on desktop first."
                    return
                }
                self.currentMedia = video
                self.requestedMedia = video
            } catch {
                guard let self, !Task.isCancelled, self.generation == token, self.currentMedia?.url == item.url else { return }
                self.error = "Could not open the shared video: \(error.localizedDescription)"
                self.event("mismatch", ["s": item.url.host ?? "media server"])
            }
        }
    }
    private func mediaData() -> [String: Any] {
        guard let item = currentMedia, let id = TelepartyMedia.encode(item.url) else { return [:] }
        return ["id": id, "n": String(item.title.prefix(300)), "rev": revision, "ht": hostNow]
    }
    private func sendState() {
        guard !locallySuspended, !awaitingAlignment, isHost || offset != nil,
              let sample = snapshot?(), currentMedia != nil, currentMedia?.url == playerMedia?.url else { return }
        var data = mediaData(); guard !data.isEmpty else { return }
        data["t"] = sample.position; data["d"] = sample.duration; data["p"] = sample.playing ? 1 : 0
        event("state", data)
    }
    func localControl(_ name: String, position: Double, playing: Bool) {
        guard active, currentMedia != nil, currentMedia?.url == playerMedia?.url, position.isFinite else { return }
        revision += 1; self.position = max(0, position); self.playing = playing; timestamp = hostNow
        pendingHostTimestamp = nil
        awaitingAlignment = false; schedule?.cancel()
        event(name, ["t": self.position, "rev": revision, "ht": timestamp])
    }
    func ready(_ ready: Bool) {
        guard active, !locallySuspended else { return }
        let state = ready ? "r" : "b"
        if state != lastReadiness { lastReadiness = state; event("rd", ["s": state, "t": snapshot?().position ?? 0, "rev": revision]) }
        guard ready, currentMedia?.url == playerMedia?.url else { return }
        if awaitingAlignment { align(); awaitingAlignment = false; lastCorrection = now }
        else if !isHost, offset != nil, now - lastCorrection > 30000, let sample = snapshot?() {
            lastCorrection = now
            if abs(sample.position - expectedPosition) > 1500 { align() }
        }
        if !isHost, now - lastStateRequest > 30000 {
            lastStateRequest = now
            event("syncme")
        }
    }
    private var expectedPosition: Double { max(0, position + (playing ? max(0, hostNow - timestamp) : 0)) }
    private func align() {
        guard !locallySuspended else { return }
        applyPlayback?(expectedPosition, playing)
    }
    private func handle(_ name: String, _ data: [String: Any], sender: String) {
        if name == "syncme" { sendState(); return }
        if name == "ts", let q = data["q"] as? Double {
            if let r = data["r"] as? Double, let s = data["s"] as? Double {
                guard sender == hostMember, data["p"] as? String == member, q == ping, now - q < 10000 else { return }
                let previousOffset = offset ?? 0
                let firstSample = offset == nil
                let newOffset = ((r - q) + (s - now)) / 2
                guard newOffset.isFinite, s >= r, now - q >= s - r else { return }
                offset = newOffset; ping = nil
                if firstSample {
                    timestamp = pendingHostTimestamp ?? (timestamp + newOffset - previousOffset)
                    pendingHostTimestamp = nil
                    if currentMedia != nil { awaitingAlignment = true }
                }
            } else if isHost { event("ts", ["p": sender, "q": q, "r": now, "s": now]) }
            return
        }
        if name == "lopen" {
            schedule?.cancel(); mediaResolution?.cancel(); awaitingAlignment = false
            currentMedia = nil; requestedMedia = nil
            if let sample = snapshot?() { applyPlayback?(sample.position, false) }
            error = "The room opened a local file. Shared local-file verification is not available on iPhone yet."
            return
        }
        // A desktop local-file timeline must never control a different stream on the phone.
        if data["mid"] != nil { return }
        guard ["open", "state", "play", "pause", "seek"].contains(name) else { return }
        let incomingRevision = data["rev"] as? Int ?? revision + 1
        guard incomingRevision >= revision, let time = data["t"] as? Double ?? (name == "open" ? 0 : nil), time.isFinite, time >= 0, time <= 604800000 else { return }
        if name == "open" || name == "state" {
            guard let id = data["id"] as? String, let item = TelepartyMedia.decode(id, title: data["n"] as? String ?? "") else {
                error = "The desktop shared an unsupported media identifier."; return
            }
            let changed = currentMedia?.url != item.url
            currentMedia = item
            if changed || name == "open" { openRemote(item) }
        }
        revision = incomingRevision; position = time
        if name == "play" || name == "open" { playing = true }
        if name == "pause" { playing = false }
        if name == "state" { playing = data["p"] as? Int == 1 }
        let rawTimestamp = data["ht"] as? Double ?? hostNow
        pendingHostTimestamp = !isHost && offset == nil ? data["ht"] as? Double : nil
        timestamp = offset != nil || isHost ? rawTimestamp : hostNow
        if name == "pause" || name == "seek" { timestamp = hostNow; pendingHostTimestamp = nil }
        schedule?.cancel(); awaitingAlignment = true
        // Freeze progress immediately, even while VLC is waiting for seek readiness.
        if !playing, currentMedia != nil, currentMedia?.url == playerMedia?.url {
            align()
        }
        let delay = name == "play" ? min(2, max(0, (timestamp - hostNow) / 1000)) : 0
        if delay > 0 {
            let token = generation
            awaitingAlignment = false
            let work = DispatchWorkItem { [weak self] in
                guard let self, self.generation == token else { return }; self.awaitingAlignment = true
            }
            schedule = work; DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
        }
    }
}
