import AppKit
import SwiftUI

/// Browser-style tab strip: the active tab is joined to the folder view below it,
/// the others sit flat on a darker strip, split by thin lines.
struct TabStrip: View {
    @ObservedObject var pane: PaneModel
    @ObservedObject var window: WindowModel
    let isActive: Bool

    var body: some View {
        HStack(alignment: .bottom, spacing: 0) {
            ForEach(Array(pane.tabs.enumerated()), id: \.element.id) { index, tab in
                let active = tab.id == pane.activeTabID
                // A line between two inactive tabs, as in a browser.
                let nextActive = index + 1 < pane.tabs.count && pane.tabs[index + 1].id == pane.activeTabID
                TabButton(tab: tab, active: active, canClose: pane.tabs.count > 1,
                          hint: hint(for: tab),
                          divider: !active && !nextActive && index + 1 < pane.tabs.count,
                          select: { pane.activeTabID = tab.id; window.focus(pane) },
                          close: { pane.closeTab(tab.id) })
                    .zIndex(active ? 1 : 0)
            }
            Button { pane.newTab(); window.focus(pane) } label: {
                Image(systemName: "plus.square.on.square").font(.system(size: 12, weight: .medium)).frame(width: 26, height: 26)
                    .accessibilityLabel(String(localized: "New Tab"))
            }
            .buttonStyle(.borderless)
            .help(Tips.newTab)
            .padding(.leading, 4)
            .padding(.bottom, 2)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.top, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The parent folder's name, when another tab shows a folder with the same name.
    private func hint(for tab: TabModel) -> String? {
        guard tab.url.isFileURL,
              pane.tabs.contains(where: { $0.id != tab.id && $0.title == tab.title && $0.url != tab.url }) else { return nil }
        return tab.url.deletingLastPathComponent().lastPathComponent
    }
}

private struct TabButton: View {
    @ObservedObject var tab: TabModel
    @ObservedObject private var tint = IconTint.shared
    let active: Bool
    let canClose: Bool
    /// Shown after the name when another tab has the same name ("funny  NAS").
    let hint: String?
    let divider: Bool
    let select: () -> Void
    let close: () -> Void
    @State private var hover = false
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        HStack(spacing: 6) {
            if let place = VirtualLocation(tab.url) {
                Image(systemName: place.symbol).font(.system(size: 11)).frame(width: 14, height: 14)
            } else {
                Image(nsImage: FolderIcon.icon(forFile: tab.url.path, isFolder: !NSWorkspace.shared.isFilePackage(atPath: tab.url.path)))
                    .resizable().frame(width: 14, height: 14)
            }
            Text(tab.title).lineLimit(1).truncationMode(.middle).font(.callout)
            if let hint {
                Text(hint).lineLimit(1).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if canClose {
                Button(action: close) {
                    Image(systemName: "xmark").font(.system(size: 8, weight: .bold)).frame(width: 16, height: 16)
                }
                .buttonStyle(.borderless)
                .opacity(hover || active ? 1 : 0)
                .help("Close tab")
            }
        }
        .foregroundStyle(active ? .primary : .secondary)
        .padding(.leading, 14)
        .padding(.trailing, 8)
        .frame(height: 28)
        .frame(minWidth: 90, maxWidth: 220)
        .background {
            ZStack {
                BrowserTabShape()
                    .fill(active ? TabColors.page(contrast) : (hover ? TabColors.hover(contrast) : .clear))
                if active {
                    // A hairline along the top and sides, open at the bottom where the tab joins the bar.
                    BrowserTabShape(open: true).stroke(TabColors.edge, lineWidth: contrast == .increased ? 1 : 0.5)
                }
            }
            .padding(.horizontal, -BrowserTabShape.flare)
        }
        .overlay(alignment: .trailing) {
            if divider {
                Rectangle().fill(TabColors.edge).frame(width: 1, height: 14)
            }
        }
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .onTapGesture(perform: select)
        .help(tab.url.isFileURL ? tab.url.path : tab.title)
        // For VoiceOver one button per tab: its name, whether it is the active one, and Close.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(hint.map { "\(tab.title), \($0)" } ?? tab.title)
        .accessibilityAddTraits(active ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction(.default, select)
        .accessibilityActions {
            if canClose { Button(String(localized: "Close Tab"), action: close) }
        }
    }
}

/// Colours of the tab strip. Light tints over the window's own background, so the strip
/// matches the rest of the UI in light and dark mode.
enum TabColors {
    /// Twice as strong with Increase Contrast, where a 7 % tint is too faint to tell tabs apart.
    static func page(_ contrast: ColorSchemeContrast) -> Color { Color.primary.opacity(contrast == .increased ? 0.14 : 0.07) }
    static func hover(_ contrast: ColorSchemeContrast) -> Color { Color.primary.opacity(contrast == .increased ? 0.07 : 0.035) }
    static let edge = Color(nsColor: .separatorColor)
}

/// A browser tab: rounded top corners and bottom corners that flare out into the view below.
struct BrowserTabShape: Shape {
    static let flare: CGFloat = 6
    private let radius: CGFloat = 7
    /// Leave out the bottom edge (for drawing the outline).
    var open = false

    func path(in rect: CGRect) -> Path {
        let f = Self.flare, r = radius
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        p.addQuadCurve(to: CGPoint(x: rect.minX + f, y: rect.maxY - f), control: CGPoint(x: rect.minX + f, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.minX + f, y: rect.minY + r))
        p.addQuadCurve(to: CGPoint(x: rect.minX + f + r, y: rect.minY), control: CGPoint(x: rect.minX + f, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX - f - r, y: rect.minY))
        p.addQuadCurve(to: CGPoint(x: rect.maxX - f, y: rect.minY + r), control: CGPoint(x: rect.maxX - f, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX - f, y: rect.maxY - f))
        p.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.maxY), control: CGPoint(x: rect.maxX - f, y: rect.maxY))
        if !open { p.closeSubpath() }
        return p
    }
}
