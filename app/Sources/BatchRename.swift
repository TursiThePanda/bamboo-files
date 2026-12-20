import AppKit
import ImageIO
import SwiftUI

/// Batch rename (File > Rename…, ⇧F2, or F2 with several items selected): a list of steps
/// applied in order to every selected name, with a live preview of the result.
///
/// The extension is left alone unless "Change extensions too" is on, which is off again every
/// time the sheet opens: changing an extension does not convert a file. Numbering follows the
/// folder's current sort order. The whole batch is one Edit > Undo step, and names may swap
/// (a→b, b→a): a file whose new name another one still has gets a temporary name first.

enum BatchRename {
    /// What is wrong with a new name. Any of these keeps the Rename button off.
    enum Issue: Equatable {
        case empty, slash, tooLong, duplicate, exists, hidden

        var message: String {
            switch self {
            case .empty: String(localized: "The name is empty.")
            case .slash: String(localized: "A name cannot contain “/” or “:”.")
            case .tooLong: String(localized: "The name is too long.")
            case .duplicate: String(localized: "Another selected item gets the same name.")
            case .exists: String(localized: "An item with this name is already in the folder.")
            case .hidden: String(localized: "A name that starts with “.” hides the item.")
            }
        }
    }

    struct Row: Identifiable {
        let item: FileItem
        let newName: String
        let issue: Issue?
        var id: URL { item.url }
        var changes: Bool { newName != item.name }
    }

    // MARK: Names

    /// Steps ready to run: each regular expression compiled once for all the names, and steps
    /// whose expression does not compile left out.
    struct Prepared {
        let steps: [(step: RenameStep, expression: NSRegularExpression?)]
        init(_ steps: [RenameStep]) {
            self.steps = steps.compactMap { step in
                if step.kind == .replace, step.regex, !step.find.isEmpty {
                    guard let re = step.expression else { return nil }
                    return (step, re)
                }
                return (step, nil)
            }
        }
    }

    static func newName(_ item: FileItem, index: Int, prepared: Prepared, extensions: Bool, taken: Date?) -> String {
        let splits = !extensions && !item.isDirectory
        let ext = splits ? (item.name as NSString).pathExtension : ""
        var base = ext.isEmpty ? item.name : (item.name as NSString).deletingPathExtension
        for (step, expression) in prepared.steps {
            base = apply(step, expression, to: base, item: item, index: index, taken: taken)
        }
        return ext.isEmpty ? base : base + "." + ext
    }

    private static func apply(_ step: RenameStep, _ expression: NSRegularExpression?, to base: String, item: FileItem,
                              index: Int, taken: Date?) -> String {
        switch step.kind {
        case .replace:
            guard !step.find.isEmpty else { return base }
            if let expression {
                return expression.stringByReplacingMatches(in: base, range: NSRange(base.startIndex..., in: base), withTemplate: step.replacement)
            }
            return base.replacingOccurrences(of: step.find, with: step.replacement, options: step.matchCase ? [] : .caseInsensitive)
        case .number:
            // Any start and step can be typed: past Int's range the name is left as it is.
            let (product, over1) = index.multipliedReportingOverflow(by: step.increment)
            let (value, over2) = step.start.addingReportingOverflow(product)
            guard !over1, !over2 else { return base }
            let digits = String(value.magnitude)
            let padded = String(repeating: "0", count: max(0, min(step.digits, 20) - digits.count)) + digits
            return place(value < 0 ? "-" + padded : padded, in: base, step)
        case .date:
            let date: Date? = switch step.dateSource {
            case .taken: taken ?? item.modified
            case .modified: item.modified
            case .created: item.created
            }
            guard let date else { return base }
            return place(format(date, step.dateStyle), in: base, step)
        case .letterCase:
            switch step.letterCase {
            case .lower: return base.lowercased(with: .current)
            case .upper: return base.uppercased(with: .current)
            case .title: return base.capitalized(with: .current)
            case .sentence:
                let lower = base.lowercased(with: .current)
                guard let first = lower.firstIndex(where: \.isLetter) else { return lower }
                return lower.replacingCharacters(in: first...first, with: lower[first...first].uppercased(with: .current))
            }
        case .text:
            return step.atStart ? step.text + base : base + step.text
        }
    }

