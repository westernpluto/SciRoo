import AVKit
import SwiftUI

/// The next episode, over the ending or the last seconds of this one: play it now, or close the
/// card and stay for the credits.
struct UpNextCard: View {
    let model: PlayerModel
    let episode: Episode

    var body: some View {
        HStack(spacing: 4) {
            Button { model.next() } label: {
                HStack(spacing: 12) {
                    EpisodeStill(episode: episode, fallback: model.anime.poster)
                        .frame(width: 107, height: 60)
                        .overlay { Color.black.opacity(0.2) }
                        .overlay {
                            Image(systemName: "play.fill")
                                .font(.system(size: 20, weight: .semibold))
                                .shadow(color: .black.opacity(0.5), radius: 5)
                        }
                        .clipShape(.rect(cornerRadius: 12))
                    VStack(alignment: .leading, spacing: 2) {
                        UpNextHeading(model: model)
                        Text(episode.title ?? "Episode \(episode.number)")
                            .font(.subheadline.weight(.semibold))
                        if episode.title != nil {
                            Text("Episode \(episode.number)").font(.caption).foregroundStyle(.white.opacity(0.7))
                        }
                    }
                    .lineLimit(1)
                    .frame(width: 150, alignment: .leading)
                }
                .contentShape(.rect)
            }
            .buttonStyle(PressedStyle())
            .accessibilityLabel("Play episode \(episode.number)")
            .accessibilityIdentifier("player.upnext")

            Button { model.dismissUpNext() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.white.opacity(0.7))
                    .frame(width: 32, height: 60)
                    .contentShape(.rect)
            }
            .buttonStyle(ToolButtonStyle())
            .accessibilityLabel("Stay on this episode")
        }
        .foregroundStyle(.white)
        .padding(8)
        .glassEffect(in: .rect(cornerRadius: 20))
    }
}

/// (the only part of the card that changes as the seconds go)
private struct UpNextHeading: View {
    let model: PlayerModel

    var body: some View {
        let seconds = model.upNextCountdown
        Text(seconds.map { $0 < 60 ? "Next in \($0)" : "Next in \(TimeFormat.string(Double($0)))" } ?? "Up Next")
            .font(.caption.weight(.semibold).monospacedDigit())
            .foregroundStyle(.white.opacity(0.7))
            .contentTransition(.numericText(countsDown: true))
            .animation(.snappy, value: seconds)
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
                .frame(width: 124, height: 70)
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
        .padding(8)
        .background(isCurrent ? AnyShapeStyle(.white.opacity(0.1)) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 16))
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
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(model.episodes.enumerated()), id: \.element.listID) { offset, episode in
                            Button {
                                if offset != model.index { model.play(at: offset) }
                                dismiss()
                            } label: {
                                PlayerEpisodeRow(model: model, episode: episode, isCurrent: offset == model.index)
                            }
                            .buttonStyle(PressedStyle())
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                }
                .onAppear { reader.scrollTo(model.episode.listID, anchor: .center) }
            }
            .navigationTitle("Episodes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") { dismiss() }
                }
            }
        }
        .toolbarVerticalBehavior(.disabled)
        .presentationDetents([.medium, .large])
        .preferredColorScheme(.dark)
    }
}

/// How far taps on one side of the picture have skipped, while they go on.
struct SeekBurst: Equatable {
    var isForward: Bool
    var seconds: Int
}

/// Over the side tapped: a soft shade from that edge, arrows, and the seconds adding up.
struct SeekBurstView: View {
    let burst: SeekBurst
    let width: CGFloat

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: burst.isForward ? "forward.fill" : "backward.fill")
                .font(.system(size: 26, weight: .semibold))
                .symbolEffect(.bounce, options: .speed(1.6), value: burst.seconds)
            Text("\(burst.seconds) seconds")
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .contentTransition(.numericText())
        }
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.5), radius: 6)
        .frame(width: width)
        .frame(maxHeight: .infinity)
        .background {
            // the edge of a big circle, as a ripple from the side would be
            Ellipse()
                .fill(.black.opacity(0.34)) // (dark: the words are white, and so is many a scene)
                .frame(width: width * 2)
                .scaleEffect(y: 1.35)
                .offset(x: burst.isForward ? width / 2 : -width / 2)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
