import SwiftUI

// What the iPhone's player and the Mac's are both made of.

/// Sizes and spacing the player's controls share: those of Apple's own player on iOS 27, which
/// people's hands and eyes already know.
enum PlayerMetrics {
    /// From the edges of the screen.
    static let margin: CGFloat = 24
    /// Every button but the ones in the middle, and the time line.
    static let button: CGFloat = 44
    /// Between things that belong together.
    static let gap: CGFloat = 12
}

/// The whole screen, and how far in from its edges things go.
nonisolated struct ScreenFrame: Equatable, Sendable {
    var size = CGSize(width: 466, height: 678)
    var insets = EdgeInsets(top: 24, leading: 24, bottom: 40, trailing: 24)
    /// What the system keeps for itself along the edges.
    var safe = EdgeInsets()

    init() {}

    init(_ proxy: GeometryProxy) {
        safe = proxy.settledSafeArea
        let inside = proxy.settledSize
        size = CGSize(width: (inside.width + safe.leading + safe.trailing).settled, height: (inside.height + safe.top + safe.bottom).settled)
        insets = EdgeInsets(top: max(safe.top + 8, 24), leading: safe.leading > 0 ? safe.leading + 8 : 24,
                            bottom: safe.bottom > 0 ? safe.bottom + 6 : 24, trailing: safe.trailing > 0 ? safe.trailing + 8 : 24)
    }
}

/// A word on what just happened, or that it's playing at twice the speed.
struct PlayerMessages: View {
    let model: PlayerModel
    let top: CGFloat
    /// Under the buttons along the top.
    let isLowered: Bool

    var body: some View {
        VStack {
            if model.isFast {
                Label("2×", systemImage: "forward.fill").modifier(MessageStyle())
            } else if let toast = model.toast {
                Text(toast).modifier(MessageStyle())
            }
            Spacer(minLength: 0)
        }
        .padding(.top, top + (isLowered ? PlayerMetrics.button + PlayerMetrics.gap : 0))
        .padding(.horizontal, PlayerMetrics.margin)
        .allowsHitTesting(false)
        .animation(.smooth(duration: 0.3), value: model.toast)
        .animation(.smooth(duration: 0.2), value: model.isFast)
    }
}

struct MessageStyle: ViewModifier {
    func body(content: Content) -> some View {
        content
            .font(.subheadline.weight(.semibold))
            .multilineTextAlignment(.center)
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .glassEffect(in: .capsule)
            .transition(.opacity.combined(with: .scale(scale: 0.9)).combined(with: .offset(y: -8)))
    }
}

/// An icon the size of the player's buttons.
struct ToolLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        Label(configuration) // (both parts, so it keeps its name for VoiceOver)
            .labelStyle(.iconOnly)
            .font(.system(size: 18, weight: .medium))
            .foregroundStyle(.white)
            .frame(width: PlayerMetrics.button, height: PlayerMetrics.button)
            .contentShape(.rect)
    }
}

/// A button on glass it shares: only its icon gives under the finger.
struct ToolButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.86 : 1)
            .opacity(configuration.isPressed ? 0.6 : 1)
            .animation(.spring(duration: 0.25, bounce: 0.2), value: configuration.isPressed)
    }
}

/// A spinner in something's place, once it's clear there's a wait: a skip that lands at once
/// doesn't flash one.
struct WaitsVisibly: ViewModifier {
    let isWaiting: Bool
    @State private var shows = false

    func body(content: Content) -> some View {
        content
            .opacity(shows ? 0 : 1)
            .overlay { if shows { ProgressView().controlSize(.large).tint(.white).transition(.opacity) } }
            .animation(.easeInOut(duration: 0.2), value: shows)
            .task(id: isWaiting) {
                guard isWaiting else { return shows = false }
                try? await Task.sleep(for: .seconds(0.6))
                if !Task.isCancelled { shows = true }
            }
    }
}

struct SkipButton: View {
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(label, systemImage: "forward.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 18)
                .frame(height: PlayerMetrics.button)
                .contentShape(.capsule)
                .glassEffect(.regular.interactive(), in: .capsule)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("player.skip")
    }
}

/// It didn't play: why, and what to do about it.
struct PlayerErrorCard: View {
    let model: PlayerModel
    let error: ProviderError
    @State private var showsChallenge = false

    private var otherMode: AudioMode? {
        if case .noSources(let mode) = error { mode.toggled } else { nil }
    }

    var body: some View {
        VStack(spacing: 16) {
            VStack(spacing: 8) {
                Image(systemName: error == .cloudflare ? "checkmark.shield" : "exclamationmark.triangle")
                    .font(.system(size: 34, weight: .medium))
                    .foregroundStyle(.white.opacity(0.9))
                    .padding(.bottom, 4)
                Text(error == .cloudflare ? "One Quick Check" : "This Episode Didn’t Play")
                    .font(.headline)
                Text(error.localizedDescription)
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.7))
                    .multilineTextAlignment(.center)
            }
            VStack(spacing: 10) {
                if error == .cloudflare {
                    action("Verify", isMain: true) { showsChallenge = true }
                } else if let otherMode {
                    action("Watch the \(otherMode.label)", isMain: true) { model.switchMode(to: otherMode) }
                } else {
                    action("Try Again", isMain: true) { model.retry() }
                }
                Menu {
                    ForEach(model.sourceChoices.filter { $0 != model.currentSource }) { source in
                        Button(source.name) { model.switchSource(to: source) }
                    }
                } label: {
                    Text("Another Source").errorAction(isMain: false)
                }
                if error == .cloudflare || otherMode != nil { action("Try Again", isMain: false) { model.retry() } }
            }
        }
        .foregroundStyle(.white)
        .padding(24)
        .frame(maxWidth: 340)
        .glassEffect(in: .rect(cornerRadius: 32))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("player.error")
        .sheet(isPresented: $showsChallenge) {
            CloudflareChallengeView(source: model.currentSource, onSolved: {})
        }
        .task(id: error) {
            if error == .cloudflare, ChallengeThrottle.claim(model.currentSource) { showsChallenge = true }
        }
        .onChange(of: ChallengeCenter.shared.solved) { _, _ in model.retry() }
    }

    private func action(_ title: String, isMain: Bool, _ perform: @escaping () -> Void) -> some View {
        Button(action: perform) { Text(title).errorAction(isMain: isMain) }
            .buttonStyle(PressedStyle())
    }
}

extension View {
    func errorAction(isMain: Bool) -> some View {
        font(.body.weight(.semibold))
            .foregroundStyle(isMain ? .black : .white)
            .frame(maxWidth: .infinity)
            .frame(height: 48)
            .background(isMain ? AnyShapeStyle(.white) : AnyShapeStyle(.white.opacity(0.16)), in: .capsule)
            .contentShape(.capsule)
    }
}
