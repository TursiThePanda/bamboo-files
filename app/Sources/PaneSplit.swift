import AppKit
import SwiftUI

/// One pane, or two side by side with a divider that can be dragged.
/// Where the divider is is remembered between launches; a double-click on it gives half and
/// half. (HSplitView picked its own widths, so the panes came out uneven.)
struct PaneSplit: View {
    @ObservedObject var window: WindowModel
    /// Reports where the divider is, in window coordinates, so the header can put its own
    /// line exactly above it.
    let dividerX: (CGFloat) -> Void
    @AppStorage("paneRatio") private var ratio: Double = 0.5
    @State private var dragStart: CGFloat?

    private let minWidth: CGFloat = 320
    private let divider: CGFloat = 1

    var body: some View {
        GeometryReader { geo in
            let total = geo.size.width
            if window.dualPane, window.panes.count == 2 {
                let left = clampedLeft(CGFloat(ratio) * (total - divider), total: total)
                HStack(spacing: 0) {
                    pane(0).frame(width: left)
                    // Above both panes, or the right one would cover half of the grip.
                    handle(total: total).zIndex(1)
                        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minX } action: { dividerX($0) }
                    pane(1).frame(maxWidth: .infinity)
                }
            } else {
                pane(0)
            }
        }
    }

    private func pane(_ index: Int) -> some View {
        let pane = window.panes[index]
        return PaneView(pane: pane, window: window, isActive: !window.dualPane || index == window.activePaneIndex)
            .id(pane.id)
    }

    private func clampedLeft(_ left: CGFloat, total: CGFloat) -> CGFloat {
        let maxLeft = total - divider - minWidth
        guard maxLeft > minWidth else { return (total - divider) / 2 }
        return min(max(left, minWidth), maxLeft)
    }

    /// A 1 pt line with a wider invisible grip, like the system's split views.
    private func handle(total: CGFloat) -> some View {
        Rectangle()
            .fill(Color(nsColor: .separatorColor))
            .frame(width: divider)
            .overlay {
                Color.clear
                    .frame(width: 9)
                    .contentShape(Rectangle())
                    .onHover { inside in
                        if inside { NSCursor.columnResize.push() } else { NSCursor.pop() }
                    }
                    .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                        .onChanged { value in
                            let usable = total - divider
                            let start = dragStart ?? CGFloat(ratio) * usable
                            if dragStart == nil { dragStart = start }
                            ratio = Double(clampedLeft(start + value.translation.width, total: total) / usable)
                        }
                        .onEnded { _ in dragStart = nil })
                    .onTapGesture(count: 2) { ratio = 0.5 }
            }
            .help("Drag to resize the panes; double-click for equal widths")
    }
}

/// The preview pane's width between launches. SwiftUI saves the sidebar's width itself, but
/// the HSplitView around the preview pane gives a pane that appears a width of its own.
@MainActor
enum SplitAutosave {
    static func restorePreview(in window: NSWindow?, width: Double, attempt: Int = 0) {
        // The pane is added on the next layout pass; try a few times until it is there.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            guard let root = window?.contentView ?? NSApp.keyWindow?.contentView else { return }
            var found: [NSSplitView] = []
            collect(root, into: &found)
            // The preview split is the innermost one, with the panes and the preview side by side.
            guard let split = found.last(where: { $0.arrangedSubviews.count == 2 || $0.subviews.count == 2 }),
                  split !== found.first || found.count == 1 else {
                if attempt < 10 { restorePreview(in: window, width: width, attempt: attempt + 1) }
                return
            }
            let total = split.bounds.width
            let position = total - CGFloat(width) - split.dividerThickness
            if position > 320 { split.setPosition(position, ofDividerAt: 0) }
        }
    }

    private static func collect(_ view: NSView, into found: inout [NSSplitView]) {
        if let split = view as? NSSplitView { found.append(split) }
        for sub in view.subviews { collect(sub, into: &found) }
    }
}
