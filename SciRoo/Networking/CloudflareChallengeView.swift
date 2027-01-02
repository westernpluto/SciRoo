import SwiftUI
import WebKit

/// When a source answers with a Cloudflare interstitial, the person can clear it here once.
/// The web view uses the scraper's exact user agent on the same device (same IP and TLS stack),
/// so the `cf_clearance` cookie it earns is valid for `SafariHTTPClient` too.
struct CloudflareChallengeView: View {
    let source: Source
    var onSolved: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var isLoading = true
    #if os(macOS)
    private static let press = "click"
    #else
    private static let press = "tap"
    #endif

    var body: some View {
        NavigationStack {
            ChallengeWebView(url: SiteAddress.current(for: source), isLoading: $isLoading) {
                onSolved()
                dismiss()
            }
            .ignoresSafeArea(edges: .bottom)
            .overlay(alignment: .top) {
                if isLoading {
                    ProgressView().padding().glassEffect()
                }
            }
            .safeAreaInset(edge: .bottom) {
                Text("\(source.name) asked to check this is a real browser. It usually clears by itself in a moment; if a box appears, \(Self.press) it.")
                    .font(.footnote)
                    .multilineTextAlignment(.center)
                    .padding(14)
                    .glassEffect(in: .rect(cornerRadius: 18))
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
            }
            .accessibilityIdentifier("cloudflare.challenge")
            .navigationTitle("Verify for \(source.name)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark", role: .cancel) { dismiss() }
                }
            }
        }
        #if os(macOS)
        .frame(width: 560, height: 620)
        #endif
    }
}

private struct ChallengeWebView {
    let url: URL
    @Binding var isLoading: Bool
    var onSolved: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    private func makeView(_ coordinator: Coordinator) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.customUserAgent = SafariHTTPClient.userAgent
        webView.navigationDelegate = coordinator
        webView.allowsBackForwardNavigationGestures = false
        webView.load(URLRequest(url: url))
        return webView
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        var parent: ChallengeWebView
        private var finished = false

        init(parent: ChallengeWebView) { self.parent = parent }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            parent.isLoading = true
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            parent.isLoading = false
            let title = webView.title ?? ""
            // The site may have moved (hianime.at → hianime.fm), so accept whatever host it
            // redirected to, as long as it's no longer a challenge page.
            guard !finished,
                  let pageURL = webView.url, let host = pageURL.host(),
                  !host.contains("cloudflare"),
                  !title.localizedCaseInsensitiveContains("just a moment"),
                  !title.localizedCaseInsensitiveContains("attention required")
            else { return }
            finished = true
            SiteAddress.follow(from: parent.url, to: pageURL)
            Task { @MainActor in
                let cookies = await webView.configuration.websiteDataStore.httpCookieStore.allCookies()
                for cookie in cookies { HTTPCookieStorage.shared.setCookie(cookie) }
                // every screen that failed behind the check retries, not just this one
                ChallengeCenter.shared.didSolve()
                self.parent.onSolved()
            }
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
            parent.isLoading = false
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
            parent.isLoading = false
        }
    }
}

#if os(macOS)
extension ChallengeWebView: NSViewRepresentable {
    func makeNSView(context: Context) -> WKWebView { makeView(context.coordinator) }
    func updateNSView(_ webView: WKWebView, context: Context) { context.coordinator.parent = self }
}
#else
extension ChallengeWebView: UIViewRepresentable {
    func makeUIView(context: Context) -> WKWebView { makeView(context.coordinator) }
    func updateUIView(_ webView: WKWebView, context: Context) { context.coordinator.parent = self }
}
#endif
