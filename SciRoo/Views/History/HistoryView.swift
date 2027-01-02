#if os(iOS)
import SwiftUI

/// What you've watched, most recent first, as stills with your progress on them: as large as still
/// has them all on the screen, and in book pose clear of the hinge.
struct HistoryView: View {
    /// On one of two pages (see `Spread`), with something else on the other.
    var isHalf = false
    @Environment(\.screenShape) private var shape
    @Environment(HistoryStore.self) private var history
    @State private var confirmClear = false
    @State private var geometry = FoldGeometry()

    var body: some View {
        content
            .toolbar {
                ToolbarOverflowMenu {
                    Button("Clear History", systemImage: "trash", role: .destructive) {
                        confirmClear = true
                    }
                    .disabled(history.entries.isEmpty)
                }
            }
            .confirmationDialog("Clear all watch history?", isPresented: $confirmClear, titleVisibility: .visible) {
                Button("Clear History", role: .destructive) { history.clear() }
            } message: {
                Text("Resume positions are removed too.")
            }
    }

    @ViewBuilder
    private var content: some View {
        if history.entries.isEmpty {
            ContentUnavailableView("Nothing Yet", systemImage: "clock.arrow.circlepath",
                                   description: Text("Shows you watch appear here, ready to pick up where you left off."))
        } else if shape.isSpread, !isHalf, history.recent.count < 8 {
            // a handful: the last one large on a page of its own, the rest on the other
            Spread {
                ScrollView {
                    LastWatched(entry: history.recent[0])
                        .padding(.leading, RowFit.margin)
                        .padding(.vertical, 8)
                }
                .scrollBounceBehavior(.basedOnSize)
            } trailing: {
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: RowFit.gap, alignment: .top), count: history.recent.count > 3 ? 2 : 1),
                              alignment: .leading, spacing: 18) {
                        ForEach(history.recent.dropFirst()) { card($0) }
                    }
                    .padding(.trailing, RowFit.margin)
                    .padding(.vertical, 8)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
        } else {
            let layout = isHalf
                ? FoldGridLayout(columns: Array(repeating: GridItem(.flexible(), spacing: RowFit.gap, alignment: .top), count: 2), leadingInset: RowFit.margin, trailingInset: 0)
                : FoldGridLayout.make(for: geometry, minCellWidth: geometry.foldMinX == nil ? cellWidth(for: history.recent.count) : 158, spacing: RowFit.gap, margin: RowFit.margin, maxColumns: 5)
            ScrollView {
                if isHalf {
                    PageHeading(title: "History")
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.leading, RowFit.margin)
                        .padding(.top, 4)
                }
                LazyVGrid(columns: layout.columns, alignment: .leading, spacing: 18) {
                    ForEach(history.recent) { card($0) }
                }
                .padding(.leading, layout.leadingInset)
                .padding(.trailing, layout.trailingInset)
                .padding(.vertical, 8)
            }
            .onGeometryChange(for: FoldGeometry.self) { FoldGeometry.read($0) } action: { geometry = $0 }
        }
    }

    private func card(_ entry: HistoryEntry) -> some View {
        NavigationLink(value: BrowseRoute.anime(entry.anime)) { ResumeCard(entry: entry) }
            .buttonStyle(PressedStyle())
            .contextMenu {
                OpenInNewWindowButton(anime: entry.anime)
                Button("Remove", systemImage: "minus.circle", role: .destructive) { history.remove(entry.anime) }
            }
    }

    /// The widest that has every one of `count` on the screen at once; for more than that, as many as fit.
    private func cellWidth(for count: Int) -> CGFloat {
        let room = geometry.contentWidth - RowFit.margin * 2
        for across in 1...5 {
            let cell = ((room - RowFit.gap * CGFloat(across - 1)) / CGFloat(across)).rounded(.down), rows = CGFloat((count + across - 1) / across)
            guard cell <= 420 else { continue }
            guard cell > 158 else { break }
            if rows * (cell * 9 / 16 + 44) + (rows - 1) * 18 + 16 <= geometry.height { return cell }
        }
        return 158
    }
}

/// The last show you watched, large: its next episode's still, what that's about, and Resume.
private struct LastWatched: View {
    let entry: HistoryEntry
    @Environment(HistoryStore.self) private var history
    @Environment(PlayerPresenter.self) private var presenter: PlayerPresenter?
    @Environment(QuickPlay.self) private var quickPlay: QuickPlay?
    @State private var guide: EpisodeGuide.Guide?

    var body: some View {
        let next = ResumeCard.next(of: entry, in: guide, history: history)
        VStack(alignment: .leading, spacing: 14) {
            NavigationLink(value: BrowseRoute.anime(entry.anime)) { ResumeCard(entry: entry, isLarge: true) }
                .buttonStyle(PressedStyle())
                .contextMenu {
                    OpenInNewWindowButton(anime: entry.anime)
                    Button("Remove", systemImage: "minus.circle", role: .destructive) { history.remove(entry.anime) }
                }
            if let overview = next.info?.overview {
                Text(overview).font(.callout).lineSpacing(2).foregroundStyle(.secondary).lineLimit(6).modifier(ComesIn())
            }
            HStack(spacing: 12) {
                if let presenter, let quickPlay {
                    Button { quickPlay.play(entry.anime, history: history, in: presenter) } label: {
                        HStack(spacing: 8) {
                            if quickPlay.opening == entry.anime.id { ProgressView().controlSize(.small).tint(.white) } else { Image(systemName: "play.fill") }
                            Text(next.progress?.isResumable == true ? "Resume" : "Play Episode \(next.number)")
                        }
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.glassProminent)
                    .accessibilityIdentifier("library.resume")
                }
                NavigationLink(value: BrowseRoute.anime(entry.anime)) { Text("All Episodes").font(.headline).lineLimit(1).minimumScaleFactor(0.7).frame(maxWidth: .infinity) }
                    .buttonStyle(.glass)
            }
            .controlSize(.large)
        }
        .task(id: entry.anime.id) {
            guard let id = entry.anime.malID ?? MALIDMemo.shared.malID(for: entry.anime.id) else { return }
            guide = await EpisodeGuide.guide(malID: id)
        }
    }
}
#endif
