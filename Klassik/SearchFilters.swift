import Foundation

extension Search {
    /// The kinds of search terms that the filter sheet lists, one kind at a time.
    enum Scope: Int, CaseIterable, Identifiable, Sendable {
        case genres, composers, conductors, performers, roles

        var id: Int { rawValue }

        var title: String {
            switch self {
            case .genres: L("Genres")
            case .composers: L("Composers")
            case .conductors: L("Conductors")
            case .performers: L("Performers")
            case .roles: L("Roles")
            }
        }

        /// The prompt of the field that narrows the terms of this kind.
        var findPrompt: String {
            switch self {
            case .genres: L("Find in genres")
            case .composers: L("Find in composers")
            case .conductors: L("Find in conductors")
            case .performers: L("Find in performers")
            case .roles: L("Find in roles")
            }
        }
    }

    /// A role term names a performer's subRole as tagged, or one of the main roles by its key: the Roles page hands
    /// on "conductor", "lyricist" and "arranger", which the app words.
    struct Term: ConditionTerm {
        /// A switch term, such as On this iPhone, has no picker scope.
        let scope: Scope?
        let name: String
        /// What makes two terms equal. A genre is one term in every letter case: a saved row or search keeps its
        /// spelling, while the tags of the library decide the spelling that the pages show.
        private let key: String

        init(scope: Scope?, name: String) {
            self.scope = scope
            self.name = name
            key = scope == .genres ? name.lowercased() : name
        }

        static func == (lhs: Term, rhs: Term) -> Bool { lhs.scope == rhs.scope && lhs.key == rhs.key }

        func hash(into hasher: inout Hasher) {
            hasher.combine(scope)
            hasher.combine(key)
        }

        static let onThisIPhone = Term(scope: nil, name: "On this iPhone")

        /// The name as a chip and a sentence show it.
        var label: String {
            if self == .onThisIPhone { return L("On this iPhone") }
            if self == .favourites { return L("Favourites") }
            if self == .neverHeard { return L("Never heard") }
            guard scope == .roles, RoleTags.mainRoles.contains(name) else { return name }
            return Roles.word(name)
        }
    }

    typealias Condition = Klassik.Condition<Term>

    /// A term of the sheet, with what a tap on it does and the result rows that remain after the tap.
    struct Choice: Identifiable, Equatable, Sendable {
        enum Effect: Sendable {
            /// The first condition of the search.
            case start
            /// A new condition that joins the others with "and".
            case and
            /// The term joins the open condition with "or".
            case or
            /// The open condition holds the term. A tap removes it.
            case check
        }

        var term: Term
        var effect: Effect
        var count: Int
        var id: String { term.name }
    }

    /// The results that the conditions leave, with the counts that their rows show.
    struct Filtered: Sendable {
        var results = Results()
        /// For each shown work, its recordings that pass the conditions. A work without a count passes as a whole.
        var matching: [String: Int] = [:]
    }
}

/// The conditions of a search over the work index. It knows the search terms of each
/// recording, counts the result rows that a tap on a term leaves, and narrows the results of a text. It does no text
/// matching of its own: the pool of a text comes from the results of `Search`.
struct SearchFilters: Sendable {
    /// The facts of a `FilterItem`, worked out once because Search tests thousands of items on each key. Its
    /// recordings are positions.
    struct Item: Sendable {
        /// The place of the item in `works`, `people` or `albums`.
        var place = 0
        var positions: [Int] = []
        var performer: String?
        var isHeard = false
        /// The row of a composer as a performer.
        var performerRow: Int?

        func state(isFavourite: Bool) -> Search.ItemState { .init(isFavourite: isFavourite, isHeard: isHeard) }
    }

    private let lineTemplates: Search.LineTemplates
    /// The identity of the index. An update of the downloads keeps it, because no position moves.
    private let index: UUID

