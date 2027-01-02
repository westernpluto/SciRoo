import SwiftUI

// SciRoo is one app for iPhone and Mac. What the two systems name differently is named once here,
// so the screens themselves read the same for both.

#if os(macOS)
import AppKit

typealias PlatformImage = NSImage
typealias PlatformView = NSView

nonisolated extension NSImage {
    /// A decoded picture, a pixel to a point.
    convenience init(cgImage: CGImage) {
        self.init(cgImage: cgImage, size: CGSize(width: cgImage.width, height: cgImage.height))
    }

    var cgImage: CGImage? { cgImage(forProposedRect: nil, context: nil, hints: nil) }
    var scale: CGFloat { 1 }
}

nonisolated extension Image {
    init(platform image: PlatformImage) { self.init(nsImage: image) }
}

extension NSColor {
    /// The page behind everything.
    static var systemBackground: NSColor { .windowBackgroundColor }
}

extension ToolbarItemPlacement {
    static var topBarTrailing: ToolbarItemPlacement { .primaryAction }
    static var topBarPinnedTrailing: ToolbarItemPlacement { .primaryAction }
}

/// What only an iPhone has, and a Mac goes without.
enum PhoneTitleDisplay { case inline, large, automatic }

extension View {
    func navigationBarTitleDisplayMode(_ mode: PhoneTitleDisplay) -> some View { self }

    /// A card comes forward a little under the pointer.
    func hoverEffect() -> some View { modifier(ComesForward()) }
}

private struct ComesForward: ViewModifier {
    @State private var isUnder = false

    func body(content: Content) -> some View {
        content
            .scaleEffect(isUnder ? 1.025 : 1)
            .brightness(isUnder ? 0.04 : 0)
            .animation(.spring(duration: 0.25, bounce: 0.15), value: isUnder)
            .onPointer { isUnder = $0 }
    }
}
#else
import UIKit

typealias PlatformImage = UIImage
typealias PlatformView = UIView

nonisolated extension Image {
    init(platform image: PlatformImage) { self.init(uiImage: image) }
}
#endif

/// The "…" at the end of a page's bar: what's done there now and then.
struct MoreMenu<Content: View>: ToolbarContent {
    @ViewBuilder let content: () -> Content

    var body: some ToolbarContent {
        #if os(macOS)
        ToolbarItem(placement: .primaryAction) {
            Menu("More", systemImage: "ellipsis", content: content).help("More")
        }
        #else
        ToolbarOverflowMenu(content: content)
        #endif
    }
}

/// Copied, to paste elsewhere.
enum Clipboard {
    static func copy(_ text: String) {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #else
        UIPasteboard.general.string = text
        #endif
    }
}

extension View {
    /// A page that can be asked for again: pulled down on an iPhone; on a Mac, ⌘R.
    func reloads(_ action: @escaping @MainActor () async -> Void) -> some View {
        #if os(macOS)
        modifier(Reloads(action: action))
        #else
        refreshable { await action() }
        #endif
    }

}
