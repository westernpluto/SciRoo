import SwiftUI
import WebKit

/// When hianime answers with a Cloudflare interstitial, the person can clear it here once.
/// The web view uses the scraper's exact user agent on the same device (same IP and TLS stack),
/// so the `cf_clearance` cookie it earns is valid for `SafariHTTPClient` too.
struct CloudflareChallengeView: View {
    var onSolved: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var isLoading = true

    var body: some View {
        NavigationStack {
            ChallengeWebView(url: HiAnime.base, isLoading: $isLoading) {
                onSolved()
                dismiss()
            }
            .ignoresSafeArea(edges: .bottom)
            .overlay(alignment: .top) {
                if isLoading {
                    ProgressView().padding().glassEffect()
                }
            }
            .navigationTitle("Verify You’re Human")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark", role: .cancel) { dismiss() }
                }
            }
        }
    }
}

private struct ChallengeWebView: UIViewRepresentable {
    let url: URL
    @Binding var isLoading: Bool
    var onSolved: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.customUserAgent = HiAnime.userAgent
        webView.navigationDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = false
        webView.load(URLRequest(url: url))
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        context.coordinator.parent = self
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
            guard !finished,
                  !title.localizedCaseInsensitiveContains("just a moment"),
                  !title.localizedCaseInsensitiveContains("attention required"),
                  webView.url?.host()?.hasSuffix(HiAnime.base.host() ?? "") == true
            else { return }
            finished = true
            Task { @MainActor in
                let cookies = await webView.configuration.websiteDataStore.httpCookieStore.allCookies()
                for cookie in cookies { HTTPCookieStorage.shared.setCookie(cookie) }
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
