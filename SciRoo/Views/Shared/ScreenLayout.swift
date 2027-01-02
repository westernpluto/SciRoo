import SwiftUI

// How the screen lies, and the two ways a page fills it: one page, or on iPhone Duo's inner display
// two that face each other at the hinge.

/// What a page needs to know of the screen it's on.
nonisolated struct ScreenShape: Equatable, Sendable {
    /// The unfolded inner display (and anything that size): more columns, words beside pictures.
    var isWide = false
    /// The system has its buttons down the side (iPhone Duo, closed or open on its side): a bar along
    /// the top would hold nothing but the page's title, so pages do without and start at the top.
    var hasSideBar = false
    /// Room for two pages side by side (see `Spread`).
    var isSpread = false

    /// `size`: all of the screen, edges and all. `side`: the wider of the edges kept at the sides
    /// (the clock and the tabs take 84 points there; a turned iPhone's camera no more than 62).
    static func of(size: CGSize, side: CGFloat) -> ScreenShape {
        ScreenShape(isWide: size.width - side >= 560, hasSideBar: side >= 76, isSpread: size.width >= 800 && size.height >= 560)
    }

    /// As one number, to keep between launches.
    var saved: Int { (isWide ? 1 : 0) + (hasSideBar ? 2 : 0) + (isSpread ? 4 : 0) }

    init(isWide: Bool = false, hasSideBar: Bool = false, isSpread: Bool = false) {
        self.isWide = isWide
        self.hasSideBar = hasSideBar
        self.isSpread = isSpread
    }

    init(saved: Int) { self.init(isWide: saved & 1 != 0, hasSideBar: saved & 2 != 0, isSpread: saved & 4 != 0) }

    #if os(macOS)
    static let standard = ScreenShape(isWide: true) // (its windows are never as narrow as a phone)
    #else
    static let standard = ScreenShape()
    #endif
}

extension EnvironmentValues {
    @Entry var screenShape = ScreenShape.standard

    var isWideLayout: Bool {
        get { screenShape.isWide }
        set { screenShape.isWide = newValue }
    }
}

extension View {
    /// Measures the screen and tells everything inside how it lies.
    func measuresScreen() -> some View {
        #if os(macOS)
        self
        #else
        modifier(ScreenReader())
        #endif
    }

    /// The page's name: in the bar along the top, and where that would hold nothing else, only for
    /// VoiceOver and Back (the page says what it is itself, see `PageHeading`).
    func pageTitle(_ title: String, isLarge: Bool = false) -> some View {
        modifier(PageTitle(title: title, isLarge: isLarge))
    }
}

#if os(iOS)
private struct ScreenReader: ViewModifier {
    /// The last one measured, at the last launch for the first: pages start out right, rather than for a
    /// narrow phone and then all over again.
    private static var last = ScreenShape(saved: UserDefaults.standard.integer(forKey: key)) {
        didSet { if last != oldValue { UserDefaults.standard.set(last.saved, forKey: key) } }
    }
    private static let key = "screenShape"
    @State private var shape = ScreenReader.last

    func body(content: Content) -> some View {
        content
            .environment(\.screenShape, shape)
            .onGeometryChange(for: ScreenShape.self) { proxy in
                let safe = proxy.safeAreaInsets, inside = proxy.size
                return .of(size: CGSize(width: inside.width + safe.leading + safe.trailing, height: inside.height + safe.top + safe.bottom),
                           side: max(safe.leading, safe.trailing))
            } action: { measured in
                shape = measured
                Self.last = measured
            }
    }
}
#endif

private struct PageTitle: ViewModifier {
    let title: String
    let isLarge: Bool
    @Environment(\.screenShape) private var shape

    func body(content: Content) -> some View {
        content
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(isLarge && !shape.hasSideBar ? .large : .inline)
            .toolbar(removing: shape.hasSideBar ? .title : nil)
    }
}

/// A page's name, or one of its two pages', at the top of it.
struct PageHeading: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.title.bold())
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .accessibilityAddTraits(.isHeader)
    }
}

// MARK: - Cards along a row

/// Sizes cards so that a whole number of them fills the page from margin to margin, with the next
/// one under the system's buttons at the side: none cut off by the edge of the screen.
nonisolated enum RowFit {
    static let margin: CGFloat = 20
    static let gap: CGFloat = 14

    /// `ideal`: about how wide; `least`: this many at least.
    static func width(in page: CGFloat, ideal: CGFloat, least: Int = 1) -> CGFloat {
        guard page > 0 else { return ideal }
        let room = page - margin * 2, count = CGFloat(max(Int(((room + gap) / (ideal + gap)).rounded()), least))
        return ((room - gap * (count - 1)) / count).rounded(.down)
    }
}

// MARK: - Two pages

/// Two pages facing each other, each scrolling by itself, with iPhone Duo's hinge between them:
/// folding the phone moves nothing. Without a hinge they share the width evenly. It takes all the
/// room it's offered, and works the pages out from that (measured from itself, it shrank step by step
/// whenever it was first offered none).
struct Spread<Leading: View, Trailing: View>: View {
    @ViewBuilder let leading: Leading
    @ViewBuilder let trailing: Trailing

    var body: some View {
        GeometryReader { proxy in
            let fold = Self.fold(in: proxy)
            HStack(alignment: .top, spacing: 0) {
                leading.frame(width: fold.lowerBound)
                trailing.frame(width: max(proxy.size.width - fold.upperBound, 0)).padding(.leading, fold.upperBound - fold.lowerBound)
            }
        }
    }

    private static func fold(in proxy: GeometryProxy) -> ClosedRange<CGFloat> {
        let width = proxy.size.width
        #if os(iOS)
        if let hinge = proxy.reservedRegions(kind: .division, options: .includeInactive).first(where: { $0.frame.height > $0.frame.width })?.frame,
           hinge.minX > width * 0.3, hinge.maxX < width * 0.7 {
            return hinge.minX.settled...hinge.maxX.settled
        }
        #endif
        let middle = (width / 2).settled
        return max(middle - 12, 0)...max(middle + 12, 24)
    }
}
