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
                    .modifier(ResizeCursor(dragging: dragStart != nil))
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

/// The resize cursor over a split handle. It stays while the handle is dragged (the pointer
/// leaves the 9 pt grip at once), and it is taken back when the handle goes away under the
/// pointer (⌥⌘2, ⌥⌘P), where no hover-out comes and the cursor stayed on the stack.
private struct ResizeCursor: ViewModifier {
    let dragging: Bool
    @State private var hovering = false
    @State private var pushed = false

    func body(content: Content) -> some View {
        content
            .onHover { hovering = $0; show($0 || dragging) }
            .onChange(of: dragging) { _, now in show(hovering || now) }
            .onDisappear { show(false) }
    }

    private func show(_ on: Bool) {
        guard on != pushed else { return }
        pushed = on
        if on { NSCursor.columnResize.push() } else { NSCursor.pop() }
    }
}

/// The file list with the preview pane on its right. A SwiftUI split rather than HSplitView:
/// AppKit's split view drew its divider through the header too, and gave the preview a width
/// of its own each time it appeared instead of the one last used.
struct PreviewSplit<Main: View, Preview: View>: View {
    let showPreview: Bool
    /// The preview's width, remembered between launches.
    @Binding var width: Double
    let mainMinWidth: CGFloat
    @ViewBuilder let main: () -> Main
    @ViewBuilder let preview: () -> Preview
    @State private var dragStart: CGFloat?

    /// The pane's own minimum: at 200 here the pane (240) overlapped the divider and the list.
    private var minWidth: CGFloat { PreviewPane.minWidth }
    private let divider: CGFloat = 1

    var body: some View {
        GeometryReader { geo in
            let total = geo.size.width
            HStack(spacing: 0) {
                main().frame(maxWidth: .infinity)
                if showPreview {
                    handle(total: total).zIndex(1)
                    preview().frame(width: clamped(CGFloat(width), total: total))
                }
            }
        }
        .frame(minWidth: mainMinWidth + (showPreview ? minWidth + divider : 0))
    }

    private func clamped(_ w: CGFloat, total: CGFloat) -> CGFloat {
        let maxWidth = total - divider - mainMinWidth
        guard maxWidth > minWidth else { return minWidth }
        return min(max(w, minWidth), maxWidth)
    }

    private func handle(total: CGFloat) -> some View {
        Rectangle()
            .fill(Color(nsColor: .separatorColor))
            .frame(width: divider)
            .overlay {
                Color.clear
                    .frame(width: 9)
                    .contentShape(Rectangle())
                    .modifier(ResizeCursor(dragging: dragStart != nil))
                    .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                        .onChanged { value in
                            let start = dragStart ?? clamped(CGFloat(width), total: total)
                            if dragStart == nil { dragStart = start }
                            // Dragging left makes the preview wider.
                            width = Double(clamped(start - value.translation.width, total: total))
                        }
                        .onEnded { _ in dragStart = nil })
            }
            .help("Drag to resize the preview")
    }
}
