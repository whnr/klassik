import Foundation

/// The raw value is the stored name of a Library row's page form.
enum ListPageForm: String, Codable, CaseIterable, Sendable {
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

    /// The switches after the scopes of the filter sheet. Every line of Favourites is a favourite, and a genre or a
    /// role has no state of its own.
    var filterSwitches: [Search.Term] {
        switch self {
        case .composers, .performers, .albums, .recordings: [.onThisIPhone, .favourites, .neverHeard]
        case .favourites: [.onThisIPhone, .neverHeard]
        case .genres, .roles: [.onThisIPhone]
        }
    }

    /// The standard sort comes first.
    var sorts: [ListPageSort] {
        switch self {
        case .composers, .performers: [.az, .best, .heard]
        case .albums: [.newest, .az, .year, .heard]
        case .recordings: [.heard, .az]
        case .favourites: [.az, .best]
        case .genres, .roles: [.az]
        }
    }
}

enum ListPageSort: CaseIterable {
    case az, best, heard, newest, year

    /// The sort of a Library row, where a page can take it, as the row link of library.js hands it. Other row sorts,
    /// Newest added included, open the page in its standard sort.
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
        case .newest: L("Newest added")
        case .year: L("Year")
        }
    }
}

/// Visit state has no store. A new entry starts from its inputs and the page's standard settings each time.
struct ListPageVisit {
    var kind: ListPageKind
    var conditions: [Search.Condition]
    var findText: String
    var form: ListPageForm
    var today: [String]
    var sort: ListPageSort

    init(
        kind: ListPageKind, conditions: [Search.Condition] = [], findText: String = "", form: ListPageForm? = nil,
        today: [String] = [], sort: ListPageSort? = nil
    ) {
        self.kind = kind
        self.conditions = conditions
        self.findText = findText
        self.form = form.flatMap { kind.forms.contains($0) ? $0 : nil } ?? kind.defaultForm ?? .rich
        self.today = today
        self.sort = sort.flatMap { kind.sorts.contains($0) ? $0 : nil } ?? kind.sorts.first ?? .az
    }

    mutating func showAll() { conditions = [] }
}

/// What a Library row title hands to its page, as the row link of library.js does: the row's conditions, its sort where the
/// page offers it, the people of a random people row in the row's order, and the row's page form. A link tile hands
/// nothing, so it opens the standard form.
struct ListPageStart: Hashable {
    var conditions: [Search.Condition] = []
    var sort: ListPageSort?
    var today: [String] = []
    var form: ListPageForm?
}

extension ListPageVisit {
    init(kind: ListPageKind, start: ListPageStart) {
        self.init(kind: kind, conditions: start.conditions, form: start.form, today: start.today, sort: start.sort)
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
        /// The IDs of the favourite albums.
        var albums: Set<String> = []
        /// Asked once for each recording line in the page's one pass, so no list of favourites walks the index first.
        var isFavouriteRecording: (WorkIndex.Recording) -> Bool = { _ in false }
        /// Favourites holds composers and performers apart: one name can be both, and Best known compares each
        /// kind of person only with its own kind.
        var performers: [String: Person] = [:]
        /// The IDs of the favourite works.
        var works: Set<String> = []
    }

    struct Section: Identifiable {
        enum ID: String, Hashable { case today, all, composers, albums, performers }
        var id: ID
        var title: String?
        var lines: [PageLine]
        /// The form of a section that keeps its own, whatever the page's form is.
        var form: ListPageForm?
        /// The count of the heading where it is not the number of lines.
        var shownCount: Int?

        var headingCount: Int { shownCount ?? lines.count }

        /// "9 Today": the count the sentence links to the section.
        var countLabel: String {
            "\(lines.count.localized()) \(id == .today ? L("Today") : L("All others"))"
        }
    }

    /// Why a page has no lines: the library holds none, or find and filters leave none.
    enum Empty { case library, matches }

    /// One person of a people page with the recordings that tie them to the library.
    struct Person {
        var name: String
        var recordings: [WorkIndex.Recording]
        /// Builds the line only for people that find and filters keep.
        var line: (Listener) -> PageLine
    }

