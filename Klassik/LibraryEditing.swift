import Foundation
import Observation

/// A setting that the edit sheet offers for a row, in the order the sheet lists them.
enum LibraryEditField: String, CaseIterable, Hashable, Sendable {
    case source, filter, sort, form, count, page

    var title: String {
        switch self {
        case .source: L("Source")
        case .filter: L("Filter")
        case .sort: L("Sort")
        case .form: L("Form")
        case .count: L("Count")
        case .page: L("Page")
        }
    }
}

/// One value of a setting. The id is what `choose` takes.
struct LibraryChoice: Identifiable, Equatable, Sendable {
    var id: String
    var title: String
    var isCurrent: Bool
}

/// A link that the settings of a link list offer. The raw value is the stored name. A stored setup can hold other
/// names, such as Works and Playlists of an older build: no tile and no line shows them.
enum LibraryLink: String, CaseIterable, Identifiable, Sendable {
    case composers, performers, albums, genres, roles, favourites

    var id: Self { self }

    var title: String {
        switch self {
        case .composers: L("Composers")
        case .performers: L("Performers")
        case .albums: L("Albums")
        case .genres: L("Genres")
        case .roles: L("Roles")
        case .favourites: L("Favourites")
        }
    }
}

extension LibraryRowSetup {
    // MARK: Links

    /// The links in the order of the settings. An unchecked link keeps its place. Until the first edit of the links,
    /// the checked ones come first.
    var offeredLinks: [LibraryLink] { everyLink.compactMap(LibraryLink.init(rawValue:)) }

    func isChecked(_ link: LibraryLink) -> Bool { links.contains(link.rawValue) }

    /// Checks or unchecks a link. The tab shows the checked ones in the order of the settings.
    mutating func toggle(_ link: LibraryLink) {
        let order = everyLink
        let wasChecked = isChecked(link)
        links = order.filter { $0 == link.rawValue ? !wasChecked : links.contains($0) }
        linkOrder = order
    }

    /// Moves a link as `onMove` of the settings list says.
    mutating func moveLinks(fromOffsets source: IndexSet, toOffset destination: Int) {
        let order = everyLink.moved(
            fromOffsets: source, toOffset: destination, among: offeredLinks.map(\.rawValue))
        links = order.filter { links.contains($0) }
        linkOrder = order
    }

    /// Every stored and every offered name. A name that this build does not offer keeps its place, so that an edit
    /// never drops it. The checked links decide the tab, so an order that contradicts them does not count.
    private var everyLink: [String] {
        let kept = linkOrder.flatMap { order in order.filter { links.contains($0) } == links ? order : nil }
        var seen = Set<String>()
        return ((kept ?? links) + LibraryLink.allCases.map(\.rawValue)).filter { seen.insert($0).inserted }
    }

    // MARK: Settings

    /// The kinds that Add row offers, in order. A saved search waits for its own work (Flo 2026-11-27).
    static let addable: [LibraryRowKind] = [
        .pick, .composers, .performers, .recordings, .albums, .favourites, .added, .heard, .links, .iphone,
    ]

    /// These kinds take their kind from Source: the listener turns a Composers row into an Albums row.
    private static let unitKinds: [LibraryRowKind] = [.composers, .performers, .recordings, .albums]

    private var isPeople: Bool { kind == .composers || kind == .performers }

    /// The settings that exist for the row. A link list sets its links elsewhere, a Daily pick draws from the
    /// whole library. Page shows only where the title's page offers more than one form.
    var fields: [LibraryEditField] {
        switch kind {
        case .pick: [.source]
        case .links: []
        default: LibraryEditField.allCases.filter { $0 != .page || pageForms.count > 1 }
        }
    }

    /// The forms of the list page that the title opens, its standard form first.
    var pageForms: [ListPageForm] {
        switch kind {
        case .composers: ListPageKind.composers.forms
        case .performers: ListPageKind.performers.forms
        case .albums, .added: ListPageKind.albums.forms
        case .recordings, .heard, .saved, .iphone: ListPageKind.recordings.forms
        case .favourites: ListPageKind.favourites.forms
        case .pick, .works, .links: []
        }
    }

