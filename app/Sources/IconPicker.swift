import AppKit
import SwiftUI

extension ServerAppearance {
    /// SF Symbols a server's icon can be, besides the protocol's own.
    static let symbols = [
        "server.rack", "externaldrive", "internaldrive", "house", "building.2", "cloud", "terminal", "photo",
        "globe", "desktopcomputer", "laptopcomputer", "shippingbox", "tray.full", "film", "music.note", "briefcase",
    ]

    /// The icon colours, in the order of `colorCount`: the label colours of the tags, plus pink.
    /// nil (or an index outside the palette) is the app's tint.
    @MainActor static func nsColor(_ index: Int?) -> NSColor? {
        guard let index = validColor(index) else { return nil }
        let colors: [NSColor] = [.systemGray, .systemGreen, .systemPurple, .systemBlue, .systemYellow, .systemRed, .systemOrange, .systemPink]
        return colors[index]
    }

    @MainActor static func color(_ index: Int?, tint: NSColor) -> Color {
        Color(nsColor: nsColor(index) ?? tint)
    }

    static var colorTitles: [String] {
        [String(localized: "Gray", comment: "Tag colour"), String(localized: "Green", comment: "Tag colour"),
         String(localized: "Purple", comment: "Tag colour"), String(localized: "Blue", comment: "Tag colour"),
         String(localized: "Yellow", comment: "Tag colour"), String(localized: "Red", comment: "Tag colour"),
         String(localized: "Orange", comment: "Tag colour"), String(localized: "Pink", comment: "Colour name")]
    }
}

/// A server's icon, drawn the same in the sidebar and in Settings.
struct ServerIcon: View {
    let server: Server
    /// In a selected sidebar row the icon is drawn in the primary colour, to stay visible on the band.
    var selected = false
    @ObservedObject private var tint = IconTint.shared

    var body: some View {
        Image(systemName: ServerAppearance.validSymbol(server.icon) ?? server.proto.symbol)
            .foregroundStyle(selected ? AnyShapeStyle(.primary) : AnyShapeStyle(ServerAppearance.color(server.iconColor, tint: tint.color)))
    }
}

/// Picks a server's symbol and colour: a grid of symbols, a row of colours, and "Default by
/// protocol" for the protocol's own symbol (BAM-73).
struct IconPicker: View {
    @Binding var server: Server
    @ObservedObject private var tint = IconTint.shared

    private let columns = Array(repeating: GridItem(.fixed(30), spacing: 4), count: 9)

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            LazyVGrid(columns: columns, alignment: .leading, spacing: 4) {
                cell(selected: ServerAppearance.validSymbol(server.icon) == nil, title: String(localized: "Default by protocol")) {
                    server.icon = nil
                } label: {
                    Image(systemName: server.proto.symbol)
                }
                ForEach(ServerAppearance.symbols, id: \.self) { name in
                    cell(selected: ServerAppearance.validSymbol(server.icon) == name, title: name) { server.icon = name } label: {
                        Image(systemName: name)
                    }
                }
            }
            HStack(spacing: 6) {
                swatch(nil, title: String(localized: "Default"))
                ForEach(0..<ServerAppearance.colorCount, id: \.self) { i in
                    swatch(i, title: ServerAppearance.colorTitles[i])
                }
            }
        }
    }

    private var current: Color { ServerAppearance.color(server.iconColor, tint: tint.color) }

    private func cell<L: View>(selected: Bool, title: String, action: @escaping () -> Void,
                               @ViewBuilder label: () -> L) -> some View {
        Button(action: action) {
            label().foregroundStyle(current).frame(width: 28, height: 24)
                .background(RoundedRectangle(cornerRadius: 6).fill(selected ? Color.primary.opacity(0.14) : .clear))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(selected ? Color.accentColor : .clear, lineWidth: 1.5))
        }
        .buttonStyle(.plain)
        .help(title)
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func swatch(_ index: Int?, title: String) -> some View {
        let selected = ServerAppearance.validColor(server.iconColor) == index
        return Button { server.iconColor = index } label: {
            Circle().fill(Color(nsColor: ServerAppearance.nsColor(index) ?? tint.color))
                .frame(width: 16, height: 16)
                .overlay(Circle().stroke(Color.primary.opacity(0.35), lineWidth: 0.5))
                .padding(3)
                .overlay(Circle().stroke(selected ? Color.accentColor : .clear, lineWidth: 1.5))
        }
        .buttonStyle(.plain)
        .help(title)
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
