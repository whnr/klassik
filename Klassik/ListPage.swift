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
    enum Kind { case composers }
    var kind: Kind
    var conditions: [Search.Condition] = []
    var findText = ""
    var form = ListPageForm.rich
    var today: [String] = []
    var sort = ListPageSort.az

    mutating func showAll() { conditions = [] }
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

    var title: String
    var sentence: String
    var forms: [ListPageForm]
    var defaultForm: ListPageForm
    var sections: [Section]
    var count: Int { sections.reduce(0) { $0 + $1.lines.count } }

    init(
        index: WorkIndex, listener: Listener, visit: ListPageVisit, date: Date,
        searchFilters: SearchFilters? = nil
    ) {
        title = L("Composers")
        forms = ListPageKind.composers.forms
        defaultForm = .rich
        let tokens = Search.words(of: visit.findText)
        let passing =
            visit.conditions.isEmpty
            ? nil : (searchFilters ?? SearchFilters(index: index)).recordings(matching: visit.conditions)
        let composers = index.composers.filter { composer in
            Search.matches(tokens, Search.words(of: composer.name))
                && (passing.map { ids in composer.works.flatMap(\.recordings).contains { ids.contains($0.id) } } ?? true)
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
            uniqueKeysWithValues: composers.map { composer in
                (composer.name, composer.works.flatMap(\.recordings).filter(\.isHeard).compactMap(\.lastHeard).max())
            })
        let ordered = composers.sorted {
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
        let lines = ordered.map { PageLine.composer($0, listener: listener) }
        var seen = Set<String>()
        let today = visit.today.compactMap { name in
            seen.insert(name).inserted ? lines.first { $0.name == name } : nil
        }
        let rest = lines.filter { !seen.contains($0.name) }
        sections = []
        if !today.isEmpty { sections.append(Section(id: .today, title: L("Today"), lines: today)) }
        if !rest.isEmpty { sections.append(Section(id: .all, title: L("All others"), lines: rest)) }
        if sections.count == 1 { sections[0].title = nil }
        let count = L("\(lines.count) Composers").replacing(" ", with: "\u{00A0}")
        sentence =
            switch visit.sort {
            case .az: L("\(count); sorted by name")
            case .best: L("\(count); sorted by best known")
            case .heard: L("\(count); sorted by last heard")
            }
        if !visit.conditions.isEmpty {
            let conditions = visit.conditions.map { condition in
                condition.terms.map { term in
                    switch term.scope {
                    case .genres: L("Genre is \(term.name)")
                    case .composers: L("Composer is \(term.name)")
                    case .conductors: L("Conductor is \(term.name)")
                    case .performers: L("Performer is \(term.name)")
                    }
                }.localizedList(alternatives: true)
            }.localizedList()
            sentence = L("\(sentence); filtered by \(conditions)")
        }
    }
}
