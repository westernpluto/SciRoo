import Foundation

/// Opening/ending timestamps from the AniSkip community database (what `ani-skip` uses with mpv).
nonisolated enum AniSkip {
    nonisolated struct Interval: Hashable, Sendable {
        nonisolated enum Kind: String, Sendable {
            case opening = "op", ending = "ed", recap, mixedOpening = "mixed-op", mixedEnding = "mixed-ed"
        }
        let kind: Kind
        let start: Double
        let end: Double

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
            return Interval(kind: kind, start: result.interval.startTime, end: result.interval.endTime)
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