    /// Invalidates cached Library rows when the prepared index changes.
    private(set) var revision = UUID()
    private var recordings: [WorkIndex.Recording] = []
    private var localPositions: Set<Int> = []
    /// The terms of each recording, by its position.
    private var recordingPositions: [String: Int] = [:]
    private var terms: [Set<Search.Term>] = []
    private var roleTags = RoleTags()
    /// The recordings of each role key, by position. A role term matches its key, whatever its letter case.
    private var rolePositions: [String: [Int]] = [:]
    /// The recordings of each term, by position.
    private var postings: [Search.Term: [Int]] = [:]
    /// The terms of each scope, by name, with the words that the find field matches. A genre that every recording with
    /// a genre carries is not here.
    private var scopes: [Search.Scope: [(term: Search.Term, words: [String])]] = [:]
    /// The ID of each recording, and the work that it counts as on Genres: a tagged work, else the recording itself.
    private var recordingIDs: [String] = []
    private var genreWorks: [String] = []
    /// The items of Search, a row each, with the state of each without a favourite mark.
    private var items: [Item] = []
    private var states: [Search.ItemState] = []
    private var table: Search.RowTable
    /// The rows of works and albums by ID. A person who composes has the composer row.
    private var workRows: [String: Int] = [:]
    private var albumRows: [String: Int] = [:]
    private var personRows: [String: Int] = [:]
    /// The tagged works by title, every person and every album, for conditions without a text.
    private var works: [WorkIndex.Work] = []
    private var people: [Search.Person] = []
    private var albums: [WorkIndex.Album] = []
    /// The places of `everyResult`.
    private var everyPlaces: Search.Places?

    init(index: WorkIndex, onThisIPhone: OnThisIPhone = .nothing) {
        let tagged = index.composers.flatMap(\.works).filter(\.isTagged)
        lineTemplates = Search.LineTemplates(works: tagged, index: index)
        self.index = index.identity
        table = Search.RowTable(index: index.identity, positions: [], people: [], recordings: 0)
        var positions: [String: Int] = [:]
        let spelling = Self.genreSpelling(index)
        var genreCarriers = 0
        var genreCounts: [String: Int] = [:]
        // Album-only recordings carry conditions without adding a composer or a work result.
        let groups = index.composers + [WorkIndex.Composer(name: Song.unknownComposer, works: index.albumOnlyWorks)]
        for composer in groups {
            let composes = composer.name != Song.unknownComposer
            for work in composer.works {
                for recording in work.recordings {
                    let position = terms.count
                    positions[recording.id] = position
                    recordingIDs.append(recording.id)
                    recordings.append(recording)
                    genreWorks.append(work.isTagged ? work.id : recording.id)
                    var own = Set<Search.Term>()
                    // The picker lists subRoles only; the main roles reach a condition from the Roles page.
                    for contributor in recording.songs.flatMap({ $0.contributors ?? [] }) {
                        guard let key = RoleTags.key(of: contributor) else { continue }
                        if rolePositions[key]?.last != position { rolePositions[key, default: []].append(position) }
                        if let spelled = index.roleTags.spelling[key] {
                            own.insert(Search.Term(scope: .roles, name: spelled))
                        }
                    }
                    let genres = Set(recording.songs.flatMap(\.allGenres).map { spelling[$0.lowercased()] ?? $0 })
                    if !genres.isEmpty { genreCarriers += 1 }
                    for genre in genres {
                        own.insert(Search.Term(scope: .genres, name: genre))
                        genreCounts[genre, default: 0] += 1
                    }
                    if composes { own.insert(Search.Term(scope: .composers, name: composer.name)) }
                    for line in recording.principalNames {
                        let scope: Search.Scope = line.kind == .conductor ? .conductors : .performers
                        for name in line.names { own.insert(Search.Term(scope: scope, name: name)) }
                    }
                    for term in own { postings[term, default: []].append(position) }
                    terms.append(own)
                }
            }
        }
        // A genre that every recording with a genre carries filters nothing, such as Classical.
        let everywhere = Set(genreCounts.filter { $0.value == genreCarriers }.keys)
        for scope in Search.Scope.allCases {
            scopes[scope] = postings.keys
                .filter { $0.scope == scope && (scope != .genres || !everywhere.contains($0.name)) }
                .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
                .map { (term: $0, words: Search.words(of: $0.name)) }
        }
        recordingPositions = positions
        roleTags = index.roleTags
        works = tagged.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        people = Search.people(in: index)
        albums = index.albums
        addItems(of: index)
        update(onThisIPhone: onThisIPhone)
    }