    var kind: ListPageKind
    var title: String
    var empty: Empty?
    var sentence: String
    /// The sections as the sentence names them; empty for a page of one section.
    var sectionCounts: [SectionCount]
    var forms: [ListPageForm]
    var defaultForm: ListPageForm
    var sorts: [ListPageSort]
    var sections: [Section]
    /// The recording IDs of each item that find keeps, before conditions. The filter sheet counts these rows, so its
    /// counts equal the page's.
    var findRows: [[String]] = []
    /// The performer of each row of `findRows` that stands for one, by row.
    var findPeople: [Int: String] = [:]
    /// The state of each row of `findRows`, or empty when no condition asks for it.
    var findStates: [Search.ItemState] = []
    /// The items that the page shows. A Favourites group counts its works and recordings too.
    var count = 0
    /// The sheet names what the page lists, as list.js resultsCount does.
    var noun: WorkIndex.Recording.Noun {
        switch kind {
        case .performers: .performer
        case .albums: .albumTitle
        case .recordings: .recordingTitle
        case .favourites: .result
        case .roles: .roleTitle
        case .genres: .genreTitle
        default: .composer
        }
    }
    var resultsCount: String { WorkIndex.Recording.count(count, noun) }

    /// The rows between the sentence and the heading of a section. A group member is a row of its own.
    func rows(above id: Section.ID, folded: Set<Section.ID>) -> Int {
        sections
            .prefix { $0.id != id }
            .filter { !folded.contains($0.id) }
            .flatMap(\.lines)
            .reduce(0) { $0 + 1 + $1.children.count }
    }

