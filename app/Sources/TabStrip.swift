import AppKit
import SwiftUI

/// Browser-style tab strip: the active tab is joined to the folder view below it,
/// the others sit flat on a darker strip, split by thin lines.
struct TabStrip: View {
    @ObservedObject var pane: PaneModel
    @ObservedObject var window: WindowModel
    @ObservedObject private var names = LocalNames.shared
    /// Where the active tab is, so the strip's band and the line under it leave a gap there:
    /// the active tab is the top of the page below, like a tab on a paper folder (David 2026-12-06).
    @State private var activeFrame: CGRect?
    @State private var width: CGFloat = 0
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    nonisolated private static let space = "tabStrip"

    var body: some View {
        HStack(alignment: .bottom, spacing: 0) {
            if crowded {
                // Narrower than this no tab can be read: they scroll, and stay in their own pane.
                ScrollViewReader { reader in
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(alignment: .bottom, spacing: 0) { tabs }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .onAppear { reader.scrollTo(pane.activeTabID) }
                    .onChange(of: pane.activeTabID) { _, id in reader.scrollTo(id) }
                    .onChange(of: pane.tabs.count) { reader.scrollTo(pane.activeTabID) }
                }
            } else {
                tabs
            }
            Button { pane.newTab(); window.focus(pane) } label: {
                Image(systemName: "plus.square.on.square").font(.system(size: 12, weight: .medium)).frame(width: 26, height: 26)
                    .accessibilityLabel(String(localized: "New Tab"))
            }
            .buttonStyle(.borderless)
            .help(Tips.newTab)
            .padding(.leading, 4)
            .padding(.bottom, 2)
            if !crowded { Spacer(minLength: 0) }
        }
        .padding(.horizontal, Self.margin)
        .padding(.top, 4)
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        .coordinateSpace(.named(Self.space))
        .background { band }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }

    private static let margin: CGFloat = 10
    /// The New Tab button with the space before it.
    private static let newTabWidth: CGFloat = 30

    /// Where the tabs may be, in the strip's own space.
    private func room(in width: CGFloat) -> ClosedRange<CGFloat> { Self.margin...max(Self.margin, width - Self.margin - Self.newTabWidth) }

    /// The tabs do not fit side by side, even at their smallest.
    private var crowded: Bool {
        guard width > 0 else { return false }
        let room = room(in: width)
        return CGFloat(pane.tabs.count) * TabButton.smallest > room.upperBound - room.lowerBound
    }

    private var tabs: some View {
        ForEach(Array(pane.tabs.enumerated()), id: \.element.id) { index, tab in
            let active = tab.id == pane.activeTabID
            // A line between two inactive tabs, as in a browser.
            let nextActive = index + 1 < pane.tabs.count && pane.tabs[index + 1].id == pane.activeTabID
            TabButton(tab: tab, active: active, canClose: pane.tabs.count > 1,
                      hint: hint(for: tab),
                      divider: !active && !nextActive && index + 1 < pane.tabs.count,
                      select: { pane.activeTabID = tab.id; window.focus(pane) },
                      close: { pane.closeTab(tab.id) })
                .frame(width: crowded ? TabButton.smallest : nil)
                .zIndex(active ? 1 : 0)
                .onGeometryChange(for: CGRect?.self) { active ? $0.frame(in: .named(Self.space)) : nil } action: { frame in
                    if let frame { activeFrame = frame }
                }
        }
    }

    /// A darker band behind the inactive tabs and a line along its bottom, both cut away where
    /// the active tab is, so that tab and the files below read as one page.
    private var band: some View {
        Canvas { context, size in
            let full = CGRect(origin: .zero, size: size)
            var shape = Path(full)
            var line = Path()
            let y = size.height - 0.25
            // Scrolled out of sight, the active tab leaves no gap.
            if let frame = activeFrame, frame.minX >= room(in: size.width).lowerBound - 1, frame.maxX <= room(in: size.width).upperBound + 1 || !crowded {
                let tab = frame.insetBy(dx: -BrowserTabShape.flare, dy: 0)
                shape.addPath(BrowserTabShape().path(in: tab))
                line.move(to: CGPoint(x: 0, y: y)); line.addLine(to: CGPoint(x: tab.minX, y: y))
                line.move(to: CGPoint(x: tab.maxX, y: y)); line.addLine(to: CGPoint(x: size.width, y: y))
            } else {
                line.move(to: CGPoint(x: 0, y: y)); line.addLine(to: CGPoint(x: size.width, y: y))
            }
            context.fill(shape, with: .color(TabColors.band(scheme, contrast)), style: FillStyle(eoFill: true))
            context.stroke(line, with: .color(TabColors.edge), lineWidth: contrast == .increased ? 1 : 0.5)
        }
        .allowsHitTesting(false)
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
    /// Redraws the title when a server is renamed.
    @ObservedObject private var servers = ServerStore.shared
    @ObservedObject private var tint = IconTint.shared
    /// Redraws the title when the display name of a local folder arrives (BAM-150).
    @ObservedObject private var names = LocalNames.shared
    static let smallest: CGFloat = 90
    let active: Bool
    let canClose: Bool
    /// Shown after the name when another tab has the same name ("funny  NAS").
    let hint: String?
    let divider: Bool
    let select: () -> Void
    let close: () -> Void
    @State private var hover = false
    @Environment(\.colorSchemeContrast) private var contrast

    /// BAM-150: the plain folder at once, the folder's own icon after it is loaded off the main thread.
    /// A server folder has no icon on this Mac: its path must not be looked up on the local disk.
    @ViewBuilder private var folderIcon: some View {
        let plain = FolderIcon.themed(FileIcons.quick(name: "", isDirectory: true, isPackage: false))
        if tab.url.isFileURL {
            LoadedIcon(path: tab.url.path, modified: nil, themed: nil, placeholder: plain) { icon in
                Image(nsImage: icon).resizable().frame(width: 14, height: 14)
            }
        } else {
            Image(nsImage: plain).resizable().frame(width: 14, height: 14)
        }
    }

    var body: some View {
        HStack(spacing: 6) {
            HStack(spacing: 6) {
                if let place = VirtualLocation(tab.url) {
                    Image(systemName: place.symbol).font(.system(size: 11)).frame(width: 14, height: 14)
                } else {
                    folderIcon
                }
                Text(tab.title).lineLimit(1).truncationMode(.middle).font(.callout)
                if let hint {
                    Text(hint).lineLimit(1).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            // Not on the whole tab: there it covered the text of the close button.
            .help(tab.url.isFileURL ? tab.url.path : tab.title)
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
        .frame(minWidth: Self.smallest, maxWidth: 220)
        .background {
            ZStack {
                // The active tab has no fill of its own: it shows the page colour, the strip's
                // band leaves it out.
                BrowserTabShape()
                    .fill(active ? .clear : (hover ? TabColors.hover(contrast) : .clear))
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
    /// Behind the inactive tabs: darker than the page, so the active tab stands out as part of it.
    static func band(_ scheme: ColorScheme, _ contrast: ColorSchemeContrast) -> Color {
        let boost = contrast == .increased ? 1.6 : 1.0
        return Color.black.opacity((scheme == .dark ? 0.22 : 0.06) * boost)
    }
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
