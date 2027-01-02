#if os(macOS)
import AppKit
import SwiftUI

// Where the pointer is. SwiftUI's own `onHover` goes quiet for a page once the player has been over
// it, and AppKit stops telling a view once there's glass on top: so it's followed here, once for
// everything, from the window's own events.

extension View {
    /// Tells when the pointer comes over this and when it goes.
    func onPointer(_ action: @escaping @MainActor (Bool) -> Void) -> some View {
        modifier(PointerOver(action: action))
    }
}

private struct PointerOver: ViewModifier {
    let action: @MainActor (Bool) -> Void
    @Environment(\.isInPlayer) private var isInPlayer

    func body(content: Content) -> some View {
        content.background { PointerWatch(isInPlayer: isInPlayer, onMove: { _ in }, onOver: action) }
    }
}

extension EnvironmentValues {
    /// Part of the player: what isn't is under it, and out of the pointer's reach while it's up.
    @Entry var isInPlayer = false
}

/// Where the pointer is over something, whatever's on top of it; nil once it's gone.
struct PointerWatch: NSViewRepresentable {
    var isInPlayer = false
    var onMove: @MainActor (CGPoint?) -> Void
    var onOver: @MainActor (Bool) -> Void = { _ in }

    func makeNSView(context: Context) -> Watcher { Watcher() }

    func updateNSView(_ view: Watcher, context: Context) {
        view.isInPlayer = isInPlayer
        view.onMove = onMove
        view.onOver = onOver
    }

    static func dismantleNSView(_ view: Watcher, coordinator: ()) { view.leave() }

    final class Watcher: NSView {
        var isInPlayer = false
        var onMove: (@MainActor (CGPoint?) -> Void)?
        var onOver: (@MainActor (Bool) -> Void)?
        private var isOver = false

        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window == nil { leave() } else { PointerCenter.shared.add(self) }
        }

        /// `point`: in the window; nil when it's left it.
        func look(at point: NSPoint?) {
            if let here = point.map({ convert($0, from: nil) }), bounds.contains(here), visibleRect.contains(here) { // (the part that shows can be told larger than it is)
                if !isOver {
                    isOver = true
                    onOver?(true)
                }
                onMove?(here)
            } else {
                leave()
            }
        }

        func leave() {
            guard isOver else { return }
            isOver = false
            onMove?(nil)
            onOver?(false)
        }
    }
}

@MainActor
final class PointerCenter: NSObject {
    static let shared = PointerCenter()
    private let watchers = NSHashTable<PointerWatch.Watcher>.weakObjects()
    /// Windows followed already, and those the player's up in.
    private let windows = NSHashTable<NSWindow>.weakObjects()
    private let covered = NSHashTable<NSWindow>.weakObjects()
    private var feed: Any?
    private var settling: Task<Void, Never>?

    func add(_ watcher: PointerWatch.Watcher) {
        watchers.add(watcher)
        guard let window = watcher.window else { return }
        follow(window)
    }

    private func follow(_ window: NSWindow) {
        guard !windows.contains(window) else { return }
        windows.add(window)
        window.acceptsMouseMovedEvents = true
        // (its going out of the window: no more moves come then)
        window.contentView?.addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeInActiveApp, .inVisibleRect], owner: self))
        guard feed == nil else { return }
        // only in the app that's in front, as anywhere on a Mac
        for name in [NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(activityChanged), name: name, object: nil)
        }
        feed = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged, .leftMouseUp, .scrollWheel]) { [weak self] event in
            guard let self, let window = event.window else { return event }
            if event.type == .scrollWheel {
                // what's under it changes as the page moves
                self.settling?.cancel()
                self.settling = Task {
                    try? await Task.sleep(for: .milliseconds(60))
                    if !Task.isCancelled { self.look(in: window) }
                }
            } else {
                self.look(in: window)
            }
            return event
        }
    }

    /// The player's up in a window (or gone): only what's in it is in reach.
    func cover(_ window: NSWindow, _ isCovered: Bool) {
        if isCovered { covered.add(window) } else { covered.remove(window) }
        look(in: window)
    }

    private func look(in window: NSWindow) {
        let point = window.mouseLocationOutsideOfEventStream
        let isInside = NSApp.isActive && NSRect(origin: .zero, size: window.frame.size).contains(point), isCovered = covered.contains(window)
        for watcher in watchers.allObjects where watcher.window === window {
            watcher.look(at: isInside && (!isCovered || watcher.isInPlayer) ? point : nil)
        }
    }

    @objc private func activityChanged() { for window in windows.allObjects { look(in: window) } }
    @objc(mouseMoved:) func mouseMoved(with event: NSEvent) { if let window = event.window { look(in: window) } }
    @objc(mouseEntered:) func mouseEntered(with event: NSEvent) { if let window = event.window { look(in: window) } }
    @objc(mouseExited:) func mouseExited(with event: NSEvent) { if let window = event.window { look(in: window) } }
}
#endif
