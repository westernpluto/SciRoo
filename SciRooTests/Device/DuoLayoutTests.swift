import SwiftUI
import Testing
import UIKit
@testable import SciRoo

/// The pages on iPhone Duo's screens: as many cards as there's room for, all of them whole, none
/// across the hinge, and two pages that are laid out once.
@Suite("iPhone Duo's pages")
struct DuoLayoutTests {
    // as the system reports them: the room between its edges, and the hinge in that
    nonisolated static let closed = FoldGeometry(contentWidth: 382, height: 620)
    nonisolated static let open = FoldGeometry(contentWidth: 867, height: 611)
    nonisolated static let book = FoldGeometry(contentWidth: 867, height: 611, foldMinX: 455.5, foldMaxX: 495.5)
    nonisolated static let upright = FoldGeometry(contentWidth: 669, height: 786)

    /// (closed, the side bar's width was taken off twice: two posters across where three fit)
    @Test func posters() {
        #expect(FoldGridLayout.posters(for: Self.closed).columns.count == 3)
        #expect(FoldGridLayout.posters(for: Self.open).columns.count == 7)
        #expect(FoldGridLayout.posters(for: Self.upright).columns.count == 5)
        // folding sends no poster to another row
        #expect(FoldGridLayout.posters(for: Self.book).columns.count == 7)
    }

    /// Half open: cells of one size, on both sides of the hinge and not over it, with little left empty.
    @Test(arguments: [(104.0, 14.0), (190.0, 14.0), (158.0, 14.0), (68.0, 10.0)])
    func nothingCrossesTheHinge(least: Double, spacing: Double) throws {
        let layout = FoldGridLayout.make(for: Self.book, minCellWidth: least, spacing: spacing, margin: 20)
        var x = layout.leadingInset, sizes: Set<CGFloat> = []
        for (index, column) in layout.columns.enumerated() {
            guard case .fixed(let size) = column.size else { Issue.record("Not a fixed size"); return }
            sizes.insert(size)
            #expect(x + size <= 455.5 || x >= 495.5, "A cell at \(x) to \(x + size) lies over the hinge")
            x += size + (index < layout.columns.count - 1 ? column.spacing ?? 0 : 0)
        }
        #expect(sizes.count == 1 && (sizes.first ?? 0) >= least * 0.9)
        #expect(x <= 867 - 20 + 0.5)
        #expect(x > 867 - 20 - (least + spacing), "Room for another cell was left at the end")
    }

    /// Cards along a row fill the page exactly, whatever it's as wide as.
    @Test(arguments: [382.0, 402, 440, 669, 867])
    func rowsHoldWholeCards(page: Double) {
        for (ideal, least) in [(104.0, 3), (126, 3), (166, 1), (270, 1), (158, 1)] {
            let width = RowFit.width(in: page, ideal: ideal, least: least)
            let count = ((page - 40 + 14) / (width + 14)).rounded()
            #expect(count >= Double(least) && abs(count * width + (count - 1) * 14 - (page - 40)) < count, "\(count) cards of \(width) across \(page)")
            #expect(width > ideal * 0.6 && width < ideal * 1.7)
        }
    }

    @Test func shapes() {
        let closed = ScreenShape.of(size: CGSize(width: 466, height: 678), side: 84), open = ScreenShape.of(size: CGSize(width: 951, height: 669), side: 84)
        #expect(closed == ScreenShape(isWide: false, hasSideBar: true, isSpread: false))
        #expect(open == ScreenShape(isWide: true, hasSideBar: true, isSpread: true))
        #expect(ScreenShape.of(size: CGSize(width: 669, height: 951), side: 0) == ScreenShape(isWide: true, hasSideBar: false, isSpread: false))
        // half of the open screen, beside another app; an iPhone upright and turned (its camera's side isn't a bar)
        #expect(!ScreenShape.of(size: CGSize(width: 475, height: 669), side: 0).isSpread)
        #expect(ScreenShape.of(size: CGSize(width: 402, height: 874), side: 0) == ScreenShape())
        let turned = ScreenShape.of(size: CGSize(width: 874, height: 402), side: 62)
        #expect(!turned.hasSideBar && !turned.isSpread && turned.isWide)
        for shape in [closed, open, turned, ScreenShape()] { #expect(ScreenShape(saved: shape.saved) == shape) }
    }

    @Observable final class Widths { var seen: [CGFloat] = [] }

    /// Two pages are laid out in one go. (Measured from itself, the spread shrank by half again and
    /// again when it was first offered no room, and what its pages measured meanwhile was lost.)
    @Test func twoPagesSettleAtOnce() async throws {
        let widths = Widths()
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 900, height: 600)
        window.rootViewController = UIHostingController(rootView: Spread {
            Color.red.onGeometryChange(for: CGFloat.self) { $0.size.width } action: { widths.seen.append($0) }
        } trailing: {
            Color.blue
        })
        window.isHidden = false
        defer { window.isHidden = true }
        try await Task.sleep(for: .seconds(0.4))
        #expect(!widths.seen.isEmpty && widths.seen.count <= 2, "It took \(widths.seen)")
        #expect((widths.seen.last ?? 0) > 380)
    }
}
