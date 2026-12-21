import AppKit
import SwiftUI

// The ideal width of a header row must not change when the path bar turns from breadcrumbs into a text field
// (⌘L) or a search field (⌘F), whatever the text: else ViewThatFits picks another row and the field is lost.
// Stand-ins for PathBar's content with the same sizing as the real ones (a field asks for its text's width).

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("FAIL: \(message)\n".utf8))
    exit(1)
}

@MainActor func idealWidth<V: View>(_ view: V) -> CGFloat {
    NSHostingView(rootView: view).fittingSize.width
}

struct Row: View {
    let content: AnyView
    let fixed: Bool
    var body: some View {
        HStack(spacing: 8) {
            Color.clear.frame(width: 90, height: 20)
            if fixed {
                content.frame(maxWidth: .infinity, alignment: .leading).addressBarWidth()
            } else {
                content.frame(maxWidth: .infinity, alignment: .leading).frame(minWidth: 140)
            }
        }
    }
}

struct Field: View {
    @State var text: String
    var body: some View { TextField("Path", text: $text).textFieldStyle(.plain) }
}

@MainActor func run() {
    let crumbs = AnyView(HStack { Text("~"); Text("Documents") }.frame(width: 60))
    let base = idealWidth(Row(content: crumbs, fixed: true))
    for n in [0, 27, 64, 200] {
        let text = String(repeating: "a", count: n)
        let field = idealWidth(Row(content: AnyView(Field(text: text)), fixed: true))
        if field != base { fail("row ideal width \(field) with a \(n)-character field, \(base) with breadcrumbs") }
    }
    // The check must be able to fail: without the fixed ideal width a long field makes the row wider.
    let old = idealWidth(Row(content: AnyView(Field(text: String(repeating: "a", count: 64))), fixed: false))
    if old <= base { fail("control: the old sizing did not widen the row (\(old) vs \(base)); the test measures nothing") }
    print("address width tests passed")
}

MainActor.assumeIsolated { run() }