    func choices(for field: LibraryEditField) -> [LibraryChoice] {
        func make(_ options: [(id: String, title: String)], current: String) -> [LibraryChoice] {
            options.map { LibraryChoice(id: $0.id, title: $0.title, isCurrent: $0.id == current) }
        }
        switch field {
        case .filter:
            return []
        case .source:
            return make(sourceOptions, current: kind.rawValue)
        case .sort:
            return make(sortOptions.map { ($0.rawValue, Self.sortLabel($0)) }, current: sort.rawValue)
        case .form:
            return make(formOptions.map { ($0.rawValue, formLabel($0)) }, current: form.rawValue)
        case .count:
            return make(countOptions.map { (String($0), $0.localized()) }, current: String(count))
        case .page:
            return make(pageForms.map { ($0.rawValue, $0.title) }, current: (page ?? pageForms.first)?.rawValue ?? "")
        }
    }

    /// Sets one value that `choices(for:)` offers, then keeps sort, form and count valid for the kind. Any other
    /// value changes nothing.
    mutating func choose(_ id: String, for field: LibraryEditField) {
        guard choices(for: field).contains(where: { $0.id == id }) else { return }
        switch field {
        case .filter:
            return
        case .source:
            guard let chosen = LibraryRowKind(rawValue: id), Self.unitKinds.contains(chosen) else { return }
            // Another page opens in its own standard form. The same source keeps the chosen form.
            if chosen != kind { page = nil }
            kind = chosen
            source = LibrarySource(rawValue: id) ?? source
        case .sort:
            sort = LibrarySort(rawValue: id) ?? sort
        case .form:
            form = LibraryForm(rawValue: id) ?? form
        case .count:
            count = Int(id) ?? count
        case .page:
            page = ListPageForm(rawValue: id) ?? page
        }
        fit()
    }

    private var sourceOptions: [(id: String, title: String)] {
        if Self.unitKinds.contains(kind) {
            return Self.unitKinds.map { ($0.rawValue, LibraryPage.title(of: LibraryRowSetup(kind: $0))) }
        }
        switch kind {
        case .added: return [(kind.rawValue, L("Albums"))]
        case .heard: return [(kind.rawValue, L("Recordings"))]
        case .pick: return [(kind.rawValue, L("Whole library"))]
        default: return [(kind.rawValue, LibraryPage.title(of: LibraryRowSetup(kind: kind)))]
        }
    }

    private var sortOptions: [LibrarySort] {
        switch kind {
        case .composers, .performers: [.random, .best, .az]
        case .works, .recordings: [.random, .az, .newest]
        case .albums: [.newest, .random, .az]
        case .favourites: [.random, .az, .newest]
        case .added, .iphone: [.newest, .random, .az]
        case .heard: [.heard, .random, .az]
        case .pick, .saved, .links: []
        }
    }

    /// Faces for people, covers or tiles for the rest. Favourites mix faces and covers, so they stay a strip.
    private var formOptions: [LibraryForm] {
        if isPeople { return [.faces] }
        if kind == .favourites { return [.covers] }
        return [.covers, .tiles]
    }

    private var countOptions: [Int] { form == .tiles ? [3, 6, 9] : [6, 9, 12] }

    private mutating func fit() {
        if !sortOptions.contains(sort) { sort = LibraryRowSetup(kind: kind).sort }
        if !formOptions.contains(form) { form = formOptions[0] }
        if !countOptions.contains(count) { count = 9 }
        if let page, !pageForms.contains(page) { self.page = nil }
    }

    // MARK: Subtitle

    /// What the row shows in words with commas, minus what the title already says.
    var subtitle: String {
        switch kind {
        case .pick:
            return L("Sentence, from the whole library")
        case .links:
            let titles = links.compactMap { LibraryLink(rawValue: $0)?.title }
            return titles.isEmpty ? L("No links") : Self.joined(titles)
        default:
            break
        }
        var parts: [String] = []
        if [.added, .heard, .iphone].contains(kind) { parts.append(sourceOptions[0].title) }
        if kind != .saved, conditions.flatMap({ $0 }).count > 1 { parts.append(filterSummary) }
        if !LibraryTitles.namesSort(of: self) {
            parts.append(parts.isEmpty ? Self.sortLabel(sort) : LibraryTitles.sortWord(sort))
        }
        parts.append(countText)
        return Self.joined(parts)
    }

    private var countText: String {
        if form == .tiles { return L("\(count) tiles") }
        if isPeople { return L("\(count) faces") }
        if kind == .favourites { return L("\(count) faces and covers") }
        return L("\(count) covers")
    }

