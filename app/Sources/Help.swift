import AppKit
import SwiftUI

/// Help > Bamboo Files Help: the pages in docs/help, which build.sh copies into
/// Contents/Resources/Help. The same Markdown files are what GitHub shows, so the help in the
/// app and in the repository never drift apart.
///
/// Only the Markdown the help pages use is understood: headings, paragraphs, "- " lists and
/// inline formatting (bold, code, links). A link to another page ("servers.md") opens that page.
struct HelpPage: Identifiable, Hashable {
    enum Block: Hashable {
        case heading(Int, String)
        case paragraph(String)
        case bullet(String)
        /// A numbered list item: its number as written ("1.") and the text.
        case numbered(String, String)
    }

    let id: String      // file name without .md
    let title: String
    let blocks: [Block]

    /// Every heading, for the Help menu's search.
    var headings: [String] {
        blocks.compactMap { if case .heading(let level, let text) = $0, level > 1 { return text } else { return nil } }
    }

    var plainText: String {
        blocks.map {
            switch $0 {
            case .heading(_, let s), .paragraph(let s), .bullet(let s), .numbered(_, let s): return s
            }
        }.joined(separator: "\n")
    }

    static func parse(id: String, text: String) -> HelpPage {
        var blocks: [Block] = []
        var paragraph: [String] = []
        func flush() {
            if !paragraph.isEmpty { blocks.append(.paragraph(paragraph.joined(separator: " "))) }
            paragraph = []
        }
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty {
                flush()
            } else if line.hasPrefix("#") {
                flush()
                let level = line.prefix(while: { $0 == "#" }).count
                blocks.append(.heading(level, line.dropFirst(level).trimmingCharacters(in: .whitespaces)))
            } else if line.hasPrefix("- ") {
                flush()
                blocks.append(.bullet(String(line.dropFirst(2))))
            } else if let dot = line.firstIndex(of: "."), dot > line.startIndex,
                      line[..<dot].allSatisfy(\.isNumber), line[line.index(after: dot)...].hasPrefix(" ") {
                flush()
                blocks.append(.numbered(String(line[...dot]),
                                        line[line.index(after: dot)...].trimmingCharacters(in: .whitespaces)))
            } else {
                paragraph.append(line)
            }
        }
        flush()
        var title = id
        if case .heading(1, let text)? = blocks.first {
            title = text
            blocks.removeFirst()
        }
        return HelpPage(id: id, title: title, blocks: blocks)
    }
}

@MainActor
final class HelpBook: ObservableObject {
    static let shared = HelpBook()

    /// In the order README.md (the contents page) links them; README itself first.
    let pages: [HelpPage]
    @Published var selection: String?
    /// A heading to scroll to once the page shows.
    @Published var anchor: String?

    private init() {
        // English pages are in Help, translations in Help/<language> (docs/help/<language>).
        // A page not translated yet shows in English.
        let english = Bundle.main.resourceURL?.appendingPathComponent("Help")
        let language = Bundle.main.preferredLocalizations.first ?? "en"
        let translated = language == "en" ? nil : english?.appendingPathComponent(language)
        func load(_ id: String) -> HelpPage? {
            for folder in [translated, english].compactMap({ $0 }) {
                if let text = try? String(contentsOf: folder.appendingPathComponent(id + ".md"), encoding: .utf8) {
                    return HelpPage.parse(id: id, text: text)
                }
            }
            return nil
        }
        var pages: [HelpPage] = []
        if let index = load("README") {
            pages.append(HelpPage(id: "README", title: String(localized: "Contents", comment: "Title of the help's table of contents page."), blocks: index.blocks))
            let linked = index.blocks.compactMap { block -> String? in
                guard case .bullet(let text) = block,
                      let open = text.range(of: "]("), let close = text.range(of: ".md)") else { return nil }
                return String(text[open.upperBound..<close.lowerBound])
            }
            pages += linked.compactMap(load)
        }
        self.pages = pages
        selection = pages.first?.id
    }

    func page(_ id: String?) -> HelpPage? { pages.first { $0.id == id } }

    /// Pages whose text has every word of the query, for the search field and the Help menu.
    func search(_ query: String) -> [HelpPage] {
        let words = query.lowercased().split(separator: " ").map(String.init)
        guard !words.isEmpty else { return pages }
        return pages.filter { page in
            let text = (page.title + "\n" + page.plainText).lowercased()
            return words.allSatisfy { text.contains($0) }
        }
    }
}

/// The help window: one, reused, like Get Info's.
@MainActor
enum HelpWindow {
    private static var window: NSWindow?

    static func show(_ page: String? = nil, anchor: String? = nil) {
        let book = HelpBook.shared
        if let page { book.selection = page }
        book.anchor = anchor
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 820, height: 600),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable],
                             backing: .buffered, defer: false)
            w.title = String(localized: "Bamboo Files Help")
            w.isReleasedWhenClosed = false
            w.contentView = NSHostingView(rootView: HelpView().bambooTinted())
            w.setFrameAutosaveName("BambooHelp")
            if !w.setFrameUsingName("BambooHelp") { w.center() }
            window = w
        }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }
}

struct HelpView: View {
    @ObservedObject private var book = HelpBook.shared
    @State private var query = ""