    private static func place(_ value: String, in base: String, _ step: RenameStep) -> String {
        switch step.place {
        case .before: value + step.separator + base
        case .after: base + step.separator + value
        case .instead: value
        }
    }

    /// Dates in names use dots for the time: a colon shows as “/” in Finder.
    static func format(_ date: Date, _ style: RenameStep.DateStyle) -> String {
        formatters[style]!.string(from: date)
    }

    /// Made once: a formatter per name and per redraw made a long list slow to type in.
    private static let formatters: [RenameStep.DateStyle: DateFormatter] = {
        var all: [RenameStep.DateStyle: DateFormatter] = [:]
        for style in RenameStep.DateStyle.allCases {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.dateFormat = switch style {
            case .day: "yyyy-MM-dd"
            case .compact: "yyyyMMdd"
            case .dayTime: "yyyy-MM-dd HH.mm.ss"
            case .compactTime: "yyyyMMdd_HHmmss"
            }
            all[style] = f
        }
        return all
    }()

    /// The new names with what is wrong with each. Names are compared without regard to case,
    /// as APFS and HFS+ do by default; a name only changing its case is fine.
    static func rows(_ items: [FileItem], steps: [RenameStep], extensions: Bool, taken: [URL: Date], others: Set<String>) -> [Row] {
        let prepared = Prepared(steps)
        let names = items.enumerated().map { index, item in
            newName(item, index: index, prepared: prepared, extensions: extensions, taken: taken[item.url])
        }
        var counts: [String: Int] = [:]
        for name in names { counts[name.lowercased(), default: 0] += 1 }
        return zip(items, names).map { item, name in
            let issue: Issue? =
                name.isEmpty || name == "." || name == ".." ? .empty
                : name.contains("/") || name.contains(":") ? .slash
                : name.utf8.count > 255 ? .tooLong
                : counts[name.lowercased(), default: 0] > 1 ? .duplicate
                : others.contains(name.lowercased()) ? .exists
                // A leading dot hides the item in Finder and here; a name that had one may keep it.
                : name.hasPrefix(".") && !item.name.hasPrefix(".") ? .hidden
                : nil
            return Row(item: item, newName: name, issue: issue)
        }
    }

    /// Names in the folder that are not being renamed, lower-cased.
    nonisolated static func otherNames(in folder: URL, except names: [String]) -> Set<String> {
        let mine = Set(names.map { $0.lowercased() })
        let all = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return Set(all.map { $0.lowercased() }).subtracting(mine)
    }

    /// When each photo was taken, from its EXIF data. Reads only the headers.
    nonisolated static func takenDates(_ urls: [URL]) -> [URL: Date] {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy:MM:dd HH:mm:ss"
        var dates: [URL: Date] = [:]
        for url in urls {
            guard let props = DecoderClient.imageInfo(url),
                  let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any],
                  let text = (exif[kCGImagePropertyExifDateTimeOriginal] ?? exif[kCGImagePropertyExifDateTimeDigitized]) as? String,
                  let date = f.date(from: text) else { continue }
            dates[url] = date
        }
        return dates
    }

    // MARK: Renaming

    /// Renames the changed rows as one undo step and returns the new URLs of every row.
    /// The renaming itself runs off the main thread: thousands of items on a share take a while,
    /// and a frozen window is when people force-quit, in the middle of the batch.
    @MainActor
    static func perform(_ rows: [Row]) async -> [URL] {
        let steps = rows.filter(\.changes).map {
            FileUndo.Step(from: $0.item.url, to: $0.item.url.deletingLastPathComponent().appendingPathComponent($0.newName))
        }
        let result = (try? await offMain { FileUndo.moveAll(steps) }) ?? FileUndo.MoveResult()
        let done = result.done + result.elsewhere
        FileUndo.renamed(done, action: String(localized: "Rename", comment: "Undo action name (Edit > Undo Rename)"))
        if !result.elsewhere.isEmpty { FileUndo.reportElsewhere(result.elsewhere) }
        if done.count < steps.count {
            let failed = steps.count - done.count
            Alerts.error(String(localized: "Items that could not be renamed: \(failed)"),
                         detail: String(localized: "They were moved or deleted, or something else took their new name."))
        }
        let moved = Dictionary(uniqueKeysWithValues: done.map { ($0.from, $0.to) })
        return rows.map { moved[$0.item.url] ?? $0.item.url }
    }

    /// Last steps used, kept between sheets.
    static var savedSteps: [RenameStep] {
        get {
            guard let data = UserDefaults.standard.data(forKey: "batchRenameSteps"),
                  let steps = try? JSONDecoder().decode([RenameStep].self, from: data), !steps.isEmpty else {
                return [RenameStep(kind: .replace)]
            }
            return steps
        }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: "batchRenameSteps") }
    }
}

