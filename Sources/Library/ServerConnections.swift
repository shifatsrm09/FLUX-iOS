import SwiftUI
import Network

@MainActor
final class ServerConnections: ObservableObject {
    enum Result: Equatable {
        case connected(Int)
        case unavailable

        var label: String {
            switch self {
            case .connected(let ms): return "\(ms) ms"
            case .unavailable: return "Unavailable"
            }
        }
    }

    @Published private(set) var results: [MediaServer: Result] = [:]
    @Published private(set) var testing: Set<MediaServer> = []
    // Commit availability only when the batch finishes. Launch is optimistic.
    @Published private(set) var available = MediaServer.allCases
    @Published var warning = false
    private let monitor = NWPathMonitor()
    private var receivedInitialPath = false
    private var pendingRefresh: Task<Void, Never>?
    private var probes: [MediaServer: Task<Void, Never>] = [:]
    private var started = false
    private var notifyOnFailure = false
    var offline: Bool { available.isEmpty }

    func startOnce() {
        guard !started else { return }
        started = true
        monitor.pathUpdateHandler = { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                // The first callback describes the network already being tested.
                guard self.receivedInitialPath else {
                    self.receivedInitialPath = true
                    return
                }
                self.scheduleRefresh()
            }
        }
        monitor.start(queue: .main)
        notifyOnFailure = true
        checkAll()
    }

    deinit {
        monitor.cancel()
        pendingRefresh?.cancel()
        for probe in probes.values { probe.cancel() }
    }

    func scheduleRefresh() {
        guard started else { return }
        // Keep the last committed availability while the route settles. Results
        // from a request on the previous network must never replace it.
        pendingRefresh?.cancel()
        for probe in probes.values { probe.cancel() }
        probes.removeAll()
        testing.removeAll()
        pendingRefresh = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(1500)) }
            catch { return }
            guard !Task.isCancelled else { return }
            self?.pendingRefresh = nil
            self?.checkAll()
        }
    }

    func checkAll() {
        guard testing.isEmpty else { return }
        pendingRefresh?.cancel()
        pendingRefresh = nil
        for server in MediaServer.allCases { check(server) }
    }

    func check(_ server: MediaServer) {
        guard testing.insert(server).inserted else { return }
        probes[server] = Task { [weak self] in
            let result = await Self.probe(server)
            guard !Task.isCancelled, let self else { return }
            probes[server] = nil
            results[server] = result
            testing.remove(server)
            guard testing.isEmpty else { return }
            available = MediaServer.allCases.filter { self.results[$0] != .unavailable }
            warning = offline && (warning || notifyOnFailure)
            notifyOnFailure = false
        }
    }

    private nonisolated static func probe(_ server: MediaServer) async -> Result {
        guard let endpoint = server.connectionURL else { return .unavailable }
        let start = ProcessInfo.processInfo.systemUptime
        do {
            let request = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 4)
            _ = try await Catalog.request(request)
            return .connected(Int((ProcessInfo.processInfo.systemUptime - start) * 1000))
        } catch { return .unavailable }
    }
}

struct OfflineNotice: View {
    @ObservedObject var connections: ServerConnections
    let settings: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.5).ignoresSafeArea()
            VStack(spacing: 14) {
                Text("No BDIX connection").font(.headline)
                Text("You may be offline or on a network without BDIX access. Streaming and search are disabled. You can still watch downloaded videos.")
                    .font(.subheadline).foregroundStyle(.secondary)
                HStack(spacing: 12) {
                    Button("Ignore") { connections.warning = false }
                        .buttonStyle(.bordered)
                    Button(connections.testing.isEmpty ? "Retry" : "Checking…") { connections.checkAll() }
                        .buttonStyle(.borderedProminent)
                        .disabled(!connections.testing.isEmpty)
                }
                Button("Turn off this message in Settings", action: settings)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .buttonStyle(.plain)
            }
            .multilineTextAlignment(.center)
            .padding(22)
            .frame(maxWidth: 340)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
            .padding(.horizontal, 24)
            .accessibilityAddTraits(.isModal)
        }
    }
}
