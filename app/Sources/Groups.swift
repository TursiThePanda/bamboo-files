import Foundation

/// What a folder can be split into groups by (View > Group By, #231).
enum GroupKey: String, CaseIterable, Identifiable, Codable, Sendable {
    case kind, modified, created, added, size, tags
    var id: String { rawValue }
    var title: String {
        switch self {
        case .kind: return String(localized: "Kind")
        case .modified: return String(localized: "Date Modified")
        case .created: return String(localized: "Date Created")
        case .added: return String(localized: "Date Added")
        case .size: return String(localized: "Size")
        case .tags: return String(localized: "Tags")
        }
    }
}

/// A heading in the list and how many of the items after it belong to it.
struct ItemGroup: Equatable, Sendable {
    let title: String
    let count: Int
}

/// What the split needs to know of an item.
struct GroupFacts: Sendable {
    var isFolder = false
    var kind = ""
    var modified: Date?
    var created: Date?
    var added: Date?
    var size: Int64?
    var tags: [String] = []
}

/// Splits a sorted list into groups. The items keep their order inside a group, so Sort By and Keep
/// Folders on Top work there as they do without groups. "Now" is given, so a test can say what day it is.
struct Grouper {
    let key: GroupKey
    let now: Date
    let calendar: Calendar
    /// The order of the tags in the sidebar, for groups by tag.
    let tagOrder: [String: Int]

    private let today: Date, tomorrow: Date, yesterday: Date, week: Date, month: Date, thisYear: Int
    private let monthNames: [String]

