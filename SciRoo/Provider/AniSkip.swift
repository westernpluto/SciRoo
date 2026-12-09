import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking // URLSession on Linux
#endif

/// Opening/ending timestamps from the AniSkip community database (what `ani-skip` uses with mpv).
nonisolated enum AniSkip {
    nonisolated struct Interval: Hashable, Codable, Sendable {
        nonisolated enum Kind: String, Codable, Sendable {
            case opening = "op", ending = "ed", recap, mixedOpening = "mixed-op", mixedEnding = "mixed-ed"
        }
        let kind: Kind
        let start: Double
        let end: Double
        /// Length of the video the timestamps were submitted against.
        var sourceLength: Double? = nil

        /// Openings, endings and recaps; a plain and a "mixed" opening are the same slot.
        var slot: Int {
            switch kind {
            case .opening, .mixedOpening: 0
            case .ending, .mixedEnding: 1
            case .recap: 2
            }
        }

        var label: String {
            switch kind {
            case .opening, .mixedOpening: "Skip Opening"
            case .ending, .mixedEnding: "Skip Ending"
            case .recap: "Skip Recap"
            }
        }

        func contains(_ time: Double) -> Bool { time >= start && time < end - 0.5 }
    }

    nonisolated private struct Response: Decodable {
        nonisolated struct Result: Decodable {
            nonisolated struct Span: Decodable { let startTime: Double; let endTime: Double }
            let interval: Span
            let skipType: String
            let episodeLength: Double?
        }
        let found: Bool
        let results: [Result]?
    }

    static func decode(_ data: Data) -> [Interval] {
        guard let response = try? JSONDecoder().decode(Response.self, from: data), response.found else { return [] }
        return (response.results ?? []).compactMap { result in
            guard let kind = Interval.Kind(rawValue: result.skipType),
                  result.interval.endTime > result.interval.startTime
            else { return nil }
            return Interval(kind: kind, start: result.interval.startTime, end: result.interval.endTime,
                            sourceLength: result.episodeLength.flatMap { $0 > 0 ? $0 : nil })
        }
        .sorted { $0.start < $1.start }
    }

    /// AniSkip returns every submission, often for different cuts of the episode (TV vs. web,
    /// with or without a recap), so one episode can have an opening at 0:03 *and* a "mixed"
    /// opening at 0:58. Keep one interval per slot: the one submitted for the video length
    /// closest to `duration`, dropping cuts more than 10% off. Without a duration yet, prefer
    /// the plain kinds.
    static func select(_ intervals: [Interval], duration: Double) -> [Interval] {
        let known = duration.isFinite && duration > 0
        let candidates = intervals.filter { !known || $0.start < duration }
        let bySlot = Dictionary(grouping: candidates, by: \.slot)
        return bySlot.values.compactMap { group -> Interval? in
            func mismatch(_ interval: Interval) -> Double {
                guard known, let length = interval.sourceLength else { return .infinity }
                return abs(length - duration)
            }
            let best = group.min { a, b in
                let (ma, mb) = (mismatch(a), mismatch(b))
                if ma != mb { return ma < mb }
                return a.kind.rawValue.count < b.kind.rawValue.count  // "op" before "mixed-op"
            }
            guard let best else { return nil }
            if known, let length = best.sourceLength, abs(length - duration) > duration * 0.1 { return nil }
            return best
        }
        .sorted { $0.start < $1.start }
    }

    /// Best effort: any failure just means no skip buttons.
    @concurrent
    static func intervals(malID: Int, episode: Int) async -> [Interval] {
        var components = URLComponents(string: "https://api.aniskip.com/v2/skip-times/\(malID)/\(episode)")!
        components.queryItems = ["op", "ed", "recap", "mixed-op", "mixed-ed"].map { URLQueryItem(name: "types[]", value: $0) }
            + [URLQueryItem(name: "episodeLength", value: "0")]
        guard let url = components.url else { return [] }
        var request = URLRequest(url: url, timeoutInterval: 10)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        guard let result = try? await URLSession.shared.data(for: request),
              (result.1 as? HTTPURLResponse)?.statusCode == 200
        else { return [] }
        return decode(result.0)
    }
}
