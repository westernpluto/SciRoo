#if os(macOS)
import SwiftUI

/// Home: what's trending, one show at a time across the whole top of the window; what you were
/// watching, to go on with at a click; then rows to look through.
struct MacHomePage: View {
    @Environment(BrowseStore.self) private var store
    @Environment(HistoryStore.self) private var history
    @State private var viewport = CGSize(width: 1020, height: 800)
    @State private var bar: CGFloat = 52
    @State private var isPastHero = false

    private var heroHeight: CGFloat { min(max(viewport.height * 0.64, 430), 700) }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 36) {
                if let home = store.home {
                    if !home.spotlight.isEmpty {
                        MacHero(items: once(home.spotlight), height: heroHeight, bar: bar, isRoomy: viewport.width > 980)
                    }
                    if !continuing.isEmpty {
                        MacSection(title: "Continue Watching") {
                            MacRow { ForEach(continuing.prefix(16)) { MacResumeCard(entry: $0, width: 256) } }
                        }
                    }
                    ForEach(home.sections) { section in
                        MacSection(title: section.title, destination: section.category.map(BrowseRoute.category)) {
                            MacRow(spacing: section.isRanked ? 26 : MacMetrics.gap) {
                                ForEach(Array(folded(section.items).enumerated()), id: \.element.id) { index, item in
                                    if section.isRanked { MacRankedPoster(rank: index + 1, item: item) } else { MacPoster(item, width: 158) }
                                }
                            }
                        }
                    }
                } else if case .failed(let error) = store.phase {
                    ListErrorView(error: error) { Task { await store.loadHome(force: true) } }
                        .frame(maxWidth: .infinity, minHeight: viewport.height - bar)
                } else {
                    ProgressView().frame(maxWidth: .infinity, minHeight: viewport.height - bar)
                }
            }
            .padding(.bottom, 36)
        }
        .scrollEdgeEffectHidden(!isPastHero, for: .top)
        .onScrollGeometryChange(for: Bool.self) { [height = heroHeight] in $0.contentOffset.y + $0.contentInsets.top > height * 0.3 } action: { isPastHero = $1 }
        .onGeometryChange(for: CGSize.self) { $0.settledSize } action: { viewport = $0 }
        .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.top.settled } action: { bar = $0 }
        .navigationTitle("Home")
        .toolbar(removing: .title)
        .toolbarBackgroundVisibility(isPastHero ? .automatic : .hidden, for: .windowToolbar)
        .macBar()
        .reloads { await store.loadHome(force: true) }
        .task { await store.loadHome() }
    }

    /// Each series once (see `SeriesFolding`), opening the season you've been watching of it, if any.
    private func folded(_ items: [BrowseItem]) -> [BrowseItem] {
        let art = SeriesPosterStore.shared
        let watched = Dictionary(history.entries.map { (art.seriesKey(for: $0.anime), $0.anime) }, uniquingKeysWith: { first, _ in first })
        return SeriesFolding.fold(items, series: art.seriesKey(for:)) { key, anime in watched[key] ?? anime }
    }

    private func once(_ items: [SpotlightItem]) -> [SpotlightItem] {
        var seen = Set<String>()
        return items.filter { seen.insert(SeriesPosterStore.shared.seriesKey(for: $0.item.anime)).inserted }
    }

    private var continuing: [HistoryEntry] {
        let art = SeriesPosterStore.shared
        var seen = Set<String>()
        return history.recent.filter { seen.insert(art.seriesKey(for: $0.anime)).inserted }
    }
}

