import Foundation

// Five one-second intervals, weighted by actual elapsed time. Compare each
// transfer separately so removing a file cannot subtract another file's bytes.
struct DownloadSpeedMeter {
    private var previous: [UUID: Int64] = [:]
    private var samples: [(time: TimeInterval, bytes: Int64)] = []


    mutating func sample(_ totals: [UUID: Int64], at now: TimeInterval) -> Double? {
        defer { previous = totals }
        guard let last = samples.last, now > last.time, now - last.time < 5 else {
            samples = [(now, 0)]
            return nil
        }
        var bytes = last.bytes
        for (id, total) in totals {
            if let old = previous[id] { bytes += max(0, total - old) }
        }
        samples.append((now, bytes))
        if samples.count > 6 { samples.removeFirst() }
        let first = samples[0]
        return Double(bytes - first.bytes) / (now - first.time) / 1_000_000
    }
}
