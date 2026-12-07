import Foundation

/// Results kept for a few minutes: going back to a show, a listing or a search is instant, and
/// fewer requests means fewer Cloudflare checks. Thread-safe.
nonisolated final class TimedCache<Value: Sendable>: @unchecked Sendable {
    private let lifetime: TimeInterval
    private let limit: Int
    private let lock = NSLock()
    private var entries: [String: (value: Value, date: Date)] = [:]

    init(lifetime: TimeInterval = 300, limit: Int = 200) {
        self.lifetime = lifetime
        self.limit = limit
    }

    func value(for key: String, now: Date = .now) -> Value? {
        lock.withLock {
            guard let entry = entries[key] else { return nil }
            guard now.timeIntervalSince(entry.date) < lifetime else {
                entries[key] = nil
                return nil
            }
            return entry.value
        }
    }

    func store(_ value: Value, for key: String, now: Date = .now) {
        lock.withLock {
            if entries.count >= limit {
                // drop the oldest few rather than grow without bound
                for (key, _) in entries.sorted(by: { $0.value.date < $1.value.date }).prefix(limit / 4) {
                    entries[key] = nil
                }
            }
            entries[key] = (value, now)
        }
    }

    func remove(_ key: String) {
        lock.withLock { entries[key] = nil }
    }
}
