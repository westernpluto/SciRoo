import SwiftUI

/// Counts solved Cloudflare checks. A check blocks every request to its site (episodes, the home
/// page, listings, search), so every screen that failed behind one retries when one is solved.
@Observable
final class ChallengeCenter {
    static let shared = ChallengeCenter()
    private(set) var solved = 0
    func didSolve() { solved += 1 }
}

/// When a source answers with a Cloudflare check, the verification sheet opens by itself (the
/// check usually passes on its own in a second or two and the sheet closes), but not again for
/// a couple of minutes, so a check that doesn't clear can't keep popping up.
enum ChallengeThrottle {
    private static var lastShown: [Source: Date] = [:]

    static func claim(_ source: Source) -> Bool {
        if let last = lastShown[source], Date.now.timeIntervalSince(last) < 120 { return false }
        lastShown[source] = .now
        return true
    }
}

/// Error state with a path through a Cloudflare interstitial (opened automatically, see
/// `ChallengeThrottle`).
struct ErrorStateView: View {
    let error: ProviderError
    let source: Source
    var retry: () -> Void
    @State private var showChallenge = false

    var body: some View {
        ContentUnavailableView {
            Label(error == .cloudflare ? "Verification Needed" : "Something Went Wrong",
                  systemImage: error == .cloudflare ? "checkmark.shield" : "exclamationmark.triangle")
        } description: {
            Text("\(source.name): \(error.localizedDescription)")
        } actions: {
            if error == .cloudflare {
                Button("Verify in Browser", systemImage: "checkmark.shield") { showChallenge = true }
                    .buttonStyle(.glassProminent)
            }
            Button("Try Again", systemImage: "arrow.clockwise", action: retry)
                .buttonStyle(.glass)
        }
        .accessibilityIdentifier("error.state")
        .sheet(isPresented: $showChallenge) {
            CloudflareChallengeView(source: source, onSolved: {})
        }
        .task(id: error) {
            if error == .cloudflare, ChallengeThrottle.claim(source) { showChallenge = true }
        }
        .onChange(of: ChallengeCenter.shared.solved) { _, _ in retry() }
    }
}

/// One source's failure inside a list that also shows other sources' results.
struct SourceErrorRow: View {
    let source: Source
    let error: ProviderError
    /// Open Cloudflare's check by itself (once in a while). Off while other sources' results
    /// are showing: a sheet over results you can already use is an interruption, and the row
    /// offers Verify.
    var opensCheck = true
    var retry: () -> Void
    @State private var showChallenge = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(error == .cloudflare ? "\(source.name) wants a quick check" : "\(source.name) didn’t answer",
                  systemImage: error == .cloudflare ? "checkmark.shield" : "exclamationmark.triangle")
                .font(.subheadline.weight(.semibold))
            Text(error.localizedDescription)
                .font(.footnote)
                .foregroundStyle(.secondary)
            HStack {
                if error == .cloudflare {
                    Button("Verify", systemImage: "checkmark.shield") { showChallenge = true }
                        .buttonStyle(.glassProminent)
                }
                Button("Retry", systemImage: "arrow.clockwise", action: retry)
                    .buttonStyle(.glass)
            }
            .controlSize(.small)
        }
        .padding(.vertical, 4)
        .sheet(isPresented: $showChallenge) {
            CloudflareChallengeView(source: source, onSolved: {})
        }
        .task(id: error) {
            if opensCheck, error == .cloudflare, ChallengeThrottle.claim(source) { showChallenge = true }
        }
        .onChange(of: ChallengeCenter.shared.solved) { _, _ in retry() }
    }
}

/// Only shown when the system can open another window (the inner display of iPhone Duo,
/// not the outer one), as the iPhone Duo multitasking guidance asks.
struct OpenInNewWindowButton: View {
    let anime: Anime
    @Environment(\.supportsMultipleWindows) private var supportsMultipleWindows
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        if supportsMultipleWindows {
            Button("Open in New Window", systemImage: "rectangle.split.2x1") {
                openWindow(id: "anime", value: anime)
            }
        }
    }
}

/// Cards, rows and chips, all over the app: they give a little under the finger.
struct PressedStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .opacity(configuration.isPressed ? 0.75 : 1)
            .animation(.spring(duration: 0.25, bounce: 0.1), value: configuration.isPressed)
    }
}

/// How far you got, along the foot of a picture.
struct ProgressLine: View {
    let fraction: Double

    var body: some View {
        GeometryReader { proxy in
            Capsule().fill(.white.opacity(0.35))
                .overlay(alignment: .leading) {
                    Capsule().fill(.tint).frame(width: max(proxy.size.width * min(fraction, 1), 4))
                }
        }
        .frame(height: 4)
        .shadow(color: .black.opacity(0.35), radius: 3)
        .accessibilityHidden(true)
    }
}

/// Measurements to keep in state. The same layout can measure 62 points one time and
/// 61.999999999999886 the next (the sides of a turned iPhone): kept as they come, each is news, the
/// view lays itself out again, and so on for ever. To the hundredth, they're the same.
nonisolated extension CGFloat {
    var settled: CGFloat { (self * 100).rounded() / 100 }
}

nonisolated extension GeometryProxy {
    var settledSize: CGSize { CGSize(width: size.width.settled, height: size.height.settled) }
    var settledSafeArea: EdgeInsets { safeAreaInsets.settled }
}

nonisolated extension EdgeInsets {
    var settled: EdgeInsets { EdgeInsets(top: top.settled, leading: leading.settled, bottom: bottom.settled, trailing: trailing.settled) }
}
