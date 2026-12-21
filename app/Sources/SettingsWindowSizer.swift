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
    /// changes every frame. Reporting each step made the window chase intermediate heights.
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
/// What is longer scrolls.
struct SettingsWindowSizer: NSViewRepresentable {
    let metrics: PaneMetrics?

    static let width: CGFloat = 460
    /// The shortest area a pane is shown in, without the tab bar.
    static let minHeight: CGFloat = 260

    func makeNSView(context: Context) -> SizerView { SizerView() }

    func updateNSView(_ view: SizerView, context: Context) {
        view.apply(metrics)
    }

    final class SizerView: NSView {
        private var sized = false
        private var latest: PaneMetrics?
        /// The window's content height minus the pane's viewport: the tab bar. Locked in once it has settled.
        private var chrome: CGFloat?
        private var pendingChrome: CGFloat?
        private var retries = 0
        private var animatingUntil = Date.distantPast
        /// The content height the window was last sent to, so the same target is not set twice.
        private var lastTarget: CGFloat?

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
            apply(latest)
        }

        func apply(_ metrics: PaneMetrics?) {
            if let metrics { latest = metrics }
            guard let metrics, let window else { return }
            let current = window.contentRect(forFrameRect: window.frame)
            // What is around the pane is the same for every pane and does not change; the height wanted
            // is the pane's content plus that, whatever the window's height or the viewport is now.
            if chrome == nil { measureChrome(window, current.height - metrics.viewport) }
            // Not settled yet: the window and the viewport may not come from the same layout.
            guard chrome != nil else { return }
            let wanted = metrics.content + (chrome ?? 0)
            let visible = (window.screen ?? NSScreen.main)?.visibleFrame
            let ceiling = visible.map {
                window.contentRect(forFrameRect: NSRect(x: 0, y: 0, width: window.frame.width, height: $0.height)).height
            } ?? .greatestFiniteMagnitude
            // SwiftUI holds the pane's area to minHeight and the tab bar comes on top of it. A lower
            // target made the window shrink too far and jump back.
            let floor = SettingsWindowSizer.minHeight + (chrome ?? 0)
            let height = min(max(wanted, floor), max(ceiling, floor))
            defer { window.alphaValue = 1; sized = true }
            // Already on its way to this height: a second setFrame from a halfway height would stop
            // and restart the animation.
            if let lastTarget, abs(lastTarget - height) < 0.5, Date() < animatingUntil { return }
            guard abs(height - current.height) >= 1 else { lastTarget = height; return }
            lastTarget = height
            var frame = window.frameRect(forContentRect: NSRect(x: 0, y: 0, width: current.width, height: height))
            frame.origin.x = window.frame.origin.x
            frame.origin.y = window.frame.maxY - frame.height
            if let visible {
                if frame.maxY > visible.maxY { frame.origin.y = visible.maxY - frame.height }
                if frame.minY < visible.minY { frame.origin.y = visible.minY }
            }
            let animate = sized && window.isVisible && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            if animate { animatingUntil = Date().addingTimeInterval(window.animationResizeTime(frame) + 0.1) }
            window.setFrame(frame, display: true, animate: animate)
        }

        /// The tab bar is locked in only when the window is at rest and two measurements in a row agree:
        /// the first apply can come while the window and the pane's viewport are still from different
        /// layouts, and a wrong value would stay wrong. A nonsense value (negative, or taller than any
        /// tab bar) is dropped. Until it is locked in, the measurement is repeated shortly.
        private func measureChrome(_ window: NSWindow, _ candidate: CGFloat) {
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
                self.apply(self.latest)
            }
        }
    }
}