    /// Gives each work, person and album of a search without a text its row. A composer who also performs has two.
    private mutating func addItems(of index: WorkIndex) {
        var results: [Int] = []
        func add(_ source: some FilterItem, at place: Int, countingAs result: Int? = nil) -> Int {
            let row = items.count
            items.append(
                Item(
                    place: place, positions: source.recordingIDs.compactMap { recordingPositions[$0] }.sorted(),
                    performer: source.performer, isHeard: source.isHeard))
            results.append(result ?? row)
            return row
        }
        for (place, work) in works.enumerated() {
            let row = add(work, at: place)
            workRows[work.id] = row
        }
        for (place, person) in people.enumerated() {
            let composer = index.composer(named: person.name).map { add($0, at: place) }
            let performer = index.performer(named: person.name).map { add($0, at: place, countingAs: composer) }
            personRows[person.name] = composer ?? performer
            if let composer { items[composer].performerRow = performer }
        }
        for (place, album) in albums.enumerated() {
            let row = add(album, at: place)
            albumRows[album.id] = row
        }
        states = items.map { $0.state(isFavourite: false) }
        table = Search.RowTable(
            index: self.index, positions: items.map(\.positions), people: items.map(\.performer), results: results,
            recordings: terms.count)
        everyPlaces = places(of: everyResult)
    }

    /// Play data changes no search term or row position.
    mutating func updatePlay(_ song: Song, in index: WorkIndex) {
        revision = UUID()
        guard self.index == index.identity else { return }
        let workID = WorkIndex.workKey(song)
        let work = index.work(workID)
        if let work, let row = workRows[workID] {
            works[items[row].place] = work
            setHeard(work.isHeard, at: row)
        }
        let composerName = work?.composer ?? song.composerName
        if let composer = index.composer(named: composerName), let row = personRows[composer.name] {
            setHeard(composer.isHeard, at: row)
        }
        if let position = recordingPositions[WorkIndex.recordingID(of: song)] {
            recordings[position].updatePlay(song)
            for name in recordings[position].listedPerformers {
                guard let performer = index.performer(named: name), let row = personRows[name] else { continue }
                setHeard(performer.isHeard, at: items[row].performerRow ?? row)
            }
        }
        if let album = index.album(song.albumKey), let row = albumRows[album.id] {
            albums[items[row].place] = album
            setHeard(album.isHeard, at: row)
        }
    }

    private mutating func setHeard(_ heard: Bool, at row: Int) {
        items[row].isHeard = heard
        states[row].isHeard = heard
    }

    /// Downloads and cache eviction change this term without rebuilding the tagged search index.
    mutating func update(onThisIPhone: OnThisIPhone) {
        let local = recordings.indices.filter { onThisIPhone.isWhole(recordings[$0]) }
        guard postings[.onThisIPhone] != local else { return }
        postings[.onThisIPhone] = local
        localPositions = Set(local)
        revision = UUID()
    }

    /// Tags that differ only in letter case are one genre, spelled as most songs spell it.
    private static func genreSpelling(_ index: WorkIndex) -> [String: String] {
        var counts: [String: [String: Int]] = [:]
        for song in (index.composers.flatMap(\.works) + index.albumOnlyWorks).flatMap(\.recordings).flatMap(\.songs) {
            for genre in song.allGenres {
                counts[genre.lowercased(), default: [:]][genre, default: 0] += 1
            }
        }
        return counts.compactMapValues(Spelling.mostCommon)
    }

