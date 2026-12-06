import Foundation

/// Where the provider site currently lives. Sites like this move domains often (hianime.at now
/// redirects to hianime.fm), so the scraper follows a permanent redirect once and remembers the
/// new address, which saves a round trip on every later request. Settings can also set it by hand.
nonisolated enum SiteAddress {
    static let defaultHost = "hianime.at"
    private static var defaults: UserDefaults { .standard }

    /// The site's origin (`https://host`), always valid.
    static var current: URL {
        normalized(defaults.string(forKey: Prefs.siteAddress) ?? "") ?? URL(string: "https://\(defaultHost)")!
    }

    static var currentHost: String { current.host() ?? defaultHost }

    /// Remembers `finalURL`'s origin when a request to the current site ended up on another host.
    static func follow(from requested: URL, to finalURL: URL) {
        guard let from = requested.host(), let to = finalURL.host(),
              from != to, from == currentHost,
              let origin = normalized(finalURL.absoluteString)
        else { return }
        defaults.set(origin.host() ?? to, forKey: Prefs.siteAddress)
    }

    static func reset() { defaults.removeObject(forKey: Prefs.siteAddress) }

    /// Accepts `hianime.fm`, `https://hianime.fm/`, `hianime.fm/home` … and returns `https://hianime.fm`.
    static func normalized(_ input: String) -> URL? {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if !text.contains("://") { text = "https://" + text }
        guard let components = URLComponents(string: text),
              let host = components.host?.lowercased(), host.contains("."),
              !host.contains(" ")
        else { return nil }
        var origin = URLComponents()
        origin.scheme = components.scheme == "http" ? "http" : "https"
        origin.host = host
        origin.port = components.port
        return origin.url
    }
}
