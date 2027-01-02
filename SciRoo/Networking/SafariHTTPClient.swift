import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking // URLSession on Linux
#endif

/// The desktop ani-cli shells out to curl-impersonate so Cloudflare sees a browser's TLS and
/// HTTP/2 fingerprint. On iOS that is unnecessary: URLSession runs on the same network stack
/// (CFNetwork + Network.framework + BoringSSL) as Safari, so the handshake *is* Safari's.
/// We only have to send Safari's headers and keep cookies, so a solved Cloudflare challenge
/// (see `CloudflareChallengeView`) carries over to the scraper.
nonisolated final class SafariHTTPClient: Sendable {
    static let shared = SafariHTTPClient()

    #if os(macOS)
    /// Safari on a Mac (which has said 10_15_7 whatever the Mac runs, for years).
    static let userAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/27.1 Safari/605.1.15"
    #else
    /// Safari 26+ on iOS freezes the OS token at 18_6 in its user agent.
    static let userAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_6 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/27.1 Mobile/15E148 Safari/604.1"
    #endif

    let session: URLSession

    init() {
        let configuration = URLSessionConfiguration.default
        configuration.httpCookieStorage = .shared
        configuration.httpShouldSetCookies = true
        configuration.httpCookieAcceptPolicy = .always
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 30
        #if canImport(Darwin)
        configuration.waitsForConnectivity = false
        #endif
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.urlCache = nil
        configuration.httpMaximumConnectionsPerHost = 6
        configuration.httpAdditionalHeaders = [
            "User-Agent": Self.userAgent,
            "Accept": "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8",
            "Accept-Language": Self.acceptLanguage,
        ]
        session = URLSession(configuration: configuration)
    }

    /// `Accept-Language` the way Safari builds it from the user's preferred languages.
    private static var acceptLanguage: String {
        let languages = Locale.preferredLanguages.prefix(4)
        guard !languages.isEmpty else { return "en-US,en;q=0.9" }
        return languages.enumerated().map { index, language in
            index == 0 ? language : "\(language);q=\(String(format: "%.1f", 1.0 - Double(index) * 0.1))"
        }.joined(separator: ",")
    }

    /// GETs `url` and returns the body as text, the HTTP status code and the URL it ended up at
    /// after redirects.
    /// `cookies` replaces the stored cookies for this one request (AnimeHeaven's episode key).
    func fetch(_ url: URL, referer: String? = nil, accept: String? = nil,
               headers: [String: String] = [:], cookies: [String: String]? = nil) async throws -> (body: String, status: Int, url: URL) {
        var request = URLRequest(url: url)
        if let cookies {
            request.httpShouldHandleCookies = false
            request.setValue(cookies.map { "\($0.key)=\($0.value)" }.joined(separator: "; "), forHTTPHeaderField: "Cookie")
        }
        if let referer, !referer.isEmpty { request.setValue(referer, forHTTPHeaderField: "Referer") }
        if let accept { request.setValue(accept, forHTTPHeaderField: "Accept") }
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        RequestLog.shared.record(url)
        do {
            let (data, response) = try await session.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            return (String(decoding: data, as: UTF8.self), status, response.url ?? url)
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch let error as URLError {
            throw ProviderError.network(error.localizedDescription)
        }
    }

    /// Removes cookies for `host` (Settings → "Reset site cookies").
    static func clearCookies(for host: String) {
        let storage = HTTPCookieStorage.shared
        for cookie in storage.cookies ?? [] where host.hasSuffix(cookie.domain.trimmingCharacters(in: CharacterSet(charactersIn: "."))) {
            storage.deleteCookie(cookie)
        }
    }
}

/// The requests the scrapers make, when a test asks (off otherwise): how many a flow takes is
/// part of how fast it is.
nonisolated final class RequestLog: @unchecked Sendable {
    static let shared = RequestLog()
    /// Which flow a request belongs to (set with `RequestLog.$flow.withValue`), so a test counts
    /// its own requests and not those of tests running alongside.
    @TaskLocal static var flow: String?
    private let lock = NSLock()
    private var recording: String?
    private var urls: [URL] = []

    func record(_ url: URL) {
        let flow = Self.flow
        lock.withLock { if let recording, recording == flow { urls.append(url) } }
    }

    /// Starts a fresh log of `flow`'s requests.
    func start(_ flow: String) {
        lock.withLock {
            urls.removeAll()
            recording = flow
        }
    }

    /// The requests since `start()`, and stops recording.
    func stop() -> [URL] {
        lock.withLock {
            recording = nil
            defer { urls.removeAll() }
            return urls
        }
    }
}

/// The request every scraper makes (ani-cli's `*_curl`): Safari headers, Cloudflare and HTTP
/// status checks, and following a site that moved to another domain.
nonisolated enum ProviderHTTP {
    @concurrent
    static func fetch(_ url: URL, referer: String? = nil, headers: [String: String] = [:],
                      cookies: [String: String]? = nil) async throws -> (body: String, url: URL) {
        let (body, code, finalURL) = try await SafariHTTPClient.shared.fetch(url, referer: referer, headers: headers,
                                                                            cookies: cookies)
        if isCloudflareInterstitial(body) { throw ProviderError.cloudflare }
        guard (200..<300).contains(code) else { throw ProviderError.http(code) }
        SiteAddress.follow(from: url, to: finalURL)
        return (body, finalURL)
    }

    /// Cloudflare's "Just a moment…" page. Its title is in the first few KB, so a big page isn't
    /// searched end to end on every request.
    static func isCloudflareInterstitial(_ body: String) -> Bool {
        body.prefix(16_384).range(of: "<title>Just a moment", options: .caseInsensitive) != nil
    }
}