    /// Every result row of a search without a text and without conditions: the Results page with no condition left.
    var everyResult: Search.Results {
        Search.Results(
            works: works, people: people, albums: albums, lineTemplates: lineTemplates, places: everyPlaces)
    }

    /// The genres of the recordings that pass the conditions, A to Z. A genre counts its works; a recording without
    /// a work tag counts as one work. `recordings` are the IDs of the recordings that carry the genre, before the
    /// conditions, so the filter sheet counts genre lines.
    func genres(matching conditions: [Search.Condition]) -> [(name: String, works: Int, recordings: [String])] {
        let passing = conditions.isEmpty ? nil : flags(matching: conditions)
        return postings.compactMap { term, positions -> (name: String, works: Int, recordings: [String])? in
            guard term.scope == .genres else { return nil }
            let works = Set(positions.filter { passing?[$0] ?? true }.map { genreWorks[$0] })
            guard !works.isEmpty else { return nil }
            return (term.name, works.count, positions.map { recordingIDs[$0] })
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// The rows of a search: the works, people and albums that its text found. Nil results stand for no text; the
    /// rows are then those that `narrow` finds without a text. The rows keep their state only for conditions that ask
    /// for it.
    func pool(
        of results: Search.Results?, conditions: [Search.Condition] = [], favourites: Search.Favourites = .init()
    ) -> Search.Pool {
        let asksItem = conditions.askItem
        var pool = Search.Pool(table: table, states: asksItem ? states : [])
        if results == nil && !asksItem { return pool }
        let found = results ?? everyResult
        let rows = places(of: found).rows
        if results != nil {
            var shown = [Bool](repeating: false, count: items.count)
            for case let row? in rows {
                shown[row] = true
                if let performer = items[row].performerRow { shown[performer] = true }
            }
            pool.shown = shown
        }
        guard conditions.askFavourite else { return pool }
        for (place, work) in found.works.enumerated() where favourites.works.contains(work.id) {
            if let row = rows[place] { pool.states[row].isFavourite = true }
        }
        for (place, person) in found.people.enumerated() where favourites.people.contains(person.name) {
            guard let row = rows[found.works.count + place] else { continue }
            pool.states[row].isFavourite = true
            if let performer = items[row].performerRow { pool.states[performer].isFavourite = true }
        }
        guard !favourites.albums.isEmpty else { return pool }
        for case let row? in rows.dropFirst(found.works.count + found.people.count) {
            let isFavourite = albums[items[row].place].isFavourite(starred: favourites.albums)
            if isFavourite { pool.states[row].isFavourite = true }
        }
        return pool
    }

    /// The results with their rows. Search asks for them off the main actor, so that a tap on a filter looks up no
    /// result by its name.
    func placing(_ results: Search.Results) -> Search.Results {
        var placed = results
        placed.places = places(of: results)
        return placed
    }

    /// The places of another index say nothing here, so the results are then looked up again.
    private func places(of results: Search.Results) -> Search.Places {
        if let places = results.places, places.table === table { return places }
        var rows: [Int?] = results.works.map { workRows[$0.id] }
        rows += results.people.map { personRows[$0.name] }
        rows += results.albums.map { albumRows[$0.id] }
        return Search.Places(table: table, rows: rows)
    }

    /// The rows of a page that lists its own items, each by the IDs of its recordings. They bound the terms of the
    /// sheet and its counts. `people` names the performer of each row that stands for one. `states` gives the state of
    /// each row; the counts of Favourites and Never heard need it.
    func pool(
        rows: [[String]], people: [Int: String] = [:], states: [Search.ItemState] = []
    ) -> Search.Pool {
        Search.Pool(
            table: Search.RowTable(
                index: index, positions: rows.map { $0.compactMap { recordingPositions[$0] } },
                people: rows.indices.map { people[$0] }, recordings: terms.count),
            states: states)
    }

    /// The position of a recording, or nil for one that the index does not hold.
    func position(of recording: String) -> Int? { recordingPositions[recording] }

    /// Whether each recording passes the conditions, by position. Without a person a role term asks whether anybody on
    /// the recording holds the role.
    func flags(matching conditions: [Search.Condition]) -> [Bool] {
        var passing = [Bool](repeating: true, count: terms.count)
        for condition in conditions {
            var holds = [Bool](repeating: false, count: terms.count)
            for term in condition.terms {
                for position in postings(of: term) { holds[position] = true }
            }
            for position in holds.indices where !holds[position] { passing[position] = false }
        }
        return passing
    }

    /// Whether a recording passes for the person as a performer: a role term asks whether the person holds the role
    /// there.
    func passes(_ conditions: [Search.Condition], person: String, at position: Int) -> Bool {
        conditions.allSatisfy { passes(position, $0, person: person) }
    }

    func passes(_ conditions: [Search.Condition], person: String, recording: String) -> Bool {
        position(of: recording).map { passes(conditions, person: person, at: $0) } ?? false
    }

    /// All conditions must pass on the same recording, including for a person or album card.
    func recordings(matching conditions: [Search.Condition]) -> Set<String> {
        Set(zip(recordingIDs, flags(matching: conditions)).filter { $0.1 }.map { $0.0 })
    }

    /// The rows of the pool that the conditions leave.
    func count(_ conditions: [Search.Condition], in pool: Search.Pool) -> Int {
        isCurrent(pool) ? split(pool, by: conditions, joining: nil).left : 0
    }

    /// A sheet can draw once more with the pool of an index that left. Its positions say nothing here.
    private func isCurrent(_ pool: Search.Pool) -> Bool { pool.table.index == index }

    /// What the rows of one state must still meet. Conditions without an item term give one slice for all rows.
    private struct Slice {
        var conditions: [Search.Condition]
        /// The open condition, or nil when the state already meets it and a term joined with "or" changes nothing.
        var open: Int?
        /// With a role condition a performer row stays only when the person holds the role on a recording that passes.
        var asksRole: Bool
    }

    /// The rows of a pool with their slices, and the results that the conditions leave.
    private struct Split {
        var slices: [Slice] = []
        /// For each slice, whether a further term can keep a recording: one that passes, or for "or" one that passes
        /// without the open condition.
        var candidates: [[Bool]] = []
        /// Whether any slice accepts the recording, before the count visits its rows.
        var anyCandidate: [Bool]
        /// The slice of each row, or nil for a row that the page does not show.
        var sliceOf: [Int?]
        /// Whether each result stays.
        var kept: [Bool]
        var left = 0
    }

    private func split(_ pool: Search.Pool, by conditions: [Search.Condition], joining: Int?) -> Split {
        let table = pool.table
        let rows = table.positions.indices
        var split = Split(
            anyCandidate: [Bool](repeating: false, count: terms.count),
            sliceOf: [Int?](repeating: nil, count: rows.count), kept: [Bool](repeating: false, count: rows.count))
        var passing: [[Bool]] = []
        let asksState = conditions.askItem && !pool.states.isEmpty
        var sliceOfState = [Int?](repeating: nil, count: Search.ItemState.all.count)
        for row in rows where pool.shows(row) {
            let state = asksState ? pool.states[row] : Search.ItemState()
            let place: Int
            if let known = sliceOfState[state.index] {
                place = known
            } else {
                place = split.slices.count
                sliceOfState[state.index] = place
                var slice = Slice(conditions: conditions, open: joining, asksRole: conditions.askRole)
                if asksState {
                    let rest = conditions.remaining(for: state)
                    slice.conditions = rest.map(\.condition)
                    slice.open = joining.flatMap { joining in rest.firstIndex { $0.position == joining } }
                    slice.asksRole = slice.conditions.askRole
                }
                let remain = flags(matching: slice.conditions)
                split.slices.append(slice)
                passing.append(remain)
                let candidate = joining == nil ? remain : candidates(joining: slice)
                split.candidates.append(candidate)
                if split.slices.count == 1 {
                    split.anyCandidate = candidate
                } else {
                    for position in candidate.indices where candidate[position] {
                        split.anyCandidate[position] = true
                    }
                }
            }
            split.sliceOf[row] = place
            let slice = split.slices[place]
            let person = slice.asksRole ? table.people[row] : nil
            let stays = table.positions[row].contains { position in
                passing[place][position]
                    && (person.map { passes(slice.conditions, person: $0, at: position) } ?? true)
            }
            let result = table.results[row]
            if stays && !split.kept[result] {
                split.kept[result] = true
                split.left += 1
            }
        }
        return split
    }

    private func candidates(joining slice: Slice) -> [Bool] {
        guard let open = slice.open else { return [Bool](repeating: false, count: terms.count) }
        return flags(matching: slice.conditions.enumerated().filter { $0.offset != open }.map(\.element))
    }

    /// The results after a tap on a term that joins the open condition, or that starts a condition. `counted` holds for
    /// each result the last turn that counted it, so that no term clears it.
    private func count(
        adding term: Search.Term, at posted: [Int], joining: Bool, to split: Split, in table: Search.RowTable,
        turn: Int, counted: inout [Int]
    ) -> Int {
        // The conditions of each slice after the tap, for a slice that asks what a performer did.
        let asked = split.slices.map { slice -> [Search.Condition]? in
            guard slice.asksRole || term.scope == .roles else { return nil }
            var conditions = slice.conditions
            if let open = slice.open {
                conditions[open].terms.append(term)
            } else if !joining {
                conditions.append(Search.Condition(terms: [term]))
            }
            return conditions
        }
        var count = joining ? split.left : 0
        for position in posted where split.anyCandidate[position] {
            for row in table.rowsOf[position] {
                guard let place = split.sliceOf[row], split.candidates[place][position] else { continue }
                let result = table.results[row]
                if counted[result] == turn || (joining && split.kept[result]) { continue }
                if let conditions = asked[place], let person = table.people[row],
                    !passes(conditions, person: person, at: position)
                {
                    continue
                }
                counted[result] = turn
                count += 1
            }
        }
        return count
    }

    /// The terms of one scope that a tap can pick, with the effect of the tap. `joining` is the condition that the
    /// next term joins with "or"; without it a term starts a new condition. `narrowing` keeps the terms whose name
    /// has a word that starts with each of its words. A term that would leave no row does not show.
    func choices(
        in scope: Search.Scope, conditions: [Search.Condition], joining: Int? = nil, narrowing: String = "",
        pool: Search.Pool
    ) -> [Search.Choice] {
        guard isCurrent(pool) else { return [] }
        let joining = joining.flatMap { conditions.indices.contains($0) ? $0 : nil }
        let split = self.split(pool, by: conditions, joining: joining)
        // In "or" a term needs a recording that passes every other condition. As in filters.js, a condition with an
        // item term does not narrow this test.
        let available = joining.map { open in
            flags(
                matching: conditions.enumerated().filter { $0.offset != open && ![$0.element].askItem }
                    .map(\.element))
        }
        let used = Set(conditions.flatMap(\.terms))
        let tokens = Search.words(of: narrowing, unique: false)
        let effect: Search.Choice.Effect = joining != nil ? .or : conditions.isEmpty ? .start : .and
        var counted = [Int](repeating: -1, count: pool.table.results.count)
        var choices: [Search.Choice] = []
        for (turn, listed) in (scopes[scope] ?? []).enumerated() {
            let term = listed.term
            if !tokens.isEmpty, !Search.matches(tokens, listed.words) { continue }
            // A term in use shows a check wherever it is used, and a tap on it removes it.
            if used.contains(term) {
                choices.append(Search.Choice(term: term, effect: .check, count: split.left))
                continue
            }
            let posted = postings(of: term)
            // Existing matches must not make an unrelated term available for "or".
            if let available,
                !posted.contains(where: { available[$0] && pool.table.rowsOf[$0].contains(where: pool.shows) })
            {
                continue
            }
            let count = self.count(
                adding: term, at: posted, joining: joining != nil, to: split, in: pool.table, turn: turn,
                counted: &counted)
            if count > 0 { choices.append(Search.Choice(term: term, effect: effect, count: count)) }
        }
        // The scope lists its terms by name, so the place decides between equal counts.
        return choices.enumerated().sorted { lhs, rhs in
            let (a, b) = (lhs.element, rhs.element)
            if (a.effect == .check) != (b.effect == .check) { return a.effect == .check }
            return a.count != b.count ? a.count > b.count : lhs.offset < rhs.offset
        }
        .map(\.element)
    }

    /// The results that pass the conditions, by the same filter as the lines of a list page and the cards of a Library
    /// row. Nil results stand for no text: every tagged work, every person and every album then counts as found, as the
    /// filter sheet lists them.
    ///
    /// After a sync the search and the filters finish at different times, so `results` can come from another index.
    /// They only say what the text found: every row, line and count comes from the index of this filter.
    func narrow(
        _ results: Search.Results?, by conditions: [Search.Condition], favourites: Search.Favourites = .init()
    ) -> Search.Filtered {
        guard !conditions.isEmpty else { return Search.Filtered(results: results ?? Search.Results()) }
        let filter = ItemFilter(conditions, filters: self)
        let found = results ?? everyResult
        let rows = places(of: found).rows
        // A lookup of each result in the marks costs as much as the test itself.
        let marks = conditions.askFavourite ? favourites : Search.Favourites()
        var filtered = Search.Filtered()
        filtered.results.lineTemplates = lineTemplates
        filtered.results.workTracks = found.workTracks
        filtered.results.albumTracks = found.albumTracks
        filtered.results.workNicknames = found.workNicknames
        for case let row? in rows.prefix(found.works.count) {
            let work = works[items[row].place]
            let matching = filter.matching(items[row], isFavourite: marks.works.contains(work.id))
            guard matching != 0 else { continue }
            filtered.results.works.append(work)
            if let matching { filtered.matching[work.id] = matching }
        }
        for case var row? in rows.dropFirst(found.works.count).prefix(found.people.count) {
            let person = people[items[row].place]
            let isFavourite = marks.people.contains(person.name)
            if items[row].performer == nil {
                if filter.keeps(items[row], isFavourite: isFavourite) {
                    filtered.results.people.append(person)
                    continue
                }
                // A composer whose works do not pass can still be a result as a performer, as on Performers.
                guard let performer = items[row].performerRow else { continue }
                row = performer
            }
            guard filter.keeps(items[row], isFavourite: isFavourite) else { continue }
            var performer = person
            performer.roles.removeAll(where: \.countsWorks)
            filtered.results.people.append(performer)
        }
        for case let row? in rows.dropFirst(found.works.count + found.people.count) {
            let album = albums[items[row].place]
            let isFavourite = !marks.albums.isEmpty && album.isFavourite(starred: marks.albums)
            if filter.keeps(items[row], isFavourite: isFavourite) { filtered.results.albums.append(album) }
        }
        return filtered
    }

    private func postings(of term: Search.Term) -> [Int] {
        term.scope == .roles ? rolePositions[term.name.lowercased()] ?? [] : postings[term] ?? []
    }

    private func passes(_ position: Int, _ condition: Search.Condition, person: String) -> Bool {
        condition.terms.contains { term in
            if term == .onThisIPhone { return localPositions.contains(position) }
            guard term.scope == .roles else { return terms[position].contains(term) }
            return roleTags.holds(person, term.name, on: recordingIDs[position])
        }
    }
}
