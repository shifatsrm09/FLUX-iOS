#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
source tools/env.sh
{
cat <<'SWIFT'
import Foundation
import FoundationNetworking
protocol ObservableObject {}
final class NWPathMonitor {
    static var latest: NWPathMonitor?
    var pathUpdateHandler: ((Int) -> Void)?
    func start(queue: DispatchQueue) {
        Self.latest = self
        pathUpdateHandler?(0)
    }
    func cancel() { pathUpdateHandler = nil }
}
@propertyWrapper struct Published<T> { var wrappedValue: T }
enum MediaServer: CaseIterable {
    case dhaka, icc, circle
    var connectionURL: URL? { URL(string: "http://fixture/\(self)") }
}
@MainActor enum Catalog {
    static var online = Set<MediaServer>()
    static var calls = 0, active = 0, peak = 0
    static func request(_ request: URLRequest) async throws -> Data {
        let name = request.url!.lastPathComponent
        let server: MediaServer = name == "icc" ? .icc : name == "circle" ? .circle : .dhaka
        calls += 1
        active += 1
        peak = max(active,peak)
        defer { active -= 1 }
        try await Task.sleep(for: .milliseconds(server == .circle ? 50 : 5))
        if !online.contains(server) { throw URLError(.notConnectedToInternet) }
        return Data()
    }
}
SWIFT
sed -n '/^@MainActor$/,/^}/p' Sources/Library/ServerConnections.swift
cat <<'SWIFT'
for mask in 0..<8 {
    let servers = MediaServer.allCases
    Catalog.online = Set(servers.enumerated().filter { mask & (1 << $0.offset) != 0 }.map(\.element))
    let state = ServerConnections()
    let before = Catalog.calls
    state.startOnce()
    state.startOnce()
    precondition(state.available == servers && state.testing.count == 3 && !state.warning)
    while !state.testing.isEmpty {
        precondition(state.available == servers && !state.warning)
        try await Task.sleep(for: .milliseconds(2))
    }
    precondition(Catalog.calls == before + 3 && Catalog.peak == 3)
    precondition(Set(state.available) == Catalog.online && state.warning == (mask == 0))
    if mask == 0 {
        state.checkAll()
        while !state.testing.isEmpty { await Task.yield() }
        precondition(state.warning)
        state.warning = false
        precondition(state.offline)
        Catalog.online = [.circle]
        state.checkAll()
        while !state.testing.isEmpty { await Task.yield() }
        precondition(!state.warning && state.available == [.circle])
        Catalog.online.insert(.icc)
        state.check(.icc)
        while !state.testing.isEmpty { await Task.yield() }
        precondition(state.available == [.icc,.circle])
    }
}
let live = ServerConnections()
live.startOnce()
while !live.testing.isEmpty { await Task.yield() }
let baseline = Catalog.calls
let monitor = NWPathMonitor.latest!
Catalog.online = []
for i in 1...4 { monitor.pathUpdateHandler?(i) }
try await Task.sleep(for: .milliseconds(200))
precondition(!live.offline && Catalog.calls == baseline)
try await Task.sleep(for: .milliseconds(1550))
precondition(live.offline && !live.warning && Catalog.calls == baseline + 3)
Catalog.online = [.icc, .circle]
live.scheduleRefresh()
monitor.pathUpdateHandler?(5)
try await Task.sleep(for: .milliseconds(1750))
precondition(live.available == [.icc,.circle] && !live.warning && Catalog.calls == baseline + 6)
Catalog.online = []
live.checkAll()
try await Task.sleep(for: .milliseconds(15))
monitor.pathUpdateHandler?(6)
try await Task.sleep(for: .milliseconds(100))
precondition(!live.offline)
Catalog.online = Set(MediaServer.allCases)
try await Task.sleep(for: .milliseconds(1700))
precondition(live.available == MediaServer.allCases && !live.warning)
print("PASS: route bursts coalesced, silent offline transition, foreground recovery, stale probes discarded")
print("PASS: optimistic launch, one parallel batch, eight availability combinations, ignore, retry and manual recovery")
SWIFT
} | swift -