    init(_ key: GroupKey, now: Date = Date(), calendar: Calendar = .current, tagOrder: [String] = []) {
        self.key = key
        self.now = now
        self.calendar = calendar
        self.tagOrder = Dictionary(tagOrder.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        let start = calendar.startOfDay(for: now)
        func days(_ n: Int) -> Date { calendar.date(byAdding: .day, value: n, to: start) ?? start.addingTimeInterval(Double(n) * 86400) }
        today = start
        tomorrow = days(1)
        yesterday = days(-1)
        week = days(-7)
        month = days(-30)
        thisYear = calendar.component(.year, from: now)
        monthNames = calendar.standaloneMonthSymbols
    }

    /// Where a group stands (`rank`, then `name`) and what it is called.
    private struct Bucket: Hashable {
        let rank: Int
        var name = ""
    }

    func split<Item>(_ items: [Item], facts: (Item) -> GroupFacts) -> (items: [Item], groups: [ItemGroup]) {
        var members: [Bucket: [Item]] = [:]
        for item in items { members[bucket(facts(item)), default: []].append(item) }
        let order = members.keys.sorted {
            $0.rank != $1.rank ? $0.rank < $1.rank : $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
        var out: [Item] = []
        out.reserveCapacity(items.count)
        var groups: [ItemGroup] = []
        for bucket in order {
            let list = members[bucket] ?? []
            out += list
            groups.append(ItemGroup(title: title(bucket), count: list.count))
        }
        return (out, groups)
    }

    private static let last = Int.max

    private func bucket(_ item: GroupFacts) -> Bucket {
        switch key {
        // Folders first, then the kinds by name.
        case .kind: return item.isFolder ? Bucket(rank: 0) : Bucket(rank: item.kind.isEmpty ? Self.last : 1, name: item.kind)
        case .modified: return bucket(item.modified)
        case .created: return bucket(item.created)
        case .added: return bucket(item.added)
        case .size:
            if item.isFolder { return Bucket(rank: 0) }
            guard let size = item.size else { return Bucket(rank: Self.last) }
            return Bucket(rank: size >= 1_000_000_000 ? 1 : size >= 100_000_000 ? 2 : size >= 1_000_000 ? 3 : size > 0 ? 4 : 5)
        case .tags:
            // An item stands in the list once, so of several tags the first one counts.
            guard let tag = item.tags.min(by: { (tagOrder[$0] ?? Self.last) < (tagOrder[$1] ?? Self.last) }) else { return Bucket(rank: Self.last) }
            return Bucket(rank: tagOrder[tag] ?? Self.last - 1, name: tag)
        }
    }

    /// Newest first: today, yesterday, the last 7 and 30 days, the months of this year, the years before.
    private func bucket(_ date: Date?) -> Bucket {
        guard let date else { return Bucket(rank: Self.last) }
        if date >= tomorrow { return Bucket(rank: 0) }
        if date >= today { return Bucket(rank: 1) }
        if date >= yesterday { return Bucket(rank: 2) }
        if date >= week { return Bucket(rank: 3) }
        if date >= month { return Bucket(rank: 4) }
        let parts = calendar.dateComponents([.year, .month], from: date)
        let year = parts.year ?? 0
        if year == thisYear { return Bucket(rank: 5 + 12 - (parts.month ?? 0)) }
        return Bucket(rank: 100_000 - year)
    }

    private func title(_ bucket: Bucket) -> String {
        switch key {
        case .kind:
            if bucket.rank == 0 { return String(localized: "Folders", comment: "Heading of a group: the folders") }
            return bucket.name.isEmpty ? String(localized: "Other", comment: "Heading of a group: items of an unknown kind") : bucket.name
        case .size:
            switch bucket.rank {
            case 0: return String(localized: "Folders", comment: "Heading of a group: the folders")
            case 1: return String(localized: "1 GB and More", comment: "Heading of a group of files by size")
            case 2: return String(localized: "100 MB to 1 GB", comment: "Heading of a group of files by size")
            case 3: return String(localized: "1 MB to 100 MB", comment: "Heading of a group of files by size")
            case 4: return String(localized: "Less than 1 MB", comment: "Heading of a group of files by size")
            case 5: return String(localized: "Empty Files", comment: "Heading of a group of files by size: 0 bytes")
            default: return String(localized: "Unknown Size", comment: "Heading of a group of files by size")
            }
        case .tags: return bucket.name.isEmpty ? String(localized: "No Tags", comment: "Heading of a group: items without a tag") : bucket.name
        case .modified, .created, .added:
            switch bucket.rank {
            case 0: return String(localized: "After Today", comment: "Heading of a group of files by date: the date is in the future")
            case 1: return String(localized: "Today", comment: "Heading of a group of files by date")
            case 2: return String(localized: "Yesterday", comment: "Heading of a group of files by date")
            case 3: return String(localized: "Previous 7 Days", comment: "Heading of a group of files by date")
            case 4: return String(localized: "Previous 30 Days", comment: "Heading of a group of files by date")
            case Self.last: return String(localized: "No Date", comment: "Heading of a group of files by date: the date is not known")
            case 5...17:
                let month = 17 - bucket.rank
                guard monthNames.indices.contains(month - 1) else { return "" }
                // "listopad" is a heading here.
                return monthNames[month - 1].prefix(1).localizedUppercase + monthNames[month - 1].dropFirst()
            default: return String(100_000 - bucket.rank)
            }
        }
    }
}

/// The rows of a table whose groups have headings. Every place that has a row number of the table and
/// needs an item asks here: a heading shifts the numbers, and an item taken by the bare number would be
/// the wrong file.
struct GroupedRows: Equatable {
    private(set) var groups: [ItemGroup] = []
    /// The row of each heading, ascending.
    private var headings: [Int] = []
    let itemCount: Int

    init(itemCount: Int = 0, groups: [ItemGroup] = []) {
        self.itemCount = itemCount
        // Groups of another list are worse than none.
        guard groups.reduce(0, { $0 + $1.count }) == itemCount else { return }
        self.groups = groups
        var row = 0
        for group in groups {
            headings.append(row)
            row += group.count + 1
        }
    }

    var count: Int { itemCount + headings.count }

    /// How many headings stand at or above the row.
    private func headingsUpTo(_ row: Int) -> Int {
        var low = 0, high = headings.count
        while low < high {
            let middle = (low + high) / 2
            if headings[middle] <= row { low = middle + 1 } else { high = middle }
        }
        return low
    }

    /// The group whose heading the row is.
    func heading(at row: Int) -> ItemGroup? {
        let n = headingsUpTo(row)
        return n > 0 && headings[n - 1] == row ? groups[n - 1] : nil
    }

    /// The place in the list of the item in this row; nil for a heading and outside the table.
    func item(at row: Int) -> Int? {
        guard row >= 0, row < count else { return nil }
        let n = headingsUpTo(row)
        return n > 0 && headings[n - 1] == row ? nil : row - n
    }

    /// The row of an item.
    func row(of item: Int) -> Int {
        guard !headings.isEmpty else { return item }
        // The k-th heading (from 0) has headings[k] - k items above it.
        var low = 0, high = headings.count
        while low < high {
            let middle = (low + high) / 2
            if headings[middle] - middle <= item { low = middle + 1 } else { high = middle }
        }
        return item + low
    }
}

/// Where an arrow key goes in a grid. With groups every group starts a new line, and its last line may
/// be short; the arrow then takes the last item of that line.
enum GridStep {
    enum Direction { case back, on, lineUp, lineDown }

    static func next(from index: Int, _ direction: Direction, perLine: Int, count: Int, groups: [ItemGroup] = []) -> Int {
        guard count > 0 else { return 0 }
        guard index >= 0 else { return 0 }
        let perLine = max(1, perLine)
        switch direction {
        case .back: return max(0, index - 1)
        case .on: return min(count - 1, index + 1)
        case .lineUp, .lineDown: break
        }
        var starts: [Range<Int>] = []
        var from = 0
        for size in groups.isEmpty ? [count] : groups.map(\.count) {
            starts.append(from..<from + size)
            from += size
        }
        guard let here = starts.firstIndex(where: { $0.contains(index) }) else { return min(max(0, index), count - 1) }
        let group = starts[here], column = (index - group.lowerBound) % perLine
        if direction == .lineDown {
            if index + perLine < group.upperBound { return index + perLine }
            let lineStart = index - column
            // A shorter last line below: its last item.
            if lineStart + perLine < group.upperBound { return group.upperBound - 1 }
            guard here + 1 < starts.count else { return groups.isEmpty ? count - 1 : index }
            return min(starts[here + 1].lowerBound + column, starts[here + 1].upperBound - 1)
        }
        if index - perLine >= group.lowerBound { return index - perLine }
        guard here > 0 else { return groups.isEmpty ? 0 : index }
        let above = starts[here - 1]
        let lastLine = above.lowerBound + (above.count - 1) / perLine * perLine
        return min(lastLine + column, above.upperBound - 1)
    }
}
