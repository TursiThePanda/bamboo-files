import AppKit
import SwiftUI

/// Back and forward like a web browser: two-finger swipe on the trackpad
/// (when "Swipe between pages" is on in System Settings) and the side buttons of a mouse.
@MainActor
enum NavigationGestures {
    /// Each window's model, so an event can find the window it belongs to.
    private static var models: [ObjectIdentifier: WeakModel] = [:]
    private static var installed = false

    /// The window is kept beside its model: an identifier is a memory address, and a later
    /// window (Get Info, the viewer) can get the address of a closed browser window.
    private struct WeakModel { weak var window: NSWindow?; weak var model: WindowModel? }

    static func register(_ window: NSWindow, model: WindowModel) {
        // Closed windows leave nothing behind.
        models = models.filter { $0.value.window != nil && $0.value.model != nil }
        models[ObjectIdentifier(window)] = WeakModel(window: window, model: model)
        model.shownIn = window
        install()
    }

    /// True for a browser window (not Settings, Get Info, Help or a panel).
    static func isBrowser(_ window: NSWindow) -> Bool { windowModel(for: window) != nil }

    /// The model of a browser window, nil for any other window.
    static func windowModel(for window: NSWindow) -> WindowModel? {
        guard let entry = models[ObjectIdentifier(window)], entry.window === window else { return nil }
        return entry.model
    }

    private static func model(for event: NSEvent) -> WindowModel? {
        guard let window = event.window else { return nil }
        return windowModel(for: window)
    }

    private static func install() {
        guard !installed else { return }
        installed = true

        // Any sheet over a browser window, also one of the system's, turns the menu commands off. Looked at
        // after the notice: before it the sheet is not there yet, and SwiftUI may be updating its views.
        for name in [NSWindow.willBeginSheetNotification, NSWindow.didEndSheetNotification] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { note in
                guard let window = note.object as? NSWindow else { return }
                Task { @MainActor in
                    guard let model = windowModel(for: window) else { return }
                    let now = window.attachedSheet != nil
                    if model.hasSheet != now { model.hasSheet = now }
                }
            }
        }

        NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { event in
            MainActor.assumeIsolated { wheelSideways(event) || handleScroll(event) } ? nil : event
        }
        NSEvent.addLocalMonitorForEvents(matching: .otherMouseDown) { event in
            let used = MainActor.assumeIsolated {
                guard let model = model(for: event) else { return false }
                switch event.buttonNumber {
                case 3: model.activeTab.goBack(); return true
                case 4: model.activeTab.goForward(); return true
                default: return false
                }
            }
            return used ? nil : event
        }
        // Pinch: icon size of the view in the window, like Finder.
        NSEvent.addLocalMonitorForEvents(matching: .magnify) { event in
            let used = MainActor.assumeIsolated {
                guard let model = model(for: event) else { return false }
                Settings.shared.zoomIcons(model.activeTab.shownMode, by: 1 + event.magnification)
                return true
            }
            return used ? nil : event
        }
        // Three-finger swipes arrive as swipe events when the trackpad is set up that way.
        NSEvent.addLocalMonitorForEvents(matching: .swipe) { event in
            let used = MainActor.assumeIsolated {
                guard let model = model(for: event) else { return false }
                if event.deltaX > 0 { model.activeTab.goBack(); return true }
                if event.deltaX < 0 { model.activeTab.goForward(); return true }
                return false
            }
            return used ? nil : event
        }
    }

    /// The innermost scroll view under the pointer, when its content is wider than it is. Not one further
    /// out: over a column of Columns the wheel belongs to that column.
    private static func sidewaysScroll(under event: NSEvent) -> NSScrollView? {
        guard let window = event.window, let scroll = scrolls(in: window, at: event.locationInWindow).first,
              (scroll.documentView?.frame.width ?? 0) > scroll.contentView.bounds.width + 1 else { return nil }
        return scroll
    }

    /// The point is over a List or Columns view, whether its content fits or not.
    static func scrollsSideways(in window: NSWindow, at point: NSPoint, model: WindowModel) -> Bool {
        let panes = model.dualPane ? model.panes : Array(model.panes.prefix(1))
        guard panes.contains(where: { [.list, .columns].contains($0.activeTab.shownMode) }) else { return false }
        return scrolls(in: window, at: point).contains { $0.hasHorizontalScroller }
    }

    /// The scroll views under a point, the innermost first.
    private static func scrolls(in window: NSWindow, at point: NSPoint) -> [NSScrollView] {
        guard let root = window.contentView, let frame = root.superview else { return [] }
        var view = root.hitTest(frame.convert(point, from: nil)), found: [NSScrollView] = []
        while let current = view {
            if let scroll = current as? NSScrollView { found.append(scroll) }
            view = current.superview
        }
        return found
    }

    /// The wheel of a mouse turns only up and down. The List view has nothing below, so there it goes
    /// on to the next columns. True when the event was used.
    private static func wheelSideways(_ event: NSEvent) -> Bool {
        guard !event.hasPreciseScrollingDeltas, event.scrollingDeltaX == 0, event.scrollingDeltaY != 0,
              let model = model(for: event), model.panes.contains(where: { $0.activeTab.shownMode == .list }),
              let scroll = sidewaysScroll(under: event), let document = scroll.documentView,
              document.frame.height <= scroll.contentView.bounds.height + 1 else { return false }
        let clip = scroll.contentView
        let x = min(max(0, clip.bounds.minX - event.scrollingDeltaY * 40), max(0, document.frame.width - clip.bounds.width))
        clip.scroll(to: NSPoint(x: x, y: clip.bounds.minY))
        scroll.reflectScrolledClipView(clip)
        return true
    }

    /// Starts tracking a horizontal two-finger swipe. Returns true when the event was taken.
    private static func handleScroll(_ event: NSEvent) -> Bool {
        guard NSEvent.isSwipeTrackingFromScrollEventsEnabled,
              event.phase == .began,
              abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) * 1.5,
              let model = model(for: event) else { return false }
        // In List and Columns two fingers sideways always scroll, in Details and Icons they are always Back
        // and Forward. A rule that looked at the width or the position of the content made one gesture do
        // two things in one view (David, 2026-12-28).
        if let window = event.window, scrollsSideways(in: window, at: event.locationInWindow, model: model) { return false }
        let tab = model.activeTab
        // Swiping right goes back, swiping left goes forward, like Safari.
        let canBack = tab.canGoBack, canForward = tab.canGoForward
        guard (event.scrollingDeltaX > 0 && canBack) || (event.scrollingDeltaX < 0 && canForward) else { return false }
        var done = false
        event.trackSwipeEvent(options: [.lockDirection, .clampGestureAmount],
                              dampenAmountThresholdMin: canForward ? -1 : 0,
                              max: canBack ? 1 : 0) { amount, phase, isComplete, _ in
            guard !done, phase == .ended || isComplete else { return }
            if phase == .ended {
                done = true
                MainActor.assumeIsolated {
                    if amount > 0 { tab.goBack() } else if amount < 0 { tab.goForward() }
                }
            }
        }
        return true
    }
}

/// Hands the hosting NSWindow to Bamboo once the view is in a window.
struct WindowAccessor: NSViewRepresentable {
    let onWindow: (NSWindow) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { if let w = view.window { onWindow(w) } }
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        DispatchQueue.main.async { if let w = view.window { onWindow(w) } }
    }
}
