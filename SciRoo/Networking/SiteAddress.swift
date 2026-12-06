import Foundation

/// Where each source currently lives. These sites move domains often (hianime.at now redirects
/// to hianime.fm), so a permanent move is followed once and remembered, which saves a round trip
/// on every later request. Settings can also set an address by hand.
nonisolated enum SiteAddress {
    private static var defaults: UserDefaults { .standard }

    static func key(_ source: Source) -> String { "siteAddress.\(source.rawValue)" }

    /// The source's origin (`https://host`), always valid.
    static func current(for source: Source) -> URL {
        normalized(defaults.string(forKey: key(source)) ?? "") ?? URL(string: "https://\(source.defaultHost)")!
    }

    static func currentHost(for source: Source) -> String {
        current(for: source).host() ?? source.defaultHost
    }

    /// Remembers `finalURL`'s host when a request to a source's current host ended up elsewhere.
    static func follow(from requested: URL, to finalURL: URL) {
        guard let from = requested.host(), let to = finalURL.host(), from != to,
              let source = Source.allCases.first(where: { currentHost(for: $0) == from }),
              let origin = normalized(finalURL.absoluteString), let host = origin.host()
        else { return }
        defaults.set(origin.port.map { "\(host):\($0)" } ?? host, forKey: key(source))
    }

    static func set(_ input: String, for source: Source) {
        if let origin = normalized(input), let host = origin.host() {
            defaults.set(origin.port.map { "\(host):\($0)" } ?? host, forKey: key(source))
        } else {
            reset(source)
        }
    }

    static func reset(_ source: Source) { defaults.removeObject(forKey: key(source)) }

    /// Accepts `hianime.fm`, `https://hianime.fm/`, `hianime.fm/home` … and returns `https://hianime.fm`.
    static func normalized(_ input: String) -> URL? {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if !text.contains("://") { text = "https://" + text }
        guard let components = URLComponents(string: text),
              let host = components.host?.lowercased(), host.contains("."),
              !host.contains(" "), !host.contains("%")
        else { return nil }
        var origin = URLComponents()
        origin.scheme = components.scheme == "http" ? "http" : "https"
        origin.host = host
        origin.port = components.port
        return origin.url
    }
}
