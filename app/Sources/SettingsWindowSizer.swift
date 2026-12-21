import SwiftUI

/// How tall a pane wants to be, and how tall the area it is shown in is now.
struct PaneMetrics: Equatable {
    var pane: String
    var content: CGFloat
    var viewport: CGFloat
}

/// A pane scrolls when it is longer than the window can be; the scroller stays visible so that it is seen.
struct SettingsPane<Content: View>: View {
    let tag: String
    let content: Content
    let report: (PaneMetrics) -> Void
    @State private var contentHeight: CGFloat = 0
    @State private var viewportHeight: CGFloat = 0
    /// The measurements are reported only after they have stood still for a moment: a Form measures
    /// itself in steps (rows are laid out lazily), and while the window is being resized the viewport
    /// changes every frame. The report corrects the height known from the off-screen measurement
    /// (PaneHeights); it is not what starts the window moving.
    @State private var settle: Task<Void, Never>?

    init(tag: String, @ViewBuilder content: () -> Content, report: @escaping (PaneMetrics) -> Void) {
        self.tag = tag
        self.content = content()
        self.report = report
    }

    var body: some View {
        ScrollView {
            content
                .fixedSize(horizontal: false, vertical: true)
                .background(GeometryReader { proxy in
                    Color.clear.onAppear { contentHeight = proxy.size.height }
                        .onChange(of: proxy.size.height) { _, height in contentHeight = height }
                })
        }
        .scrollIndicators(.visible)
        .background(GeometryReader { proxy in
            Color.clear.onAppear { viewportHeight = proxy.size.height }
                .onChange(of: proxy.size.height) { _, height in viewportHeight = height }
        })
        .onChange(of: contentHeight) { publish() }
        .onChange(of: viewportHeight) { publish() }
        .onAppear { publish() }
        // Nothing measured earlier may be used when the pane comes back: its content may have changed.
        .onDisappear {
            settle?.cancel()
            contentHeight = 0
            viewportHeight = 0
        }
    }

    private func publish() {
        settle?.cancel()
        guard contentHeight > 0, viewportHeight > 0 else { return }
        let metrics = PaneMetrics(pane: tag, content: contentHeight, viewport: viewportHeight)
        settle = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(40))
            guard !Task.isCancelled else { return }
            report(metrics)
        }
    }
}

/// Sets the Settings window's height to the pane's: the pane's content plus the tab bar around it
/// (measured once, at rest), so the result does not depend on the window's current height. The window
/// keeps its top edge and stays on the screen (visibleFrame, so not under the menu bar or the Dock).
/// What is longer scrolls. When the pane's height is already known (measured off screen, or from an
/// earlier visit) the window starts moving in the same pass in which the pane is swapped.
struct SettingsWindowSizer: NSViewRepresentable {
    /// The selected pane, the last settled measurement, and the content heights known per pane.
    let pane: String
    let metrics: PaneMetrics?
    let heights: [String: CGFloat]

    static let width: CGFloat = 460
    /// The shortest area a pane is shown in, without the tab bar.
    static let minHeight: CGFloat = 260
    static let duration: TimeInterval = 0.25

    func makeNSView(context: Context) -> SizerView { SizerView() }

    func updateNSView(_ view: SizerView, context: Context) {
        view.apply(pane: pane, metrics: metrics, heights: heights)
    }