    private static func joined(_ parts: [String]) -> String {
        guard let first = parts.first else { return "" }
        return parts.dropFirst().reduce(first) { L("\($0), \($1)") }
    }

    /// The name that starts a line or fills a choice.
    private static func sortLabel(_ sort: LibrarySort) -> String {
        switch sort {
        case .random: L("Random")
        case .best: L("Best known")
        case .newest: L("Newest first")
        case .heard: L("Last heard first")
        case .az: L("A to Z")
        }
    }

    private func formLabel(_ form: LibraryForm) -> String {
        switch form {
        case .faces: L("Strip of faces")
        case .tiles: L("Tiles of covers")
        case .covers: kind == .favourites ? L("Strip of faces and covers") : L("Strip of covers")
        }
    }
}

extension LibraryPage {
    /// Whether the tab draws the row. A row that it hides has nothing to show yet.
    func shows(_ id: String) -> Bool { sections.contains { $0.id == id } }
}

extension LibraryRows {
    /// Changes one row at once, so that the tab follows. A device file that refuses the write keeps the old row.
    func update(_ id: String, _ edit: (inout LibraryRowSetup) -> Void) {
        change { list in
            guard let index = list.firstIndex(where: { $0.id == id }) else { return }
            edit(&list[index])
        }
    }
}

/// The state of the edit sheet: the level on show and the selected row. The rows themselves live in `LibraryRows`,
/// so every change reaches the tab and the device file at once.
@MainActor @Observable
final class LibraryEditor {
    /// The list of rows, Add row, the settings of one row, or the choices of one setting.
    enum Level: Hashable, Sendable {
        case list
        case add
        case row(String)
        case choice(String, LibraryEditField)
    }

    private let rows: LibraryRows
    var level: Level = .list
    /// The row that the tab tints and scrolls to the top.
    private(set) var selected: String?
    /// The height of the sheet from the bottom of the screen, while the sheet shows.
    var sheetHeight: CGFloat?

    init(rows: LibraryRows) {
        self.rows = rows
    }

    /// The level to draw. A level of a row that is gone shows the list.
    var shownLevel: Level {
        switch level {
        case .row(let id), .choice(let id, _):
            rows.rows.contains { $0.id == id } ? level : .list
        case .list, .add:
            level
        }
    }

    func canAdd(_ kind: LibraryRowKind) -> Bool { rows.canInsert(kind) }

    /// A tap in the list or on the tab: tint the row and open its settings.
    func select(_ id: String) {
        guard rows.rows.contains(where: { $0.id == id }) else { return }
        selected = id
        level = .row(id)
    }

    /// The new row goes below the selected row, or to the top when none is selected. A second Daily pick is refused.
    func add(_ kind: LibraryRowKind) {
        guard let row = rows.insert(kind, below: selected) else { return }
        select(row.id)
    }

    func delete(_ id: String) {
        rows.delete(id)
        if selected == id { selected = nil }
        if case .row(let open) = level, open == id { level = .list }
        if case .choice(let open, _) = level, open == id { level = .list }
    }

    func choose(_ choice: String, for field: LibraryEditField, ofRow id: String) {
        rows.update(id) { $0.choose(choice, for: field) }
    }

    func toggle(_ link: LibraryLink, ofRow id: String) {
        rows.update(id) { $0.toggle(link) }
    }

    func moveLinks(fromOffsets source: IndexSet, toOffset destination: Int, ofRow id: String) {
        rows.update(id) { $0.moveLinks(fromOffsets: source, toOffset: destination) }
    }

    func filter(_ conditions: [Search.Condition], ofRow id: String) {
        rows.update(id) { $0.conditions = RecentSearch.terms(of: conditions).filter { !$0.isEmpty } }
    }

    func back() {
        switch shownLevel {
        case .choice(let id, _): level = .row(id)
        case .list, .add, .row: level = .list
        }
    }

    func move(fromOffsets source: IndexSet, toOffset destination: Int) {
        rows.move(fromOffsets: source, toOffset: destination)
    }

    /// One place up (`step` -1) or down (+1), for VoiceOver. A line at the end stays.
    func move(_ id: String, by step: Int) {
        let list = rows.rows
        guard let index = list.firstIndex(where: { $0.id == id }), list.indices.contains(index + step) else { return }
        rows.move(fromOffsets: [index], toOffset: step > 0 ? index + step + 1 : index + step)
    }
}
