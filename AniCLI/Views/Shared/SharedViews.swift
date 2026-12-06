import SwiftUI

nonisolated enum LoadPhase: Equatable, Sendable {
    case idle, loading, loaded, failed(ProviderError)
}

extension ProviderError {
    init(_ error: any Error) {
        self = (error as? ProviderError) ?? .network(error.localizedDescription)
    }
}

/// Error state with a one-tap path through a Cloudflare interstitial.
struct ErrorStateView: View {
    let error: ProviderError
    var retry: () -> Void
    @State private var showChallenge = false

    var body: some View {
        ContentUnavailableView {
            Label(error == .cloudflare ? "Verification Needed" : "Something Went Wrong",
                  systemImage: error == .cloudflare ? "checkmark.shield" : "exclamationmark.triangle")
        } description: {
            Text(error.localizedDescription)
        } actions: {
            if error == .cloudflare {
                Button("Verify in Browser", systemImage: "checkmark.shield") { showChallenge = true }
                    .buttonStyle(.glassProminent)
            }
            Button("Try Again", systemImage: "arrow.clockwise", action: retry)
                .buttonStyle(.glass)
        }
        .sheet(isPresented: $showChallenge) {
            CloudflareChallengeView(onSolved: retry)
        }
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

/// Generated artwork (the scraper doesn't fetch posters): a stable gradient per show.
struct MonogramTile: View {
    let title: String
    var size: CGFloat = 44

    private var hue: Double {
        let hash = title.unicodeScalars.reduce(UInt32(5381)) { ($0 &* 33) &+ $1.value }
        return Double(hash % 360) / 360
    }

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
            .fill(LinearGradient(colors: [Color(hue: hue, saturation: 0.65, brightness: 0.85),
                                          Color(hue: (hue + 0.12).truncatingRemainder(dividingBy: 1), saturation: 0.75, brightness: 0.55)],
                                 startPoint: .topLeading, endPoint: .bottomTrailing))
            .overlay {
                Text(title.first.map { String($0).uppercased() } ?? "?")
                    .font(.system(size: size * 0.45, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
            }
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

struct AnimeRow: View {
    let anime: Anime
    var detail: String?

    var body: some View {
        HStack(spacing: 12) {
            MonogramTile(title: anime.title)
            VStack(alignment: .leading, spacing: 2) {
                Text(anime.title)
                    .font(.body.weight(.medium))
                    .lineLimit(2)
                if let detail {
                    Text(detail)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 2)
    }
}