    final class SizerView: NSView {
        private var sized = false
        private var pane = ""
        private var latest: PaneMetrics?
        private var heights: [String: CGFloat] = [:]
        /// The window's content height minus the pane's viewport: the tab bar. Locked in once it has settled.
        private var chrome: CGFloat?
        private var pendingChrome: CGFloat?
        private var retries = 0
        private var animatingUntil = Date.distantPast
        /// The frame the window is on its way to (or at): the same target is not set twice, and the top
        /// edge is taken from where the window is going, not from halfway.
        private var targetFrame: NSRect?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            // The user does not stretch it; the pane decides the height, like Finder's.
            window.styleMask.remove(.resizable)
            guard !sized else { return }
            // Hidden until the first size is set, so the window does not open at a wrong height and jump.
            window.alphaValue = 0
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self, weak window] in
                if self?.sized != true { window?.alphaValue = 1 }
            }
            // The size may have arrived before the view was in the window.
            apply(pane: pane, metrics: latest, heights: heights)
        }

        func apply(pane: String, metrics: PaneMetrics?, heights: [String: CGFloat]) {
            self.pane = pane
            self.heights = heights
            if let metrics { latest = metrics }
            guard let window else { return }
            let moving = Date() < animatingUntil
            let current = window.contentRect(forFrameRect: window.frame)
            let settled = latest?.pane == pane ? latest : nil
            // What is around the pane is the same for every pane and does not change; the height wanted
            // is the pane's content plus that, whatever the window's height or the viewport is now.
            if chrome == nil, let settled { measureChrome(current.height - settled.viewport) }
            // Not settled yet: the window and the viewport may not come from the same layout.
            guard let chrome else { return }
            // The settled measurement of the pane shown wins; until it comes, the height known from before.
            guard let content = settled?.content ?? heights[pane] else { return }
            let visible = (window.screen ?? NSScreen.main)?.visibleFrame
            let ceiling = visible.map {
                window.contentRect(forFrameRect: NSRect(x: 0, y: 0, width: window.frame.width, height: $0.height)).height
            } ?? .greatestFiniteMagnitude
            // SwiftUI holds the pane's area to minHeight and the tab bar comes on top of it. A lower
            // target made the window shrink too far and jump back.
            let floor = SettingsWindowSizer.minHeight + chrome
            let height = min(max(content + chrome, floor), max(ceiling, floor))
            defer { window.alphaValue = 1; sized = true }
            let from = moving ? (targetFrame ?? window.frame) : window.frame
            var frame = window.frameRect(forContentRect: NSRect(x: 0, y: 0, width: current.width, height: height))
            frame.origin.x = from.origin.x
            frame.origin.y = from.maxY - frame.height
            if let visible {
                if frame.maxY > visible.maxY { frame.origin.y = visible.maxY - frame.height }
                if frame.minY < visible.minY { frame.origin.y = visible.minY }
            }
            // Already on its way to this frame, or there: a second setFrame from a halfway height would
            // stop and restart the animation.
            let reference = moving ? (targetFrame ?? window.frame) : window.frame
            if abs(reference.height - frame.height) < 1, abs(reference.minY - frame.minY) < 1 { return }
            targetFrame = frame
            if sized, window.isVisible, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                // Started now, in the pass in which the pane is swapped. The group does not block the main
                // thread (setFrame(animate: true) does), and a new target replaces the one running.
                animatingUntil = Date().addingTimeInterval(SettingsWindowSizer.duration + 0.05)
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = SettingsWindowSizer.duration
                    context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                    window.animator().setFrame(frame, display: true)
                }
            } else {
                animatingUntil = .distantPast
                window.setFrame(frame, display: true)
            }
        }

        /// The tab bar is locked in only when the window is at rest and two measurements in a row agree:
        /// the first apply can come while the window and the pane's viewport are still from different
        /// layouts, and a wrong value would stay wrong. A nonsense value (negative, or taller than any
        /// tab bar) is dropped. Until it is locked in, the measurement is repeated shortly.
        private func measureChrome(_ candidate: CGFloat) {
            let atRest = Date() >= animatingUntil
            let sane = candidate > 0 && candidate < 300
            if atRest, sane, let previous = pendingChrome, abs(previous - candidate) < 0.5 {
                chrome = candidate
                return
            }
            pendingChrome = atRest && sane ? candidate : nil
            guard retries < 40 else { return }
            retries += 1
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
                guard let self, self.chrome == nil else { return }
                self.apply(pane: self.pane, metrics: self.latest, heights: self.heights)
            }
        }
    }
}

/// Content heights of panes measured off screen, so that the window can start moving the moment a pane is
/// selected instead of after it has been shown and laid out. Measuring only builds the view and asks for
/// its fitting size; it is in no window, so onAppear and onChange do not run.
enum PaneHeights {
    @MainActor static func measure<V: View>(_ view: V) -> CGFloat {
        let host = NSHostingView(rootView: view.frame(width: SettingsWindowSizer.width).fixedSize(horizontal: false, vertical: true))
        host.frame = NSRect(x: 0, y: 0, width: SettingsWindowSizer.width, height: 10)
        host.layoutSubtreeIfNeeded()
        return host.fittingSize.height
    }

    /// Measures the panes one by one, a moment apart, so that opening Settings is not held up. A pane
    /// whose height is known by then (it was shown) is skipped.
    @MainActor static func measureAll(_ tags: [String], known: @escaping @MainActor () -> Set<String>,
                                      view: @escaping @MainActor (String) -> AnyView,
                                      store: @escaping @MainActor (String, CGFloat) -> Void) {
        Task { @MainActor in
            for tag in tags {
                try? await Task.sleep(for: .milliseconds(30))
                if known().contains(tag) { continue }
                let height = measure(view(tag))
                if height > 0 { store(tag, height) }
            }
        }
    }
}
