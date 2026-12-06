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

        NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { event in
            MainActor.assumeIsolated { handleScroll(event) } ? nil : event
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
                Settings.shared.zoomIcons(model.activeTab.viewMode, by: 1 + event.magnification)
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

    /// Starts tracking a horizontal two-finger swipe. Returns true when the event was taken.
    private static func handleScroll(_ event: NSEvent) -> Bool {
        guard NSEvent.isSwipeTrackingFromScrollEventsEnabled,
              event.phase == .began,
              abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) * 1.5,
              let model = model(for: event) else { return false }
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
