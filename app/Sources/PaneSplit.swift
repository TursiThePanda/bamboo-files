import AppKit
import SwiftUI

/// One pane, or two side by side with a divider that can be dragged.
/// Turning on two panes always starts at half and half; a double-click on the divider
/// puts it back there. (HSplitView picked its own widths, so the panes came out uneven.)
struct PaneSplit: View {
    @ObservedObject var window: WindowModel
    /// Reports where the divider is, in window coordinates, so the header can put its own
    /// line exactly above it.
    let dividerX: (CGFloat) -> Void
    @State private var ratio: CGFloat = 0.5
    @State private var dragStart: CGFloat?

    private let minWidth: CGFloat = 320
    private let divider: CGFloat = 1

    var body: some View {
        GeometryReader { geo in
            let total = geo.size.width
            if window.dualPane, window.panes.count == 2 {
                let left = clampedLeft(ratio * (total - divider), total: total)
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
        .onChange(of: window.dualPane) { _, now in if now { ratio = 0.5 } }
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
                            let start = dragStart ?? ratio * usable
                            if dragStart == nil { dragStart = start }
                            ratio = clampedLeft(start + value.translation.width, total: total) / usable
                        }
                        .onEnded { _ in dragStart = nil })
                    .onTapGesture(count: 2) { ratio = 0.5 }
            }
            .help("Drag to resize the panes; double-click for equal widths")
    }
}