    var body: some View {
        NavigationSplitView {
            List(book.search(query), selection: $book.selection) { page in
                Text(page.title).lineLimit(2).help(page.title).tag(page.id)
            }
            .searchable(text: $query, placement: .sidebar, prompt: "Search Help")
            .navigationSplitViewColumnWidth(min: 200, ideal: 230)
        } detail: {
            if let page = book.page(book.selection) {
                HelpPageView(page: page, query: query)
            } else {
                Text("Choose a topic.").foregroundStyle(.secondary)
            }
        }
        // The title in the toolbar, right of the sidebar. As the window's own title it was
        // squeezed in before the sidebar button ("Bamboo Files H…") and pushed the sidebar's
        // separator away from the sidebar's edge. The window keeps its title for the Window menu.
        .toolbar(removing: .title)
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Text("Bamboo Files Help").font(.headline).lineLimit(1).fixedSize()
            }
            .sharedBackgroundVisibility(.hidden)
        }
        .environment(\.openURL, OpenURLAction { url in
            // A link to another help page.
            if url.scheme == nil, url.pathExtension == "md" {
                book.selection = url.deletingPathExtension().lastPathComponent
                return .handled
            }
            return .systemAction
        })
    }
}

private struct HelpPageView: View {
    let page: HelpPage
    let query: String
    @ObservedObject private var book = HelpBook.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollViewReader { scroller in
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    Text(page.title).font(.largeTitle.bold()).padding(.bottom, 4)
                    ForEach(Array(page.blocks.enumerated()), id: \.offset) { _, block in
                        blockView(block)
                    }
                }
                .textSelection(.enabled)
                .frame(maxWidth: 640, alignment: .leading)
                .padding(28)
                .frame(maxWidth: .infinity, alignment: .leading)
                .id("top")
            }
            .onAppear { jump(scroller) }
            .onChange(of: page.id) { _, _ in jump(scroller) }
            .onChange(of: book.anchor) { _, _ in jump(scroller) }
        }
    }

    private func jump(_ scroller: ScrollViewProxy) {
        DispatchQueue.main.async {
            if let anchor = book.anchor, page.headings.contains(anchor) {
                withAnimation(reduceMotion ? nil : .default) { scroller.scrollTo(anchor, anchor: .top) }
                book.anchor = nil
            } else {
                scroller.scrollTo("top", anchor: .top)
            }
        }
    }

    @ViewBuilder private func blockView(_ block: HelpPage.Block) -> some View {
        switch block {
        case .heading(let level, let text):
            Text(text)
                .font(level <= 2 ? .title2.bold() : .title3.bold())
                .padding(.top, 10)
                .id(text)
        case .paragraph(let text):
            Text(Self.inline(text)).fixedSize(horizontal: false, vertical: true)
        case .bullet(let text):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("•").foregroundStyle(.secondary)
                Text(Self.inline(text)).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.leading, 4)
        case .numbered(let number, let text):
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(verbatim: number).foregroundStyle(.secondary).monospacedDigit()
                Text(Self.inline(text)).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.leading, 4)
        }
    }

    static func inline(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
    }
}

/// The Help menu's search field lists help topics too, as in Apple's apps.
@MainActor
final class HelpSearch: NSObject, @preconcurrency NSUserInterfaceItemSearching {
    static let shared = HelpSearch()

    private struct Hit { let page: String; let heading: String?; let title: String }

    func searchForItems(withSearch searchString: String, resultLimit: Int,
                        matchedItemHandler handleMatchedItems: @escaping ([Any]) -> Void) {
        let query = searchString.lowercased()
        var hits: [Hit] = []
        for page in HelpBook.shared.search(searchString) where page.id != "README" {
            let headings = page.headings.filter { $0.lowercased().contains(query) }
            if headings.isEmpty {
                hits.append(Hit(page: page.id, heading: nil, title: page.title))
            } else {
                hits += headings.map { Hit(page: page.id, heading: $0, title: "\(page.title): \($0)") }
            }
        }
        handleMatchedItems(Array(hits.prefix(resultLimit)))
    }

    func localizedTitles(forItem item: Any) -> [String] {
        [(item as? Hit)?.title ?? ""]
    }

    func performAction(forItem item: Any) {
        guard let hit = item as? Hit else { return }
        HelpWindow.show(hit.page, anchor: hit.heading)
    }

    func showAllHelpTopics(forSearch searchString: String) {
        HelpWindow.show()
    }
}

/// Help menu: the help window, the shortcuts page, and the project on GitHub.
struct HelpCommands: Commands {
    private static let repo = "https://github.com/TursiThePanda/bamboo-files"

    var body: some Commands {
        CommandGroup(replacing: .help) {
            Button("Bamboo Files Help") { HelpWindow.show() }
                .keyboardShortcut("?", modifiers: .command)
            Button("Keyboard Shortcuts") { HelpWindow.show("shortcuts") }
            Divider()
            Button("What's New") { open("/releases") }
            Button("Bamboo Files on GitHub") { open("") }
            Button("Report a Problem…") { open("/issues") }
        }
    }

    private func open(_ path: String) {
        if let url = URL(string: Self.repo + path) { NSWorkspace.shared.open(url) }
    }
}
