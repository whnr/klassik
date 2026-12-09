import Foundation

enum ListPageForm: String, CaseIterable {
    case grid, rich, compact, grouped

    var title: String {
        switch self {
        case .grid: L("Grid")
        case .rich: L("Rich list")
        case .compact: L("Compact list")
        case .grouped: L("Grouped list")
        }
    }
}

enum ListPageKind: CaseIterable {
    case composers, performers, albums, recordings, favourites, genres, roles

    var forms: [ListPageForm] {
        switch self {
        case .composers, .performers: [.rich, .compact, .grid]
        case .albums: [.grid, .rich]
        case .recordings: [.rich, .grid]
        case .favourites: [.grouped]
        case .genres, .roles: []
        }
    }

    var defaultForm: ListPageForm? { forms.first }
}

enum ListPageSort: CaseIterable {
    case az, best, heard

    /// The sort of a Library row, where the page offers it. Other row sorts open the page in its standard sort.
    init?(_ sort: LibrarySort) {
        switch sort {
        case .az: self = .az
        case .best: self = .best
        case .heard: self = .heard
        case .random, .newest: return nil
        }
    }

    var title: String {
        switch self {
        case .az: L("A to Z")
        case .best: L("Best known")
        case .heard: L("Last heard")
        }
    }
}

/// Visit state has no store. A new entry starts from its inputs each time.
struct ListPageVisit {
    var kind: ListPageKind
    var conditions: [Search.Condition] = []
    var findText = ""
    var form = ListPageForm.rich
    var today: [String] = []
    var sort = ListPageSort.az

    mutating func showAll() { conditions = [] }
}

/// What a Library row title hands to its page, as the row link of library.js does: the row's conditions, its sort where the
/// page offers it, and the people of a random people row in the row's order. A link tile hands nothing.
struct ListPageStart: Hashable {
    var conditions: [Search.Condition] = []
    var sort: ListPageSort?
    var today: [String] = []
}

extension ListPageVisit {
    init(kind: ListPageKind, start: ListPageStart) {
        self.init(kind: kind, conditions: start.conditions, today: start.today, sort: start.sort ?? .az)
    }
}

/// Cached library and listener inputs give the whole page without IO.
struct ListPage {
    struct Listener {
        struct Person {
            var years: String?
            var isFavourite = false
            var measures: BestKnown.Measures?
        }
        var people: [String: Person] = [:]
    }

    struct Section: Identifiable {
        enum ID: Hashable { case today, all }
        var id: ID
        var title: String?
        var lines: [PageLine]
    }

    /// Why a page has no lines: the library holds none, or find and filters leave none.
    enum Empty { case library, matches }

    /// One person of a people page with the recordings that tie them to the library.
    struct Person {
        var name: String
        var recordings: [WorkIndex.Recording]
        /// Builds the line only for people that find and filters keep: performer roles read every recording.
        var line: (Listener) -> PageLine
    }

    var kind: ListPageKind
    var title: String
    var empty: Empty?
    var sentence: String
    var forms: [ListPageForm]
    var defaultForm: ListPageForm
    var sections: [Section]
    var count: Int { sections.reduce(0) { $0 + $1.lines.count } }
    /// The sheet names what the page lists, as list.js resultsCount does.
    var noun: String { kind == .performers ? "performer" : "composer" }
    var resultsCount: String { WorkIndex.Recording.count(count, noun) }

    /// The people of a people page; any other kind lists composers until its own page exists.
    static func people(of kind: ListPageKind, in index: WorkIndex) -> [Person] {
        switch kind {
        case .performers:
            index.performers.map { performer in
                Person(name: performer.name, recordings: performer.entries.map(\.recording)) {
                    PageLine.performer(performer, index: index, listener: $0)
                }
            }
        default:
            index.composers.map { composer in
                Person(name: composer.name, recordings: composer.works.flatMap(\.recordings)) {
                    PageLine.composer(composer, listener: $0)
                }
            }
        }
    }