/// What the sheet renames: the selection of one tab, in the tab's order.
struct BatchRenameRequest: Identifiable {
    let id = UUID()
    let tab: TabModel
    let items: [FileItem]
}

/// The questions of the Rules menu: a name to save under, a new name, replacing a rule.
@MainActor
enum RenameRulePrompt {
    /// Asks for a name and saves the steps under it; replacing a rule of that name asks first.
    static func save(steps: [RenameStep], store: RenameRuleStore) {
        var name = ""
        while true {
            guard let given = askName(String(localized: "Save the steps as"),
                                      detail: String(localized: "Pick the rule from the Rules menu next time."),
                                      button: String(localized: "Save"), initial: name) else { return }
            name = given
            if store.rule(named: name) != nil {
                let alert = NSAlert()
                alert.messageText = String(localized: "A rule named “\(name)” already exists", comment: "%@ is the name of a saved rename rule")
                alert.informativeText = String(localized: "Replace its steps with the current ones?")
                alert.addButton(withTitle: String(localized: "Replace"))
                alert.addButton(withTitle: String(localized: "Cancel"))
                if alert.runModal() != .alertFirstButtonReturn { continue }
            }
            store.save(name: name, steps: steps)
            return
        }
    }

    /// A saved rule cannot be brought back: ask first, with Cancel as the default.
    static func confirmDelete(_ rule: RenameRule, store: RenameRuleStore) {
        let alert = NSAlert()
        alert.messageText = String(localized: "Delete the rule “\(rule.name)”?", comment: "%@ is the name of a saved rename rule")
        alert.informativeText = String(localized: "This cannot be undone.")
        alert.addButton(withTitle: String(localized: "Delete", comment: "Button that deletes files"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.assignKeys(returnButton: nil, cancel: 1)
        alert.buttons[0].hasDestructiveAction = true
        if alert.runModal() == .alertFirstButtonReturn { store.remove(rule.id) }
    }

    static func rename(_ rule: RenameRule, store: RenameRuleStore) {
        var name = rule.name
        while let given = askName(String(localized: "Rename the rule “\(rule.name)”", comment: "%@ is the name of a saved rename rule"),
                                  detail: nil, button: String(localized: "Rename"), initial: name) {
            if store.rename(rule.id, to: given) { return }
            name = given
            let alert = NSAlert()
            alert.messageText = String(localized: "A rule named “\(given)” already exists", comment: "%@ is the name of a saved rename rule")
            alert.addButton(withTitle: String(localized: "OK"))
            alert.runModal()
        }
    }

    /// A name typed in a dialog; nil when cancelled or left blank.
    private static func askName(_ message: String, detail: String?, button: String, initial: String) -> String? {
        let alert = NSAlert()
        alert.messageText = message
        if let detail { alert.informativeText = detail }
        alert.addButton(withTitle: button)
        alert.addButton(withTitle: String(localized: "Cancel"))
        let field = NSTextField(string: initial)
        field.frame = NSRect(x: 0, y: 0, width: 280, height: 24)
        alert.accessoryView = field
        alert.layout()
        alert.window.initialFirstResponder = field
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? nil : name
    }
}

// MARK: - Sheet

struct BatchRenameSheet: View {
    let request: BatchRenameRequest
    let close: () -> Void

    @State private var steps = BatchRename.savedSteps
    @State private var extensions = false
    @State private var taken: [URL: Date] = [:]
    @State private var others: Set<String> = []
    /// Dates taken are read when the sheet opens; until then a date step would use the wrong date.
    @State private var datesRead = false
    /// The folder's other names are read when the sheet opens too; until then a clash with one
    /// of them would show only as an alert after renaming, not as the red mark.
    @State private var othersRead = false
    /// The files are being renamed.
    @State private var working = false
    @ObservedObject private var tint = IconTint.shared
    @ObservedObject private var rules = RenameRuleStore.shared

    private var rows: [BatchRename.Row] {
        BatchRename.rows(request.items, steps: steps, extensions: extensions, taken: taken, others: others)
    }

    var body: some View {
        let rows = rows
        let problems = rows.compactMap(\.issue)
        let changing = rows.filter(\.changes).count
        let stepProblem = steps.contains { $0.problem != nil }
        let readingDates = !datesRead && steps.contains { $0.kind == .date && $0.dateSource == .taken }
        let waiting = readingDates || !othersRead
        VStack(alignment: .leading, spacing: 14) {
            Text("Rename \(request.items.count) Items").font(.headline)
            stepList
            preview(rows)
            Toggle("Change extensions too", isOn: $extensions)
                .help("Changing an extension does not convert a file. Off again every time.")
            HStack {
                summary(problems: problems, changing: changing)
                Spacer()
                if readingDates { ProgressView().controlSize(.small).help("Reading when the pictures were taken…") }
                else if working { ProgressView().controlSize(.small) }
                Button("Cancel", role: .cancel) { close() }
                    .keyboardShortcut(.cancelAction)
                    .disabled(working)
                Button("Rename") {
                    working = true
                    Task {
                        let urls = await BatchRename.perform(rows)
                        let tab = request.tab
                        close()
                        tab.selection = Set(urls)
                        tab.reload()
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!problems.isEmpty || changing == 0 || stepProblem || waiting || working)
            }
        }
        .padding(20)
        // Resizable, for long names and many steps.
        .frame(minWidth: 900, idealWidth: 900, maxWidth: .infinity, minHeight: 560, idealHeight: 620, maxHeight: .infinity)
        .task {
            let folder = request.tab.url, items = request.items, names = items.map(\.name)
            others = (try? await offMain { BatchRename.otherNames(in: folder, except: names) }) ?? []
            othersRead = true
            let pictures = items.filter { ImageViewer.isImage($0) }.map(\.url)
            taken = (try? await offMainBlocking { BatchRename.takenDates(pictures) }) ?? [:]
            datesRead = true
        }
        .onChange(of: steps) { _, new in BatchRename.savedSteps = new }
    }

    // MARK: Steps

    private var stepList: some View {
        VStack(alignment: .leading, spacing: 8) {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach($steps) { $step in
                        let i = steps.firstIndex { $0.id == step.id } ?? 0
                        StepRow(step: $step, removable: steps.count > 1,
                                moveUp: i > 0 ? { steps.swapAt(i, i - 1) } : nil,
                                moveDown: i < steps.count - 1 ? { steps.swapAt(i, i + 1) } : nil) {
                            steps.removeAll { $0.id == step.id }
                        }
                    }
                }
                .padding(10)
            }
            .frame(minHeight: 70, maxHeight: 190)
            .fixedSize(horizontal: false, vertical: true)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
            HStack {
                Menu {
                    ForEach(RenameStep.Kind.allCases, id: \.self) { kind in
                        Button(StepRow.title(kind)) { steps.append(RenameStep(kind: kind)) }
                    }
                } label: {
                    Label("Add Step", systemImage: "plus")
                }
                .fixedSize()
                rulesMenu
            }
        }
    }

    /// Steps kept under a name: save the current ones, pick a saved set, rename or delete one.
    private var rulesMenu: some View {
        Menu {
            Button("Save Steps as…") { RenameRulePrompt.save(steps: steps, store: rules) }
                .disabled(steps.isEmpty)
            if !rules.items.isEmpty {
                Divider()
                ForEach(rules.items) { rule in
                    // Fresh ids: the same rule can be added to the list again and again.
                    Button(rule.name) {
                        steps = rule.steps.map { var step = $0; step.id = UUID(); return step }
                    }
                }
                Divider()
                Menu("Rename Rule") {
                    ForEach(rules.items) { rule in
                        Button(rule.name) { RenameRulePrompt.rename(rule, store: rules) }
                    }
                }
                Menu("Delete Rule") {
                    ForEach(rules.items) { rule in
                        Button(rule.name, role: .destructive) { RenameRulePrompt.confirmDelete(rule, store: rules) }
                    }
                }
            }
        } label: {
            Label("Rules", systemImage: "list.bullet.rectangle")
        }
        .fixedSize()
        .help("Keep the steps under a name and pick them again next time.")
    }

    // MARK: Preview

    private func preview(_ rows: [BatchRename.Row]) -> some View {
        Table(rows) {
            TableColumn("Name") { row in
                Text(verbatim: row.item.name).lineLimit(1).truncationMode(.middle)
            }
            TableColumn("New Name") { row in
                HStack(spacing: 4) {
                    if row.issue != nil {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
                    }
                    highlighted(row).lineLimit(1).truncationMode(.middle)
                        .foregroundStyle(row.issue == nil ? Color.primary : Color.red)
                        .layoutPriority(1)
                    // What is wrong, on the row itself and not only in a tooltip.
                    if let issue = row.issue {
                        Text(issue.message).font(.caption).foregroundStyle(.red).lineLimit(1)
                    }
                }
                .help(row.issue?.message ?? row.newName)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(row.issue.map { "\(row.newName). \($0.message)" } ?? row.newName)
            }
        }
        .frame(maxHeight: .infinity)
    }

    /// The new name with the part that differs from the old one in the theme colour.
    private func highlighted(_ row: BatchRename.Row) -> Text {
        let old = Array(row.item.name), new = Array(row.newName)
        guard row.changes, row.issue == nil else { return Text(verbatim: row.newName) }
        var prefix = 0
        while prefix < min(old.count, new.count), old[prefix] == new[prefix] { prefix += 1 }
        var suffix = 0
        while suffix < min(old.count, new.count) - prefix, old[old.count - 1 - suffix] == new[new.count - 1 - suffix] { suffix += 1 }
        guard prefix < new.count - suffix else { return Text(verbatim: row.newName) }
        let head = String(new[..<prefix]), middle = String(new[prefix..<(new.count - suffix)]), tail = String(new[(new.count - suffix)...])
        let changed = Text(verbatim: middle).foregroundStyle(Color(nsColor: tint.color)).bold()
        return Text("\(Text(verbatim: head))\(changed)\(Text(verbatim: tail))")
    }

    @ViewBuilder
    private func summary(problems: [BatchRename.Issue], changing: Int) -> some View {
        if let stepProblem = steps.compactMap(\.problem).first {
            Label(stepProblem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
        } else if let first = problems.first {
            Label(problems.count == 1 ? first.message : String(localized: "Problems: \(problems.count). \(first.message)"),
                  systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
        } else {
            Text("Names that change: \(changing) of \(request.items.count)").foregroundStyle(.secondary)
        }
    }
}

/// One step's controls.
private struct StepRow: View {
    @Binding var step: RenameStep
    let removable: Bool
    let moveUp: (() -> Void)?
    let moveDown: (() -> Void)?
    let remove: () -> Void

    static func title(_ kind: RenameStep.Kind) -> String {
        switch kind {
        case .replace: String(localized: "Find and Replace")
        case .number: String(localized: "Number")
        case .date: String(localized: "Date")
        case .letterCase: String(localized: "Letter Case")
        case .text: String(localized: "Add Text")
        }
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Picker("Kind of Step", selection: $step.kind) {
                ForEach(RenameStep.Kind.allCases, id: \.self) { Text(Self.title($0)).tag($0) }
            }
            .labelsHidden()
            // As wide as its longest title: a fixed 150 pt cut the German "Suchen und ersetzen".
            .fixedSize()
            .frame(minWidth: 150, alignment: .leading)
            controls
            Spacer(minLength: 0)
            // Steps run from the top down, so their order matters.
            // The symbols alone are 12 × 7 pt, too small to hit: each button gets a square to click.
            Button { moveUp?() } label: { Image(systemName: "chevron.up").frame(width: 22, height: 22).contentShape(Rectangle()) }
                .buttonStyle(.borderless)
                .help("Move Step Up")
                .accessibilityLabel("Move Step Up")
                .disabled(moveUp == nil)
            Button { moveDown?() } label: { Image(systemName: "chevron.down").frame(width: 22, height: 22).contentShape(Rectangle()) }
                .buttonStyle(.borderless)
                .help("Move Step Down")
                .accessibilityLabel("Move Step Down")
                .disabled(moveDown == nil)
            Button(action: remove) { Image(systemName: "minus.circle").frame(width: 22, height: 22).contentShape(Rectangle()) }
                .buttonStyle(.borderless)
                .help("Remove Step")
                .accessibilityLabel("Remove Step")
                .disabled(!removable)
        }
    }

    @ViewBuilder
    private var controls: some View {
        switch step.kind {
        case .replace:
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    TextField("Find", text: $step.find).frame(width: 170).accessibilityLabel("Find")
                    TextField("Replace with", text: $step.replacement).frame(width: 170).accessibilityLabel("Replace with")
                }
                HStack(spacing: 14) {
                    Toggle("Match case", isOn: $step.matchCase).fixedSize()
                    Toggle("Regular expression", isOn: $step.regex).fixedSize()
                        .help("Groups in the pattern can be used as $1, $2 in the replacement.")
                }
            }
        case .number:
            // Two lines: with the placement and the separator beside them the row was wider than the sheet.
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Start").fixedSize()
                    TextField("Start", value: $step.start, format: .number).labelsHidden().frame(width: 50).accessibilityLabel("Start")
                    Text("Step", comment: "Batch rename: how much the number grows from one item to the next").fixedSize()
                    TextField("Increment", value: $step.increment, format: .number).labelsHidden().frame(width: 40).accessibilityLabel("Increment")
                    Picker("Digits", selection: $step.digits) {
                        ForEach(1...6, id: \.self) { Text(String(repeating: "0", count: $0 - 1) + "1").tag($0) }
                    }
                    .fixedSize()
                }
                placement
            }
        case .date:
            HStack {
                Picker("Date", selection: $step.dateSource) {
                    Text("Taken").tag(RenameStep.DateSource.taken)
                    Text("Modified").tag(RenameStep.DateSource.modified)
                    Text("Created").tag(RenameStep.DateSource.created)
                }
                .labelsHidden()
                .fixedSize()
                .help("Pictures without a date taken use the date modified.")
                Picker("Format", selection: $step.dateStyle) {
                    ForEach(RenameStep.DateStyle.allCases, id: \.self) { Text(BatchRename.format(.now, $0)).tag($0) }
                }
                .labelsHidden()
                .fixedSize()
                placement
            }
        case .letterCase:
            Picker("Case", selection: $step.letterCase) {
                Text("lower case").tag(RenameStep.LetterCase.lower)
                Text("UPPER CASE").tag(RenameStep.LetterCase.upper)
                Text("Every Word Capitalised").tag(RenameStep.LetterCase.title)
                Text("First letter capitalised").tag(RenameStep.LetterCase.sentence)
            }
            .labelsHidden()
            .fixedSize()
        case .text:
            HStack {
                TextField("Text", text: $step.text).frame(width: 200).accessibilityLabel("Text")
                Picker("Where", selection: $step.atStart) {
                    Text("At the end").tag(false)
                    Text("At the start").tag(true)
                }
                .labelsHidden()
                .fixedSize()
            }
        }
    }

    private var placement: some View {
        HStack {
            Picker("Where", selection: $step.place) {
                Text("After the name").tag(RenameStep.Place.after)
                Text("Before the name").tag(RenameStep.Place.before)
                Text("Instead of the name").tag(RenameStep.Place.instead)
            }
            .labelsHidden()
            .fixedSize()
            if step.place != .instead {
                // The usual separator is a space, which shows as an empty field: it needs its name beside it.
                Text("Separator").fixedSize()
                TextField("Separator", text: $step.separator, prompt: Text("none"))
                    .labelsHidden()
                    .frame(width: 44)
                    .help("Separator")
                    .accessibilityLabel("Separator")
            }
        }
    }
}
