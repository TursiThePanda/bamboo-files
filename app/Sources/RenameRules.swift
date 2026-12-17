import Foundation

/// One step of a batch rename. All kinds share one struct so the list can be saved as it is.
struct RenameStep: Codable, Identifiable, Equatable {
    enum Kind: String, Codable, CaseIterable { case replace, number, date, letterCase, text }
    enum Place: String, Codable, CaseIterable { case before, after, instead }
    enum DateSource: String, Codable, CaseIterable { case taken, modified, created }
    enum DateStyle: String, Codable, CaseIterable { case day, compact, dayTime, compactTime }
    enum LetterCase: String, Codable, CaseIterable { case lower, upper, title, sentence }

    var id = UUID()
    var kind: Kind
    // Find and replace
    var find = ""
    var replacement = ""
    var matchCase = false
    var regex = false
    // Number and date
    var start = 1
    var increment = 1
    var digits = 3
    var place = Place.after
    var separator = " "
    var dateSource = DateSource.taken
    var dateStyle = DateStyle.day
    // Letter case
    var letterCase = LetterCase.lower
    // Add text
    var text = ""
    var atStart = false

    init(kind: Kind) {
        self.kind = kind
        if kind == .date { place = .before }
    }

    /// The step's regular expression, nil when it has none or it does not compile.
    var expression: NSRegularExpression? {
        guard kind == .replace, regex, !find.isEmpty else { return nil }
        return try? NSRegularExpression(pattern: find, options: matchCase ? [] : .caseInsensitive)
    }

    /// Why this step cannot run, for a regular expression that does not compile.
    var problem: String? {
        guard kind == .replace, regex, !find.isEmpty else { return nil }
        return expression == nil ? String(localized: "This is not a valid regular expression.") : nil
    }
}

/// A set of batch rename steps kept under a name of the person's choosing.
struct RenameRule: Identifiable, Codable, Equatable {
    var id = UUID()
    var name: String
    var steps: [RenameStep]
}

/// The named rules of the batch rename sheet (its Rules menu): a list the person builds up, local
/// to this Mac (UserDefaults), kept with the same SavedList as favourites and saved searches.
/// The steps last used are kept apart, as before (BatchRename.savedSteps).
final class RenameRuleStore: ObservableObject {
    static let key = "batchRenameRules"

    @Published var items: [RenameRule] { didSet { writer.save(items) } }

    private let writer: SavedList.Writer<RenameRule>

    init(defaults: UserDefaults = .standard, askStartOver: (() -> Bool)? = nil) {
        let saved = SavedList.load(RenameRule.self, key: Self.key, defaults: defaults)
        writer = SavedList.Writer(key: Self.key, base: saved ?? [], defaults: defaults, askStartOver: askStartOver)
        items = saved ?? []
    }

    /// The rule with this name, compared without regard to case.
    func rule(named name: String) -> RenameRule? {
        let name = Self.clean(name)
        return items.first { $0.name.compare(name, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }
    }

    /// Saves the steps under the name; a rule with that name gets the new steps. Nil when the
    /// name is blank or there are no steps.
    @discardableResult
    func save(name: String, steps: [RenameStep]) -> RenameRule? {
        let name = Self.clean(name)
        guard !name.isEmpty, !steps.isEmpty else { return nil }
        if let existing = rule(named: name), let i = items.firstIndex(where: { $0.id == existing.id }) {
            items[i].steps = steps
            return items[i]
        }
        let rule = RenameRule(name: name, steps: steps)
        items.append(rule)
        return rule
    }

    /// False when the name is blank or another rule has it.
    @discardableResult
    func rename(_ id: RenameRule.ID, to name: String) -> Bool {
        let name = Self.clean(name)
        guard let i = items.firstIndex(where: { $0.id == id }), !name.isEmpty else { return false }
        if let other = rule(named: name), other.id != id { return false }
        items[i].name = name
        return true
    }

    func remove(_ id: RenameRule.ID) { items.removeAll { $0.id == id } }

    private static func clean(_ name: String) -> String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
}