    init(
        index: WorkIndex, listener: Listener, visit: ListPageVisit, date: Date,
        searchFilters: SearchFilters? = nil, isSyncing: Bool = false
    ) {
        kind = visit.kind == .performers ? .performers : .composers
        title = kind == .performers ? L("Performers") : L("Composers")
        forms = kind.forms
        defaultForm = kind.defaultForm ?? .rich
        let tokens = Search.words(of: visit.findText)
        let passing =
            visit.conditions.isEmpty
            ? nil : (searchFilters ?? SearchFilters(index: index)).recordings(matching: visit.conditions)
        let everyone = Self.people(of: kind, in: index)
        let people = everyone.filter { person in
            Search.matches(tokens, Search.words(of: person.name))
                && (passing.map { ids in person.recordings.contains { ids.contains($0.id) } } ?? true)
        }
        let songs = index.composers.flatMap(\.works).flatMap(\.recordings).flatMap(\.songs)
        var sortNames: [String: String] = [:]
        for contributor in songs.flatMap({ $0.contributors ?? [] }) {
            if let sort = contributor.artist.sortName, !sort.isEmpty {
                let name = contributor.artist.name
                sortNames[name] = min(sortNames[name] ?? sort, sort)
            }
        }
        func sortName(_ name: String) -> String {
            sortNames[name] ?? "\(name.split(separator: " ").last.map(String.init) ?? name) \(name)"
        }
        let scores = BestKnown.scores(listener.people.compactMapValues(\.measures))
        let heard = Dictionary(
            uniqueKeysWithValues: people.map { person in
                (person.name, person.recordings.filter(\.isHeard).compactMap(\.lastHeard).max())
            })
        let ordered = people.sorted {
            if visit.sort == .best, scores[$0.name] != scores[$1.name] {
                return (scores[$0.name] ?? -1) > (scores[$1.name] ?? -1)
            }
            if visit.sort == .heard {
                let a = heard[$0.name] ?? nil
                let b = heard[$1.name] ?? nil
                if a != b { return (a ?? .distantPast) > (b ?? .distantPast) }
            }
            let a = sortName($0.name)
            let b = sortName($1.name)
            return a == b ? $0.name < $1.name : a.localizedStandardCompare(b) == .orderedAscending
        }
        let lines = ordered.map { $0.line(listener) }
        var seen = Set<String>()
        let today = visit.today.compactMap { name in
            seen.insert(name).inserted ? lines.first { $0.name == name } : nil
        }
        let rest = lines.filter { !seen.contains($0.name) }
        sections = []
        if !today.isEmpty { sections.append(Section(id: .today, title: "Today", lines: today)) }
        if !rest.isEmpty { sections.append(Section(id: .all, title: "All others", lines: rest)) }
        if sections.count == 1 { sections[0].title = nil }
        // An empty library says nothing while its first sync can still fill it.
        if lines.isEmpty { empty = !everyone.isEmpty ? .matches : isSyncing ? nil : .library }
        let count =
            (kind == .performers ? L("\(lines.count) Performers") : L("\(lines.count) Composers"))
            .replacing(" ", with: "\u{00A0}")
        sentence =
            switch visit.sort {
            case .az: L("\(count); sorted by name")
            case .best: L("\(count); sorted by best known")
            case .heard: L("\(count); sorted by last heard")
            }
        if !visit.conditions.isEmpty {
            // list.js conditionsLine: a kind names itself again only where it changes within a condition.
            let conditions = visit.conditions.map { condition in
                condition.terms.indices.map { i -> String in
                    let term = condition.terms[i]
                    guard i == 0 || condition.terms[i - 1].scope != term.scope else { return term.name }
                    return switch term.scope {
                    case .genres: L("Genre is \(term.name)")
                    case .composers: L("Composer is \(term.name)")
                    case .conductors: L("Conductor is \(term.name)")
                    case .performers: L("Performer is \(term.name)")
                    }
                }.joined { L("\($0) or \($1)") }
            }.joined { L("\($0), and \($1)") }
            sentence = L("\(sentence); filtered by \(conditions)")
        }
    }
}

extension Array where Element == String {
    /// Joins from the left with a catalog pattern, so each language words its own "or" and "and".
    fileprivate func joined(by pattern: (String, String) -> String) -> String {
        dropFirst().reduce(first ?? "", pattern)
    }
}
