import AVKit
import SwiftUI

/// The next episode, over the ending or the last seconds of this one: play it now, or close the
/// card and stay for the credits.
struct UpNextCard: View {
    let model: PlayerModel
    let episode: Episode
    /// Without the still.
    var isSmall = false

    private var heading: String {
        guard let seconds = model.upNextCountdown else { return "Up Next" }
        return seconds < 60 ? "Up Next in \(seconds)" : "Up Next in \(TimeFormat.string(Double(seconds)))"
    }

    var body: some View {
        HStack(spacing: 12) {
            Button { model.next() } label: {
                HStack(spacing: 12) {
                    if isSmall {
                        Image(systemName: "play.fill").font(.title3).padding(.leading, 8)
                    } else {
                        EpisodeStill(episode: episode, fallback: model.anime.poster)
                            .frame(width: 104, height: 58)
                            .overlay {
                                Image(systemName: "play.fill")
                                    .font(.title3)
                                    .shadow(color: .black.opacity(0.6), radius: 4)
                            }
                            .clipShape(.rect(cornerRadius: 10))
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(heading)
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(.white.opacity(0.8))
                            .contentTransition(.numericText(countsDown: true))
                        Text("Episode \(episode.number)")
                            .font(.subheadline.weight(.semibold))
                        if let title = episode.title {
                            Text(title).font(.caption).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
                        }
                    }
                    .frame(maxWidth: isSmall ? 118 : 170, alignment: .leading)
                    .fixedSize(horizontal: true, vertical: false)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Play episode \(episode.number)")
            .accessibilityIdentifier("player.upnext")

            Button { model.dismissUpNext() } label: {
                Image(systemName: "xmark")
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 32, height: 44)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Stay on this episode")
        }
        .padding(8)
        .glassEffect(in: .rect(cornerRadius: 18))
    }
}

/// An episode's still, or its show's art, or a plain tile.
struct EpisodeStill: View {
    let episode: Episode
    var fallback: URL?

    var body: some View {
        RemoteImage(url: episode.thumbnail ?? fallback) {
            Rectangle().fill(.fill.tertiary)
        } failure: {
            Rectangle().fill(.fill.tertiary)
                .overlay { Text(episode.number).font(.headline.monospacedDigit()).foregroundStyle(.secondary) }
        }
        .clipped()
    }
}

/// An episode in the player's lists: its still, number and title, and how far you got.
struct PlayerEpisodeRow: View {
    let model: PlayerModel
    let episode: Episode
    let isCurrent: Bool
    @Environment(HistoryStore.self) private var history

    var body: some View {
        let progress = history.progress(for: model.anime, episode: episode)
        HStack(spacing: 12) {
            MarkedStill(model: model, episode: episode, isCurrent: isCurrent, progress: progress)
                .frame(width: 112, height: 63)
                .clipShape(.rect(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 2) {
                Text("Episode \(episode.number)")
                    .font(.subheadline.weight(isCurrent ? .semibold : .medium))
                    .foregroundStyle(isCurrent ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                    .monospacedDigit()
                if let title = episode.title {
                    Text(title).font(.footnote).foregroundStyle(.secondary).lineLimit(2)
                }
                if let progress, !progress.isFinished, progress.fraction > 0.02 {
                    Text("\(TimeFormat.string(max(progress.duration - progress.position, 0))) left")
                        .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                } else if progress?.isFinished == true {
                    HStack(spacing: 4) {
                        Image(systemName: "checkmark")
                        Text("Watched")
                    }
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }
}

/// The same as a card, for a row of them.
struct PlayerEpisodeCard: View {
    let model: PlayerModel
    let episode: Episode
    let isCurrent: Bool
    @Environment(HistoryStore.self) private var history

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            MarkedStill(model: model, episode: episode, isCurrent: isCurrent,
                        progress: history.progress(for: model.anime, episode: episode))
                .frame(width: 152, height: 85)
                .clipShape(.rect(cornerRadius: 10))
            Text("Episode \(episode.number)")
                .font(.subheadline.weight(isCurrent ? .semibold : .medium))
                .foregroundStyle(isCurrent ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                .monospacedDigit()
            Text(episode.title ?? " ").font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(width: 152)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }
}

/// An episode's still with how far you got along its foot, and a mark on the one that's playing.
private struct MarkedStill: View {
    let model: PlayerModel
    let episode: Episode
    let isCurrent: Bool
    let progress: EpisodeProgress?

    var body: some View {
        EpisodeStill(episode: episode, fallback: model.anime.poster)
            .overlay {
                if isCurrent {
                    Color.black.opacity(0.45)
                    Image(systemName: "waveform")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(.white)
                        .symbolEffect(.variableColor.iterative, isActive: model.isPlaying)
                }
            }
            .overlay(alignment: .bottomLeading) {
                if let progress, progress.fraction > 0.02 {
                    GeometryReader { proxy in
                        Rectangle().fill(.tint)
                            .frame(width: proxy.size.width * (progress.isFinished ? 1 : progress.fraction), height: 3)
                            .frame(maxHeight: .infinity, alignment: .bottom)
                    }
                }
            }
    }
}

/// Every episode, over the player.
struct PlayerEpisodesSheet: View {
    let model: PlayerModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(Array(model.episodes.enumerated()), id: \.element.listID) { offset, episode in
                            Button {
                                if offset != model.index { model.play(at: offset) }
                                dismiss()
                            } label: {
                                PlayerEpisodeRow(model: model, episode: episode, isCurrent: offset == model.index)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 8)
                }
                .onAppear { reader.scrollTo(model.episode.listID, anchor: .center) }
            }
            .navigationTitle("Episodes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
        .preferredColorScheme(.dark)
    }
}

/// How far taps on one side of the picture have skipped, while they go on.
struct SeekBurst: Equatable {
    var isForward: Bool
    var seconds: Int
}

struct SeekBurstView: View {
    let burst: SeekBurst

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: burst.isForward ? "forward.fill" : "backward.fill")
                .font(.title2)
                .symbolEffect(.bounce, value: burst.seconds)
            Text("\(burst.isForward ? "+" : "−")\(burst.seconds) s")
                .font(.headline.monospacedDigit())
                .contentTransition(.numericText())
        }
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.5), radius: 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            RadialGradient(colors: [.white.opacity(0.22), .clear], center: burst.isForward ? .trailing : .leading,
                           startRadius: 0, endRadius: 260)
        }
        .containerRelativeFrame(.horizontal) { width, _ in width * 0.4 }
        .frame(maxWidth: .infinity, alignment: burst.isForward ? .trailing : .leading)
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// iOS's own AirPlay picker, in the player's button shape.
struct AirPlayButton: View {
    var body: some View {
        RoutePicker()
            .frame(width: 24, height: 24)
            .padding(10)
            .glassEffect(.regular.interactive(), in: .circle)
            .accessibilityLabel("AirPlay")
    }

    private struct RoutePicker: UIViewRepresentable {
        func makeUIView(context: Context) -> AVRoutePickerView {
            let view = AVRoutePickerView()
            view.prioritizesVideoDevices = true
            view.tintColor = .white
            view.activeTintColor = .tintColor
            return view
        }

        func updateUIView(_ view: AVRoutePickerView, context: Context) {}
    }
}

/// Playback speed, from 0.5× to 2×.
struct SpeedPicker: View {
    let model: PlayerModel

    static func label(_ speed: Float) -> String { "\(Double(speed).formatted(.number.precision(.fractionLength(0...2))))×" }

    var body: some View {
        Picker("Speed", systemImage: "gauge.with.dots.needle.67percent",
               selection: Binding(get: { model.speed }, set: { model.setSpeed($0) })) {
            ForEach(PlayerModel.speeds, id: \.self) { Text(Self.label($0)).tag($0) }
        }
    }
}

struct SleepTimerPicker: View {
    let model: PlayerModel

    var body: some View {
        Picker("Sleep Timer", systemImage: "moon.zzz", selection: Binding(get: { model.sleep }, set: { model.setSleep($0) })) {
            Text("Off").tag(PlayerModel.SleepTimer.off)
            ForEach([15, 30, 45, 60], id: \.self) { Text("\($0) Minutes").tag(PlayerModel.SleepTimer.minutes($0)) }
            Text("End of Episode").tag(PlayerModel.SleepTimer.endOfEpisode)
        }
    }
}
