import SwiftUI

nonisolated enum LoadPhase: Equatable, Sendable {
    case idle, loading, loaded, failed(ProviderError)
}

nonisolated extension ProviderError {
    init(_ error: any Error) {
        self = (error as? ProviderError) ?? .network(error.localizedDescription)
    }
}

/// Error state with a one-tap path through a Cloudflare interstitial.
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
        .sheet(isPresented: $showChallenge) {
            CloudflareChallengeView(source: source, onSolved: retry)
        }
    }
}

/// One source's failure inside a list that also shows other sources' results.
struct SourceErrorRow: View {
    let source: Source
    let error: ProviderError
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
            CloudflareChallengeView(source: source, onSolved: retry)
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

struct AnimeRow: View {
    let anime: Anime
    var detail: String?

    var body: some View {
        HStack(spacing: 12) {
            PosterImage(anime: anime, cornerRadius: 8)
                .frame(width: 44, height: 62)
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