/// The show that's trending across the top of the window: its art, its logo, what it's about, Play,
/// and the others to pick from. It moves on by itself while nobody's pointing at it.
private struct MacHero: View {
    let items: [SpotlightItem]
    let height: CGFloat
    /// The window's bar, which the art goes up behind.
    let bar: CGFloat
    /// Room for the others beside the words.
    let isRoomy: Bool
    @State private var index = 0
    @State private var isHeld = false
    @Environment(QuickPlay.self) private var quickPlay
    @Environment(HistoryStore.self) private var history
    @Environment(PlayerPresenter.self) private var presenter
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.controlActiveState) private var activity

    var body: some View {
        let item = items[min(index, items.count - 1)], anime = item.item.anime
        ZStack(alignment: .bottomLeading) {
            Color.black
            ZStack {
                HeroPicture(item: item).id(item.id).transition(.opacity)
            }
            .animation(.easeInOut(duration: 0.7), value: item.id)
            ArtScrim()
            HStack(alignment: .bottom, spacing: 24) {
                words(item, anime)
                    .id(item.id)
                    .transition(.opacity)
                Spacer(minLength: 0)
                if isRoomy { thumbnails }
            }
            .animation(.easeInOut(duration: 0.35), value: item.id)
            .padding(.horizontal, MacMetrics.margin)
            .padding(.bottom, 30)
        }
        .frame(height: height)
        .frame(maxWidth: .infinity)
        .clipped()
        .backgroundExtensionEffect()
        .padding(.top, -bar)
        .onPointer { isHeld = $0 }
        .task(id: "\(index)|\(isHeld)|\(activity == .inactive)|\(presenter.request == nil)") {
            guard items.count > 1, !isHeld, !reduceMotion, activity != .inactive, presenter.request == nil else { return }
            try? await Task.sleep(for: .seconds(9))
            if !Task.isCancelled { index = (index + 1) % items.count }
        }
        .task(id: items.map(\.id)) { for item in items { SeriesPosterStore.shared.request(item.item.anime) } }
    }

    private func words(_ item: SpotlightItem, _ anime: Anime) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            ShowLogo(url: SeriesPosterStore.shared.logo(for: anime), title: SeriesFolding.seriesTitle(anime.title))
            Text((["#\(index + 1) Trending"] + [item.item.caption, item.aired].compactMap { $0 }.filter { !$0.isEmpty }).joined(separator: "  ·  "))
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white.opacity(0.85))
            if let synopsis = item.synopsis {
                Text(synopsis)
                    .font(.system(size: 13.5))
                    .lineSpacing(2)
                    .foregroundStyle(.white.opacity(0.82))
                    .lineLimit(3)
                    .frame(maxWidth: 480, alignment: .leading)
            }
            HStack(spacing: 10) {
                Button { quickPlay.play(anime, history: history, in: presenter) } label: {
                    HStack(spacing: 7) {
                        if quickPlay.opening == anime.id { ProgressView().controlSize(.mini).environment(\.colorScheme, .light) } else { Image(systemName: "play.fill") }
                        Text(history.entry(for: anime) == nil ? "Play" : "Resume")
                    }
                    .frame(minWidth: 74)
                }
                .buttonStyle(ArtButtonStyle(isMain: true))
                NavigationLink(value: BrowseRoute.anime(anime)) { Text("Details") }
                    .buttonStyle(ArtButtonStyle())
            }
            .padding(.top, 4)
        }
        .shadow(color: .black.opacity(0.3), radius: 8)
    }

    /// All of them, small: the one that's showing ringed.
    private var thumbnails: some View {
        HStack(spacing: 10) {
            ForEach(Array(items.enumerated()), id: \.element.id) { offset, item in
                let isCurrent = offset == index, store = SeriesPosterStore.shared
                Button { index = offset } label: {
                    RemoteImage(url: (store.fanart(for: item.item.anime) ?? item.banner).map(SeriesPosters.thumbnail)) { Color.white.opacity(0.1) } failure: { Color.white.opacity(0.1) }
                        .frame(width: 84, height: 48)
                        .clipShape(.rect(cornerRadius: 8, style: .continuous))
                        .overlay { RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(.white.opacity(isCurrent ? 1 : 0.18), lineWidth: isCurrent ? 2 : 1) }
                        .opacity(isCurrent ? 1 : 0.65)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .help(SeriesFolding.seriesTitle(item.item.anime.title))
                .accessibilityLabel(SeriesFolding.seriesTitle(item.item.anime.title))
            }
        }
        .animation(.easeOut(duration: 0.2), value: index)
        .layoutPriority(-1)
    }
}

private struct HeroPicture: View {
    let item: SpotlightItem

    var body: some View {
        let store = SeriesPosterStore.shared, anime = item.item.anime
        let art = store.fanart(for: anime) ?? (store.isWaiting(for: anime) ? nil : item.banner ?? anime.poster)
        Color.clear.overlay(alignment: .top) {
            RemoteImage(url: art) { Color.clear } failure: { Color.clear }
        }
        .clipped()
    }
}

/// One of the Top 10: its number, as tall as it is, behind its edge.
private struct MacRankedPoster: View {
    let rank: Int
    let item: BrowseItem

    var body: some View {
        HStack(alignment: .top, spacing: rank > 9 ? -16 : -6) {
            Text("\(rank)")
                .font(.system(size: 150, weight: .black, design: .rounded))
                .kerning(-10)
                .foregroundStyle(.primary.opacity(0.17))
                .fixedSize()
                .frame(height: 237, alignment: .bottom)
                .offset(y: 26)
                .accessibilityHidden(true)
            MacPoster(item, showsCaption: false, width: 158)
        }
    }
}
#endif
