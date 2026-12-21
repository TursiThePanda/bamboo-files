import SwiftUI

extension View {
    /// The path bar's width as the two-pane header's ViewThatFits sees it: a fixed ideal (140 pt), whatever
    /// the bar shows. Breadcrumbs ask for little, but a text field asks for its text's width, so ⌘L or ⌘F
    /// made the row too wide, ViewThatFits chose another row, and that row's bar was not editing: the field vanished.
    func addressBarWidth() -> some View {
        frame(minWidth: 140, idealWidth: 140)
    }
}