    /// The people of a people page; any other kind lists composers until its own page exists.
    static func people(of kind: ListPageKind, in index: WorkIndex) -> [Person] {
        switch kind {
        case .performers:
            index.performers.map { performer in
                Person(name: performer.name, recordings: performer.entries.map(\.recording)) {
                    PageLine.performer(performer, listener: $0)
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

    /// Every recording of the index with its work, in one pass over composers and works.
    static func recordings(in index: WorkIndex) -> [(work: WorkIndex.Work, recording: WorkIndex.Recording)] {
        index.composers.flatMap(\.works).flatMap { work in work.recordings.map { (work, $0) } }
    }

    init(
        index: WorkIndex, listener: Listener, visit: ListPageVisit, date: Date,
        searchFilters: SearchFilters? = nil, isSyncing: Bool = false
    ) {
        kind =
            [.performers, .albums, .recordings, .favourites, .genres, .roles].contains(visit.kind)
            ? visit.kind : .composers
        title =
            switch kind {
            case .performers: L("Performers")
            case .albums: L("Albums")
            case .recordings: L("Recordings")
            case .favourites: L("Favourites")
            case .roles: L("Roles")
            case .genres: L("Genres")
            default: L("Composers")
            }
        forms = kind.forms
        defaultForm = kind.defaultForm ?? .rich
        sorts = kind.sorts
        let sort = sorts.contains(visit.sort) ? visit.sort : sorts.first ?? .az
        let tokens = Search.words(of: visit.findText)
        // Find reads the text that the form shows, as list.js does: a rich line and a cover cell show the name and the
        // facts; a compact line and a face show the name. The count of a line never matches.
        let namesOnly = visit.form == .compact || (visit.form == .grid && [.composers, .performers].contains(kind))
        let filters = visit.conditions.isEmpty ? nil : searchFilters ?? SearchFilters(index: index)
        let itemFilter = filters.map { ItemFilter(visit.conditions, filters: $0) }
        let asksItem = visit.conditions.askItem
        var findRows: [[String]] = []
        var findPeople: [Int: String] = [:]
        var findStates: [Search.ItemState] = []
        /// Whether find and conditions keep an item. The line is built only when find reads its facts, and the state
        /// is read only for a condition that asks for it. `performer` names the performer that the item stands for:
        /// a performer passes a role condition only on a recording where they hold the role themselves.
        func kept(
            name: String, recordings: [String], performer: String? = nil, state: () -> Search.ItemState,
            line: () -> PageLine
        ) -> Bool {
            let facts = tokens.isEmpty || namesOnly ? [] : line().facts
            guard Search.matches(tokens, Search.words(of: ([name] + facts).joined(separator: " "))) else {
                return false
            }
            if let performer { findPeople[findRows.count] = performer }
            findRows.append(recordings)
            let own = asksItem ? state() : Search.ItemState()
            if asksItem { findStates.append(own) }
            return itemFilter?.keeps(recordings: recordings, performer: performer) { own } ?? true
        }
        let lines: [PageLine]
        let isLibraryEmpty: Bool
        var favourites: Favourites?
        /// The lines that find matches. A head that stays only for its subRoles does not count.
        var matches: Int?
        switch kind {
        case .genres:
            // A genre line shows its name and count, so find reads the name only. Conditions narrow every count, and a
            // genre left without works hides.
            let filters = searchFilters ?? SearchFilters(index: index)
            let every = filters.genres(matching: [])
            let found = Set(
                every.filter { Search.matches(tokens, Search.words(of: $0.name)) }.map { genre in
                    findRows.append(genre.recordings)
                    return genre.name
                })
            lines = (visit.conditions.isEmpty ? every : filters.genres(matching: visit.conditions))
                .filter { found.contains($0.name) }
                .map { PageLine.value($0.name, count: .works($0.works), destination: .genre($0.name)) }
            isLibraryEmpty = every.isEmpty
        case .favourites:
            favourites = Favourites(
                index: index, listener: listener, sort: sort,
                kept: { kept(name: $0, recordings: $1, performer: $2, state: $3, line: $4) })
            lines = []
            isLibraryEmpty = false
        case .albums:
            let albums = index.albums.filter { album in
                kept(
                    name: album.title, recordings: album.recordingIDs,
                    state: { .init(isFavourite: listener.albums.contains(album.id), isHeard: album.isHeard) },
                    line: { PageLine.album(album) })
            }
            lines = Self.albums(albums, by: sort).map {
                PageLine.album($0, isFavourite: listener.albums.contains($0.id))
            }
            isLibraryEmpty = index.albums.isEmpty
        case .recordings:
            let all = Self.recordings(in: index)
            let recordings = all.filter { item in
                kept(
                    name: item.work.title, recordings: [item.recording.id],
                    state: {
                        .init(
                            isFavourite: listener.isFavouriteRecording(item.recording),
                            isHeard: item.recording.isHeard)
                    },
                    // Facts do not depend on the favourite state, which the page asks once for each shown line.
                    line: { PageLine.recording(item.recording, work: item.work) })
            }
            lines = Self.recordings(recordings, by: sort).map {
                PageLine.recording(
                    $0.recording, work: $0.work, isFavourite: listener.isFavouriteRecording($0.recording))
            }
            isLibraryEmpty = all.isEmpty
        case .roles:
            let roles = Self.roles(index: index, conditions: visit.conditions, filters: filters, tokens: tokens)
            findRows = roles.rows
            lines = roles.lines
            matches = roles.matches
            isLibraryEmpty = visit.conditions.isEmpty && lines.isEmpty && tokens.isEmpty
        default:
            let everyone = Self.people(of: kind, in: index)
            let performers = kind == .performers
            let people = everyone.filter { person in
                kept(
                    name: person.name, recordings: person.recordings.map(\.id),
                    performer: performers ? person.name : nil,
                    state: {
                        .init(
                            isFavourite: listener.people[person.name]?.isFavourite == true,
                            isHeard: person.recordings.contains(where: \.isHeard))
                    },
                    line: { person.line(listener) })
            }
            lines = Self.people(people, by: sort, in: index, listener: listener).map { $0.line(listener) }
            isLibraryEmpty = everyone.isEmpty
        }
        self.findRows = findRows
        self.findPeople = findPeople
        self.findStates = findStates
        if let favourites {
            sections = favourites.sections
            sectionCounts = favourites.counts.compactMap { count in
                count.section.map { SectionCount(label: count.label, key: $0.rawValue) }
            }
            self.count = favourites.count
            let shown = L("\(favourites.count) favourites shown").replacing(" ", with: "\u{00A0}", maxReplacements: 1)
            let named = favourites.counts.map(\.label)
            sentence = Self.sentence(
                count: shown + (named.isEmpty ? "" : ": " + named.joined(separator: ", ")), kind: kind, sort: sort)
        } else {
            // Only a random people row hands its people to a page.
            let todayNames = [.composers, .performers].contains(kind) ? visit.today : []
            var seen = Set<String>()
            let today = todayNames.compactMap { name in
                seen.insert(name).inserted ? lines.first { $0.name == name } : nil
            }
            let rest = lines.filter { !seen.contains($0.name) }
            sections = []
            if !today.isEmpty { sections.append(Section(id: .today, title: "Today", lines: today)) }
            if !rest.isEmpty {
                sections.append(
                    Section(id: .all, title: "All others", lines: rest, form: kind == .roles ? .compact : nil))
            }
            if sections.count == 1 { sections[0].title = nil }
            sectionCounts =
                sections.count > 1 ? sections.map { SectionCount(label: $0.countLabel, key: $0.id.rawValue) } : []
            self.count = matches ?? lines.count
            // An empty library says nothing while its first sync can still fill it.
            if lines.isEmpty { empty = !isLibraryEmpty ? .matches : isSyncing ? nil : .library }
            let count =
                switch kind {
                case .performers: L("\(lines.count) Performers")
                case .albums: L("\(lines.count) Albums")
                case .recordings: L("\(lines.count) Recordings")
                case .roles: L("\(self.count) Roles")
                case .genres: L("\(lines.count) Genres")
                default: L("\(lines.count) Composers")
                }
            sentence = Self.sentence(
                count: count.replacing(" ", with: "\u{00A0}") + SectionSentence.list(sectionCounts), kind: kind,
                sort: sort)
        }
        let others = visit.conditions.filter { $0.terms != [.onThisIPhone] }
        if !others.isEmpty {
            sentence = L("\(sentence); filtered by \(Self.conditionsText(others))")
        }
        if visit.conditions.contains(where: { $0.terms == [.onThisIPhone] }) {
            sentence = L("\(sentence); on this iPhone")
        }
    }

    /// The conditions as one phrase: list.js conditionsLine names a kind again only where it changes within a
    /// condition.
    static func conditionsText(_ conditions: [Search.Condition]) -> String {
        conditions.map { condition in
            condition.terms.indices.map { i -> String in
                let term = condition.terms[i]
                if term == .onThisIPhone { return L("on this iPhone") }
                if term == .favourites { return L("favourites") }
                if term == .neverHeard { return L("never heard") }
                guard i == 0 || condition.terms[i - 1].scope != term.scope else { return term.label }
                return switch term.scope {
                case .genres: L("Genre is \(term.name)")
                case .composers: L("Composer is \(term.name)")
                case .conductors: L("Conductor is \(term.name)")
                case .performers: L("Performer is \(term.name)")
                case .roles: L("Role is \(term.label)")
                case nil: term.label
                }
            }.joined { L("\($0) or \($1)") }
        }.joined { L("\($0), and \($1)") }
    }

    /// The Roles page under find: a line shows when its name matches, and Performers stays as the head of a matching
    /// subRole. Only the lines that match count.
    private static func roles(
        index: WorkIndex, conditions: [Search.Condition], filters: SearchFilters?, tokens: [String]
    ) -> (lines: [PageLine], rows: [[String]], matches: Int) {
        let all = RolesPage.lines(index: index, conditions: conditions, filters: filters)
        let hit = { (line: RolesPage.Line) in Search.matches(tokens, Search.words(of: line.line.name)) }
        let shown = all.indices.filter { position in
            if hit(all[position]) { return true }
            guard !all[position].line.isIndented else { return false }
            return all[(position + 1)...].prefix { $0.line.isIndented }.contains(where: hit)
        }
        let kept = shown.map { all[$0] }
        return (kept.map(\.line), kept.filter(hit).map(\.recordings), kept.count(where: hit))
    }

    /// People pages name their order by name; cover pages by the title or the date that sorts them.
    private static func sentence(count: String, kind: ListPageKind, sort: ListPageSort) -> String {
        switch (sort, kind) {
        case (.az, .albums): L("\(count); sorted by title")
        case (.az, .recordings): L("\(count); sorted by work")
        case (.az, _): L("\(count); sorted by name")
        case (.best, _): L("\(count); sorted by best known")
        case (.heard, _): L("\(count); sorted by last heard")
        case (.newest, _): L("\(count); sorted by date added")
        case (.year, _): L("\(count); sorted by year")
        }
    }

    /// Every sort is one flat list. Best known and Last heard put people without a value last, by sort name.
    fileprivate static func people(
        _ people: [Person], by sort: ListPageSort, in index: WorkIndex, listener: Listener
    ) -> [Person] {
        let songs = index.albums.flatMap(\.tracks)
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
        return people.sorted {
            if sort == .best, scores[$0.name] != scores[$1.name] {
                return (scores[$0.name] ?? -1) > (scores[$1.name] ?? -1)
            }
            if sort == .heard {
                let a = heard[$0.name] ?? nil
                let b = heard[$1.name] ?? nil
                if a != b { return (a ?? .distantPast) > (b ?? .distantPast) }
            }
            let a = sortName($0.name)
            let b = sortName($1.name)
            return a == b ? $0.name < $1.name : a.localizedStandardCompare(b) == .orderedAscending
        }
    }

    /// Every sort is one flat list. Newest added, Year and Last heard put the newest first; an album without the date
    /// of its sort follows the dated ones, A to Z, as list.js mediaOrder does.
    fileprivate static func albums(_ albums: [WorkIndex.Album], by sort: ListPageSort) -> [WorkIndex.Album] {
        /// The newer of two values decides; nil when neither has one or both are equal.
        func newer<Value: Comparable>(_ a: Value?, _ b: Value?) -> Bool? {
            switch (a, b) {
            case (let a?, let b?): a == b ? nil : a > b
            case (_?, nil): true
            case (nil, _?): false
            case (nil, nil): nil
            }
        }
        // Each date is read once per album, not once per comparison.
        let keyed = albums.map { (album: $0, added: $0.added, heard: sort == .heard ? $0.lastHeard : nil) }
        return keyed.sorted {
            let decided: Bool? =
                switch sort {
                case .newest: newer($0.added, $1.added)
                case .year: newer($0.album.year, $1.album.year)
                case .heard: newer($0.heard, $1.heard)
                case .az, .best: nil
                }
            if let decided { return decided }
            let order = $0.album.title.localizedStandardCompare($1.album.title)
            return order == .orderedSame ? $0.album.id < $1.album.id : order == .orderedAscending
        }.map(\.album)
    }

    /// Last heard puts the newest play first; a recording never heard follows, A to Z by work, as list.js mediaOrder
    /// does. A to Z sorts by work title.
    private static func recordings(
        _ recordings: [(work: WorkIndex.Work, recording: WorkIndex.Recording)], by sort: ListPageSort
    ) -> [(work: WorkIndex.Work, recording: WorkIndex.Recording)] {
        // Each play date is read once per recording, not once per comparison.
        let keyed = recordings.map { item in
            (item: item, heard: sort == .heard && item.recording.isHeard ? item.recording.lastHeard : nil)
        }
        return keyed.sorted {
            if $0.heard != $1.heard { return ($0.heard ?? .distantPast) > ($1.heard ?? .distantPast) }
            let order = $0.item.work.title.localizedStandardCompare($1.item.work.title)
            return order == .orderedSame ? $0.item.recording.id < $1.item.recording.id : order == .orderedAscending
        }.map(\.item)
    }
}

extension ListPage {
    /// The Favourites page as list.js renderFavorites draws it. Each favourite is an item that find and conditions keep
    /// on its own. A composer group holds the favourite works and the works of favourite recordings, so a composer who
    /// only carries them heads a group too. Best known sorts the people; works and albums stay A to Z.
    fileprivate struct Favourites {
        struct Count {
            var label: String
            /// The section that a tap on the count opens. Works and recordings stand in the composer groups.
            var section: Section.ID?
        }

        var sections: [Section] = []
        /// Only the kinds with results, in the page's order.
        var counts: [Count] = []
        var count = 0

        init(
            index: WorkIndex, listener: Listener, sort: ListPageSort,
            kept: (
                _ name: String, _ recordings: [String], _ performer: String?, _ state: () -> Search.ItemState,
                _ line: () -> PageLine
            ) -> Bool
        ) {
            /// Each item here is a favourite. One heard recording makes it heard.
            func state(_ recordings: [WorkIndex.Recording]) -> Search.ItemState {
                .init(isFavourite: true, isHeard: recordings.contains(where: \.isHeard))
            }
            let performerListener = Listener(people: listener.performers)
            let composers = ListPage.people(of: .composers, in: index).filter { person in
                listener.people[person.name]?.isFavourite == true
                    && kept(
                        person.name, person.recordings.map(\.id), nil, { state(person.recordings) },
                        { person.line(listener) })
            }
            var works = Set<String>()
            var recordings: [String: [WorkIndex.Recording]] = [:]
            for work in index.composers.flatMap(\.works) {
                if listener.works.contains(work.id),
                    kept(
                        work.title, work.recordings.map(\.id), nil, { state(work.recordings) },
                        { PageLine.work(work) })
                {
                    works.insert(work.id)
                }
                for recording in work.recordings where listener.isFavouriteRecording(recording) {
                    if kept(
                        work.title, [recording.id], nil, { state([recording]) },
                        { PageLine.recording(recording, work: work) })
                    {
                        recordings[work.id, default: []].append(recording)
                    }
                }
            }
            var albums = index.albums.filter { album in
                listener.albums.contains(album.id)
                    && kept(
                        album.title, album.recordingIDs, nil, { .init(isFavourite: true, isHeard: album.isHeard) },
                        { PageLine.album(album) })
            }
            // An album also stands in for its favourite recordings without a composer, which have no page of their own.
            // Conditions then test only those recordings.
            for part in index.uncreditedParts(where: listener.isFavouriteRecording)
            where !listener.albums.contains(part.id) {
                if kept(
                    part.album.title, part.recordings.map(\.id), nil, { state(part.recordings) },
                    { PageLine.album(part.album) })
                {
                    albums.append(part.album)
                }
            }
            let performers = ListPage.people(of: .performers, in: index).filter { person in
                listener.performers[person.name]?.isFavourite == true
                    && kept(
                        person.name, person.recordings.map(\.id), person.name, { state(person.recordings) },
                        { person.line(performerListener) })
            }

            let favourite = Set(composers.map(\.name))
            let carriers = ListPage.people(of: .composers, in: index).filter { person in
                !favourite.contains(person.name)
                    && index.composer(named: person.name)?.works.contains {
                        works.contains($0.id) || recordings[$0.id] != nil
                    } == true
            }
            let heads =
                ListPage.people(composers, by: sort, in: index, listener: listener)
                + ListPage.people(carriers, by: sort, in: index, listener: listener)
            let groups = heads.compactMap { person -> PageLine? in
                guard let composer = index.composer(named: person.name) else { return nil }
                var head = PageLine.composer(composer, listener: listener)
                head.isFavourite = favourite.contains(person.name)
                head.children = composer.works
                    .filter { works.contains($0.id) || recordings[$0.id] != nil }
                    .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
                    .map {
                        PageLine.member($0, isFavourite: works.contains($0.id), recordings: recordings[$0.id] ?? [])
                    }
                return head
            }
            if !groups.isEmpty {
                sections.append(
                    Section(
                        id: .composers, title: "Composers", lines: groups, form: .grouped, shownCount: composers.count))
            }
            if !albums.isEmpty {
                sections.append(
                    Section(
                        id: .albums, title: "Albums",
                        lines: ListPage.albums(albums, by: .az).map {
                            PageLine.album($0, isFavourite: listener.albums.contains($0.id))
                        },
                        form: .rich))
            }
            if !performers.isEmpty {
                sections.append(
                    Section(
                        id: .performers, title: "Performers",
                        lines: ListPage.people(performers, by: sort, in: index, listener: performerListener)
                            .map { $0.line(performerListener) }, form: .rich))
            }
            let recordingCount = recordings.values.reduce(0) { $0 + $1.count }
            let named: [(Int, String, Section.ID?)] = [
                (composers.count, L("\(composers.count) Composers"), .composers),
                (works.count, L("\(works.count) Works"), nil),
                (recordingCount, L("\(recordingCount) Recordings"), nil),
                (albums.count, L("\(albums.count) Albums"), .albums),
                (performers.count, L("\(performers.count) Performers"), .performers),
            ]
            counts = named.filter { $0.0 > 0 }.map {
                Count(label: $0.1.replacing(" ", with: "\u{00A0}", maxReplacements: 1), section: $0.2)
            }
            count = named.reduce(0) { $0 + $1.0 }
        }
    }
}

extension Array where Element == String {
    /// Joins from the left with a catalog pattern, so each language words its own "or" and "and".
    fileprivate func joined(by pattern: (String, String) -> String) -> String {
        dropFirst().reduce(first ?? "", pattern)
    }
}
