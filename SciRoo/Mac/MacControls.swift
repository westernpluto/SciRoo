#if os(macOS)
import SwiftUI

/// The page in front can be asked for again: View → Reload (see `SciRooCommands`).
struct Reloads: ViewModifier {
    let action: @MainActor () async -> Void

    func body(content: Content) -> some View {
        content.focusedSceneValue(\.reload, MenuAction { Task { await action() } })
    }
}

/// A row that scrolls sideways, with an arrow at each end that has more beyond it while the
/// pointer's over the row: each click moves on by what's in view.
struct RowArrows: ViewModifier {
    @State private var position = ScrollPosition(edge: .leading)
    @State private var place = Place()
    @State private var isUnder = false

    nonisolated private struct Place: Equatable, Sendable {
        var offset: CGFloat = 0
        var page: CGFloat = 0
        var end: CGFloat = 0
    }

    func body(content: Content) -> some View {
        content
            .scrollPosition($position)
            .onScrollGeometryChange(for: Place.self) { geometry in
                let inset = geometry.contentInsets
                return Place(offset: (geometry.contentOffset.x + inset.leading).settled, page: geometry.containerSize.width.settled,
                             end: max(geometry.contentSize.width + inset.leading + inset.trailing - geometry.containerSize.width, 0).settled)
            } action: { place = $1 }
            .overlay(alignment: .leading) { arrow("chevron.left", "Scroll Back", isThere: place.offset > 4) { go(-1) } }
            .overlay(alignment: .trailing) { arrow("chevron.right", "Scroll Forward", isThere: place.offset < place.end - 4) { go(1) } }
            .onPointer { isUnder = $0 }
    }

    private func go(_ way: CGFloat) {
        withAnimation(.smooth(duration: 0.45)) {
            position.scrollTo(x: min(max(place.offset + way * place.page * 0.8, 0), place.end))
        }
    }

    private func arrow(_ symbol: String, _ name: String, isThere: Bool, _ action: @escaping () -> Void) -> some View {
        let isShown = isThere && isUnder
        return EdgeArrow(symbol: symbol, name: name, action: action)
            .padding(.horizontal, 12)
            .opacity(isShown ? 1 : 0)
            .allowsHitTesting(isShown)
            .animation(.easeOut(duration: 0.15), value: isShown)
    }
}

/// A round button at the edge of something that goes on beyond it.
struct EdgeArrow: View {
    let symbol: String
    let name: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .bold))
                .frame(width: 38, height: 38)
                .contentShape(.circle)
                .glassEffect(.regular.interactive(), in: .circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
    }
}
#endif
