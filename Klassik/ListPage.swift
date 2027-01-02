import Foundation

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
        let traits = kind.traits
        self.form = form.flatMap { traits.forms.contains($0) ? $0 : nil } ?? traits.defaultForm ?? .rich
        self.today = today
        self.sort = sort.flatMap { traits.sorts.contains($0) ? $0 : nil } ?? traits.sorts.first ?? .az
    }

    mutating func showAll() { conditions = [] }
}

/// What a Library row title hands to its page, as the row link of library.js does: the row's conditions, its sort where the
/// page offers it, the people of a random people row in the row's order, and the row's page form. A link tile hands
/// nothing, so it opens the standard form.
struct ListPageStart: Hashable, Sendable {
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

        /// Only a heading can unfold its section, so a section without one always shows its rows.
        func isFolded(in folds: SectionFolds) -> Bool { title != nil && folds.isFolded(id.rawValue) }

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
        /// The composer or the performer that the filter tests.
        var item: any FilterItem
        /// Builds the line only for people that find and filters keep.
        var line: (Listener) -> PageLine
    }

    enum TimingPart: String, CaseIterable { case setup, source, filter, order, lines, sections, summary }

    let kind: ListPageKind
    let traits: ListPageKind.Traits
    var empty: Empty?
    var sentence: String
    /// The sections as the sentence names them; empty for a page of one section.
    var sectionCounts: [SectionCount]
    var sections: [Section]
    /// The recording IDs of each item that find keeps, before conditions. The filter sheet counts these rows, so its
    /// counts equal the page's.
    var findRows: [[String]] = []
    /// The performer of each row of `findRows` that stands for one, by row.
    var findPeople: [Int: String] = [:]
    /// The state of each row of `findRows`, or empty when no condition asks for it.
    var findStates: [Search.ItemState] = []
    /// The items that the page shows. A Favourites group counts its works and recordings too.
    var count: Int

    var title: String { L(traits.title) }
    var forms: [ListPageForm] { traits.forms }
    var sorts: [ListPageSort] { traits.sorts }
    var resultsCount: String { WorkIndex.Recording.count(count, traits.sheetNoun) }

    /// The rows of each section. A group member is a row of its own.
    var sectionRows: [SectionRows] {
        sections.map { section in
            SectionRows(key: section.id.rawValue, count: section.lines.reduce(0) { $0 + 1 + $1.children.count })
        }
    }

    static func composers(in index: WorkIndex, sort: ListPageSort? = nil) -> [Person] {
        let composers = sort == .az ? index.listComposerOrder.map { index.composers[$0] } : index.composers
        return composers.map { composer in
            Person(name: composer.name, recordings: composer.works.flatMap(\.recordings), item: composer) {
                PageLine.composer(composer, listener: $0)
            }
        }
    }

    static func performers(in index: WorkIndex, sort: ListPageSort? = nil) -> [Person] {
        let performers = sort == .az ? index.listPerformerOrder.map { index.performers[$0] } : index.performers
        return performers.map { performer in
            Person(name: performer.name, recordings: performer.entries.map(\.recording), item: performer) {
                PageLine.performer(performer, listener: $0)
            }
        }
    }

    /// Every recording of the index with its work, in one pass over composers and works.
    static func recordings(in index: WorkIndex) -> [(work: WorkIndex.Work, recording: WorkIndex.Recording)] {
        index.composers.flatMap(\.works).flatMap { work in work.recordings.map { (work, $0) } }
    }

    init(
        index: WorkIndex, listener: Listener, visit: ListPageVisit, date: Date,
        searchFilters: SearchFilters? = nil, isSyncing: Bool = false, timing: ((TimingPart) -> Void)? = nil
    ) {
        kind = visit.kind
        traits = kind.traits
        let sort = traits.sorts.contains(visit.sort) ? visit.sort : traits.sorts.first ?? .az
        var finder = Finder(
            visit, filters: visit.conditions.isEmpty ? nil : searchFilters ?? SearchFilters(index: index),
            timing: timing)
        timing?(.setup)
        let content: Content =
            switch kind {
            case .composers:
                .people(
                    Self.composers(in: index, sort: sort), index: index, listener: listener, visit: visit,
                    sort: sort, finder: &finder)
            case .performers:
                .people(
                    Self.performers(in: index, sort: sort), index: index, listener: listener, visit: visit,
                    sort: sort, finder: &finder)
            case .albums: .albums(index: index, listener: listener, sort: sort, finder: &finder)
            case .recordings: .recordings(index: index, listener: listener, sort: sort, finder: &finder)
            case .favourites: .favourites(index: index, listener: listener, sort: sort, finder: &finder)
            case .genres:
                .genres(
                    filters: finder.filters ?? searchFilters ?? SearchFilters(index: index),
                    conditions: visit.conditions, finder: &finder)
            case .roles: .roles(index: index, conditions: visit.conditions, finder: &finder)
            }
        timing?(.sections)
        findRows = finder.rows
        findPeople = finder.people
        findStates = finder.states
        sections = content.sections
        count = content.count
        // An empty library says nothing while its first sync can still fill it.
        if sections.isEmpty, let isLibraryEmpty = content.isLibraryEmpty {
            empty = !isLibraryEmpty ? .matches : isSyncing ? nil : .library
        }
        sectionCounts = content.counts.compactMap { count in
            count.section.map { SectionCount(label: count.label, key: $0.rawValue) }
        }
        let total = WorkIndex.Recording.count(count, traits.noun)
        let named = content.counts.map(\.label).joined(separator: ", ")
        sentence = Self.sentence(
            count: named.isEmpty ? total : "\(total): \(named)", sort: sort, nameSort: traits.nameSort)
        let others = visit.conditions.filter { $0.terms != [.onThisIPhone] }
        if !others.isEmpty {
            sentence = L("\(sentence); filtered by \(Self.conditionsText(others))")
        }
        if visit.conditions.contains(where: { $0.terms == [.onThisIPhone] }) {
            sentence = L("\(sentence); on this iPhone")
        }
        timing?(.summary)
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

    private static func sentence(count: String, sort: ListPageSort, nameSort: ListPageKind.Traits.NameSort) -> String {
        switch sort {
        case .az:
            switch nameSort {
            case .name: L("\(count); sorted by name")
            case .title: L("\(count); sorted by title")
            case .work: L("\(count); sorted by work")
            }
        case .best: L("\(count); sorted by best known")
        case .heard: L("\(count); sorted by last heard")
        case .newest: L("\(count); sorted by date added")
        case .year: L("\(count); sorted by year")
        }
    }

    /// Every sort is one flat list. Best known and Last heard put people without a value last, by sort name.
    static func people(
        _ people: [Person], by sort: ListPageSort, in index: WorkIndex, listener: Listener
    ) -> [Person] {
        let sortNames = nameSortKeys(in: index)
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
            return namePrecedes($0.name, $1.name, keys: sortNames)
        }
    }

    static func nameSortKeys(in index: WorkIndex) -> [String: String] {
        let songs = index.albums.flatMap(\.tracks)
        var sortNames: [String: String] = [:]
        for contributor in songs.flatMap({ $0.contributors ?? [] }) {
            if let sort = contributor.artist.sortName, !sort.isEmpty {
                let name = contributor.artist.name
                sortNames[name] = min(sortNames[name] ?? sort, sort)
            }
        }
        return sortNames
    }

    static func namePrecedes(_ lhs: String, _ rhs: String, keys: [String: String]) -> Bool {
        func sortName(_ name: String) -> String {
            keys[name] ?? "\(name.split(separator: " ").last.map(String.init) ?? name) \(name)"
        }
        let a = sortName(lhs)
        let b = sortName(rhs)
        return a == b ? lhs < rhs : a.localizedStandardCompare(b) == .orderedAscending
    }

    /// Every sort is one flat list. Newest added, Year and Last heard put the newest first; an album without the date
    /// of its sort follows the dated ones, A to Z, as list.js mediaOrder does.
    static func albums(_ albums: [WorkIndex.Album], by sort: ListPageSort) -> [WorkIndex.Album] {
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
    static func recordings(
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
    /// Find and the conditions of a visit. It notes each item that find keeps, because the filter sheet counts them.
    fileprivate struct Finder {
        let tokens: [String]
        /// Nil for a visit without conditions.
        let filters: SearchFilters?
        /// The `findRows`, `findPeople` and `findStates` of the page.
        var rows: [[String]] = []
        var people: [Int: String] = [:]
        var states: [Search.ItemState] = []
        private let namesOnly: Bool
        private let asksItem: Bool
        private let itemFilter: ItemFilter?
        let timing: ((TimingPart) -> Void)?

        init(_ visit: ListPageVisit, filters: SearchFilters?, timing: ((TimingPart) -> Void)?) {
            self.timing = timing
            tokens = Search.words(of: visit.findText)
            self.filters = filters
            // Find reads the text that the form shows, as list.js does: a rich line and a cover cell show the name and
            // the facts; a compact line and a face show the name. The count of a line never matches.
            namesOnly = visit.form == .compact || (visit.form == .grid && visit.kind.isPeople)
            asksItem = visit.conditions.askItem
            itemFilter = filters.map { ItemFilter(visit.conditions, filters: $0) }
        }

        /// Whether find and conditions keep an item. The line is built only when find reads its facts, and the state
        /// is read only for a condition that asks for it.
        mutating func keeps(
            _ item: any FilterItem, name: String, isFavourite: () -> Bool, line: () -> PageLine
        ) -> Bool {
            let facts = tokens.isEmpty || namesOnly ? [] : line().facts
            guard tokens.isEmpty || Search.matches(tokens, Search.words(of: ([name] + facts).joined(separator: " ")))
            else {
                return false
            }
            let recordings = item.recordingIDs
            people[rows.count] = item.performer
            rows.append(recordings)
            let own = asksItem ? item.state(isFavourite: isFavourite()) : Search.ItemState()
            if asksItem { states.append(own) }
            return itemFilter?.keeps(recordings: recordings, performer: item.performer) { own } ?? true
        }
    }

    /// What one kind puts on its page.
    fileprivate struct Content {
        struct Count {
            var label: String
            /// The section that a tap on the count opens. Works and recordings stand in the composer groups.
            var section: Section.ID?
        }

        var sections: [Section] = []
        /// The counts that the sentence names after the total.
        var counts: [Count] = []
        /// The items that the page shows.
        var count = 0
        /// Nil for Favourites, whose sentence says that it shows none.
        var isLibraryEmpty: Bool?
    }
}

extension ListPage.Content {
    /// One flat list, after the people of a random people row in the row's order.
    private init(
        lines: [PageLine], today names: [String] = [], form: ListPageForm? = nil, count: Int? = nil,
        isLibraryEmpty: Bool
    ) {
        self.count = count ?? lines.count
        self.isLibraryEmpty = isLibraryEmpty
        var seen = Set<String>()
        let today = names.compactMap { name in
            seen.insert(name).inserted ? lines.first { $0.name == name } : nil
        }
        let rest = lines.filter { !seen.contains($0.name) }
        if !today.isEmpty { sections.append(.init(id: .today, title: "Today", lines: today)) }
        if !rest.isEmpty { sections.append(.init(id: .all, title: "All others", lines: rest, form: form)) }
        if sections.count == 1 {
            // Without a Today heading, the sentence describes the order of every line.
            sections[0].lines = lines
            sections[0].title = nil
        } else {
            counts = sections.map { Count(label: $0.countLabel, section: $0.id) }
        }
    }

    static func people(
        _ everyone: [ListPage.Person], index: WorkIndex, listener: ListPage.Listener, visit: ListPageVisit,
        sort: ListPageSort, finder: inout ListPage.Finder
    ) -> Self {
        finder.timing?(.source)
        let people = everyone.filter { person in
            finder.keeps(
                person.item, name: person.name,
                isFavourite: { listener.people[person.name]?.isFavourite == true }, line: { person.line(listener) })
        }
        finder.timing?(.filter)
        let ordered = sort == .az ? people : ListPage.people(people, by: sort, in: index, listener: listener)
        finder.timing?(.order)
        let lines = ordered.map { $0.line(listener) }
        finder.timing?(.lines)
        return Self(lines: lines, today: visit.today, isLibraryEmpty: everyone.isEmpty)
    }

    static func albums(
        index: WorkIndex, listener: ListPage.Listener, sort: ListPageSort, finder: inout ListPage.Finder
    ) -> Self {
        let all = sort == .newest ? index.listNewestAlbumOrder.map { index.albums[$0] } : index.albums
        finder.timing?(.source)
        let albums = all.filter { album in
            finder.keeps(
                album, name: album.title, isFavourite: { listener.albums.contains(album.id) },
                line: { PageLine.album(album) })
        }
        finder.timing?(.filter)
        let ordered = sort == .az || sort == .newest ? albums : ListPage.albums(albums, by: sort)
        finder.timing?(.order)
        let lines = ordered.map { PageLine.album($0, isFavourite: listener.albums.contains($0.id)) }
        finder.timing?(.lines)
        return Self(lines: lines, isLibraryEmpty: index.albums.isEmpty)
    }

    static func recordings(
        index: WorkIndex, listener: ListPage.Listener, sort: ListPageSort, finder: inout ListPage.Finder
    ) -> Self {
        let all =
            sort == .heard
            ? index.listHeardRecordingOrder.map { index.listRecordings[$0] } : index.listRecordings
        finder.timing?(.source)
        let recordings = all.filter { item in
            finder.keeps(
                item.recording, name: item.work.title,
                isFavourite: { listener.isFavouriteRecording(item.recording) },
                // Facts do not depend on the favourite state, which the page asks once for each shown line.
                line: { PageLine.recording(item.recording, work: item.work) })
        }
        finder.timing?(.filter)
        finder.timing?(.order)
        let lines = recordings.map {
            PageLine.recording(
                $0.recording, work: $0.work, isFavourite: listener.isFavouriteRecording($0.recording))
        }
        finder.timing?(.lines)
        return Self(lines: lines, isLibraryEmpty: all.isEmpty)
    }

    /// A genre line shows its name and count, so find reads the name only. Conditions narrow every count, and a genre
    /// left without works hides.
    static func genres(
        filters: SearchFilters, conditions: [Search.Condition], finder: inout ListPage.Finder
    ) -> Self {
        let every = filters.genres(matching: [])
        let found = every.filter { Search.matches(finder.tokens, Search.words(of: $0.name)) }
        finder.rows = found.map(\.recordings)
        let names = Set(found.map(\.name))
        return Self(
            lines: (conditions.isEmpty ? every : filters.genres(matching: conditions))
                .filter { names.contains($0.name) }
                .map { PageLine.value($0.name, count: .works($0.works), destination: .genre($0.name)) },
            isLibraryEmpty: every.isEmpty)
    }

    /// Under find a line shows when its name matches, and Performers stays as the head of a matching subRole. Only the
    /// lines that match count.
    static func roles(index: WorkIndex, conditions: [Search.Condition], finder: inout ListPage.Finder) -> Self {
        let tokens = finder.tokens
        let all = RolesPage.lines(index: index, conditions: conditions, filters: finder.filters)
        let hit = { (line: RolesPage.Line) in Search.matches(tokens, Search.words(of: line.line.name)) }
        let shown = all.indices.filter { position in
            if hit(all[position]) { return true }
            guard !all[position].line.isIndented else { return false }
            return all[(position + 1)...].prefix { $0.line.isIndented }.contains(where: hit)
        }
        let kept = shown.map { all[$0] }
        finder.rows = kept.filter(hit).map(\.recordings)
        return Self(
            lines: kept.map(\.line), form: .compact, count: finder.rows.count,
            isLibraryEmpty: conditions.isEmpty && tokens.isEmpty && kept.isEmpty)
    }

    /// The Favourites page as list.js renderFavorites draws it. Each favourite is an item that find and conditions keep
    /// on its own. A composer group holds the favourite works and the works of favourite recordings, so a composer who
    /// only carries them heads a group too. Best known sorts the people; works and albums stay A to Z.
    static func favourites(
        index: WorkIndex, listener: ListPage.Listener, sort: ListPageSort, finder: inout ListPage.Finder
    ) -> Self {
        var content = Self()
        let performerListener = ListPage.Listener(people: listener.performers)
        let composers = ListPage.composers(in: index).filter { person in
            listener.people[person.name]?.isFavourite == true
                && finder.keeps(
                    person.item, name: person.name, isFavourite: { true }, line: { person.line(listener) })
        }
        var works = Set<String>()
        var recordings: [String: [WorkIndex.Recording]] = [:]
        for work in index.composers.flatMap(\.works) {
            if listener.works.contains(work.id),
                finder.keeps(work, name: work.title, isFavourite: { true }, line: { PageLine.work(work) })
            {
                works.insert(work.id)
            }
            for recording in work.recordings where listener.isFavouriteRecording(recording) {
                if finder.keeps(
                    recording, name: work.title, isFavourite: { true },
                    line: { PageLine.recording(recording, work: work) })
                {
                    recordings[work.id, default: []].append(recording)
                }
            }
        }
        var albums = index.albums.filter { album in
            listener.albums.contains(album.id)
                && finder.keeps(
                    album, name: album.title, isFavourite: { true }, line: { PageLine.album(album) })
        }
        // An album also stands in for its favourite recordings without a composer, which have no page of their own.
        // Conditions then test only those recordings.
        for part in index.uncreditedParts(where: listener.isFavouriteRecording)
        where !listener.albums.contains(part.id) {
            if finder.keeps(
                part, name: part.album.title, isFavourite: { true },
                line: { PageLine.album(part.album) })
            {
                albums.append(part.album)
            }
        }
        let performers = ListPage.performers(in: index).filter { person in
            listener.performers[person.name]?.isFavourite == true
                && finder.keeps(
                    person.item, name: person.name, isFavourite: { true },
                    line: { person.line(performerListener) })
        }

        let favourite = Set(composers.map(\.name))
        let carriers = ListPage.composers(in: index).filter { person in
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
            content.sections.append(
                .init(
                    id: .composers, title: "Composers", lines: groups, form: .grouped, shownCount: composers.count))
        }
        if !albums.isEmpty {
            content.sections.append(
                .init(
                    id: .albums, title: "Albums",
                    lines: ListPage.albums(albums, by: .az).map {
                        PageLine.album($0, isFavourite: listener.albums.contains($0.id))
                    },
                    form: .rich))
        }
        if !performers.isEmpty {
            content.sections.append(
                .init(
                    id: .performers, title: "Performers",
                    lines: ListPage.people(performers, by: sort, in: index, listener: performerListener)
                        .map { $0.line(performerListener) }, form: .rich))
        }
        let recordingCount = recordings.values.reduce(0) { $0 + $1.count }
        let named: [(count: Int, noun: WorkIndex.Recording.Noun, section: ListPage.Section.ID?)] = [
            (composers.count, .composerTitle, .composers),
            (works.count, .workTitle, nil),
            (recordingCount, .recordingTitle, nil),
            (albums.count, .albumTitle, .albums),
            (performers.count, .performerTitle, .performers),
        ]
        content.counts = named.filter { $0.count > 0 }.map {
            Count(label: WorkIndex.Recording.count($0.count, $0.noun), section: $0.section)
        }
        content.count = named.reduce(0) { $0 + $1.count }
        return content
    }
}

extension Array where Element == String {
    /// Joins from the left with a catalog pattern, so each language words its own "or" and "and".
    fileprivate func joined(by pattern: (String, String) -> String) -> String {
        dropFirst().reduce(first ?? "", pattern)
    }
}
