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

    /// The result rows of a page, each with its recordings. A row stays when one of its recordings passes; the
    /// sheet counts rows, not recordings.
    struct Pool: Sendable {
        /// The recordings of the rows. Nil holds every recording.
        fileprivate var members: Set<Int>?
        /// The rows of each recording, by position.
        fileprivate var rowsOf: [Int: [Int]] = [:]
        /// The recordings of each row.
        fileprivate var positions: [[Int]] = []
        /// The performer of each row that stands for one: a role condition asks what that person did.
        fileprivate var people: [Int: String] = [:]
        /// The state of each row, or empty for a page without item terms.
        fileprivate var states: [ItemState] = []

        init() {}

        fileprivate init(
            rows: [[Int]], people: [Int: String] = [:], states: [ItemState] = [], every: Bool = false
        ) {
            for (row, positions) in rows.enumerated() {
                for position in positions { rowsOf[position, default: []].append(row) }
            }
            positions = rows
            self.people = people
            self.states = states
            if !every { members = Set(rowsOf.keys) }
        }

        /// The rows that hold one of the recordings.
        fileprivate func rows(of positions: some Sequence<Int>, adding to: Set<Int> = []) -> Set<Int> {
            var rows = to
            for position in positions { rows.formUnion(rowsOf[position] ?? []) }
            return rows
        }
    }
}

/// The conditions of a search over the work index. It knows the search terms of each
/// recording, counts the result rows that a tap on a term leaves, and narrows the results of a text. It does no text
/// matching of its own: the pool of a text comes from the results of `Search`.
struct SearchFilters: Sendable {
    /// Invalidates cached Library rows when the prepared index changes.
    private(set) var revision = UUID()
    private var recordings: [WorkIndex.Recording] = []
    private var localPositions: Set<Int> = []
    /// The heard recordings by position, and the heard albums by ID.
    private var heardPositions: Set<Int> = []
    private var heardAlbums: Set<String> = []
    /// The terms of each recording, by its position.
    private var recordingPositions: [String: Int] = [:]
    private var terms: [Set<Search.Term>] = []
    private var roleTags = RoleTags()
    /// The recordings of each role key, by position. A role term matches its key, whatever its letter case.
    private var rolePositions: [String: Set<Int>] = [:]
    /// The recordings of each term, by position.
    private var postings: [Search.Term: [Int]] = [:]
    /// The terms of each scope, by name. A genre that every recording with a genre carries is not here.
    private var scopes: [Search.Scope: [Search.Term]] = [:]
    private var workRecordings: [String: [Int]] = [:]
    /// The ID of each recording, and the work that it counts as on Genres: a tagged work, else the recording itself.
    private var recordingIDs: [String] = []
    private var genreWorks: [String] = []
    private var albumRecordings: [String: [Int]] = [:]
    private var personRecordings: [String: [Int]] = [:]
    /// For each person and role label, the recordings that name the person in that role.
    private var personRoles: [String: [String: [Int]]] = [:]
    /// For each composer, the recordings of each of their works.
    private var composerWorks: [String: [[Int]]] = [:]
    /// The tagged works by title, every person and every album, for conditions without a text.
    private var works: [WorkIndex.Work] = []
    private var people: [Search.Person] = []
    private var albums: [WorkIndex.Album] = []
    /// The rows of a search without a text: every tagged work, every person and every album.
    private var everyRow = Search.Pool()

    init(index: WorkIndex, onThisIPhone: OnThisIPhone = .nothing) {
        var positions: [String: Int] = [:]
        let spelling = Self.genreSpelling(index)
        var genreCarriers = 0
        var genreCounts: [String: Int] = [:]
        // Album-only recordings carry conditions without adding a composer or a work result.
        let groups = index.composers + [WorkIndex.Composer(name: Song.unknownComposer, works: index.albumOnlyWorks)]
        for composer in groups {
            let composes = composer.name != Song.unknownComposer
            var byWork: [[Int]] = []
            for work in composer.works {
                var mine: [Int] = []
                for recording in work.recordings {
                    let position = terms.count
                    positions[recording.id] = position
                    mine.append(position)
                    recordingIDs.append(recording.id)
                    recordings.append(recording)
                    if recording.isHeard { heardPositions.insert(position) }
                    genreWorks.append(work.isTagged ? work.id : recording.id)
                    var own = Set<Search.Term>()
                    // The picker lists subRoles only; the main roles reach a condition from the Roles page.
                    for contributor in recording.songs.flatMap({ $0.contributors ?? [] }) {
                        guard let key = RoleTags.key(of: contributor) else { continue }
                        rolePositions[key, default: []].insert(position)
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
                        for name in line.names {
                            own.insert(Search.Term(scope: scope, name: name))
                            personRecordings[name, default: []].append(position)
                            personRoles[name, default: [:]][line.label, default: []].append(position)
                        }
                    }
                    for term in own { postings[term, default: []].append(position) }
                    terms.append(own)
                }
                workRecordings[work.id] = mine
                byWork.append(mine)
                if composes { personRecordings[composer.name, default: []] += mine }
            }
            if composes { composerWorks[composer.name] = byWork }
        }
        // A person in two roles of one recording counts it once.
        personRecordings = personRecordings.mapValues { Set($0).sorted() }
        // A genre that every recording with a genre carries filters nothing, such as Classical.
        let everywhere = Set(genreCounts.filter { $0.value == genreCarriers }.keys)
        scopes = Dictionary(
            uniqueKeysWithValues: Search.Scope.allCases.map { scope in
                (
                    scope,
                    postings.keys.filter { $0.scope == scope && (scope != .genres || !everywhere.contains($0.name)) }
                        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
                )
            })
        for album in index.albums {
            let mine = Set(album.tracks.compactMap { positions[WorkIndex.recordingID(of: $0)] })
            albumRecordings[album.id] = mine.sorted()
            if album.isHeard { heardAlbums.insert(album.id) }
        }
        recordingPositions = positions
        roleTags = index.roleTags
        works = index.composers.flatMap(\.works).filter(\.isTagged)
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        people = Search.people(in: index)
        albums = index.albums
        everyRow = Search.Pool(
            rows: works.map { workRecordings[$0.id] ?? [] } + people.map { recordings(of: $0) }
                + albums.map { albumRecordings[$0.id] ?? [] },
            people: Self.performers(people, from: works.count), every: true)
        update(onThisIPhone: onThisIPhone)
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
    var everyResult: Search.Results { Search.Results(works: works, people: people, albums: albums) }

    /// The genres of the recordings that pass the conditions, A to Z. A genre counts its works; a recording without
    /// a work tag counts as one work. `recordings` are the IDs of the recordings that carry the genre, before the
    /// conditions, so the filter sheet counts genre lines.
    func genres(matching conditions: [Search.Condition]) -> [(name: String, works: Int, recordings: [String])] {
        let passing = conditions.isEmpty ? nil : remaining(conditions, in: Search.Pool())
        return postings.compactMap { term, positions -> (name: String, works: Int, recordings: [String])? in
            guard term.scope == .genres else { return nil }
            let works = Set(positions.filter { passing?.contains($0) ?? true }.map { genreWorks[$0] })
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
        var pool = results.map(rows(of:)) ?? everyRow
        guard conditions.askItem else { return pool }
        let found = results ?? everyResult
        // In the order of the rows.
        pool.states = found.works.map { state(of: $0, favourites) }
        pool.states += found.people.map { state(of: $0, favourites) }
        pool.states += found.albums.map { state(of: $0, favourites) }
        return pool
    }

    private func rows(of results: Search.Results) -> Search.Pool {
        let rows =
            results.works.map { workRecordings[$0.id] ?? [] } + results.people.map(recordings(of:))
            + results.albums.map { albumRecordings[$0.id] ?? [] }
        return Search.Pool(rows: rows, people: Self.performers(results.people, from: results.works.count))
    }

    /// The rows of a page that lists its own items, each by the IDs of its recordings. They bound the terms of the
    /// sheet and its counts. `people` names the performer of each row that stands for one. `states` gives the state of
    /// each row; the counts of Favourites and Never heard need it.
    func pool(
        rows: [[String]], people: [Int: String] = [:], states: [Search.ItemState] = []
    ) -> Search.Pool {
        Search.Pool(rows: rows.map { $0.compactMap { recordingPositions[$0] } }, people: people, states: states)
    }

    // MARK: The state of a result, by the rules of its list page: one heard recording makes it heard.

    private func state(of work: WorkIndex.Work, _ favourites: Search.Favourites) -> Search.ItemState {
        .init(isFavourite: favourites.works.contains(work.id), isHeard: isHeard(workRecordings[work.id] ?? []))
    }

    /// A composer is heard through their works only, not through a recording that they perform on.
    private func state(of person: Search.Person, _ favourites: Search.Favourites) -> Search.ItemState {
        .init(
            isFavourite: favourites.people.contains(person.name),
            isHeard: person.composes
                ? (composerWorks[person.name] ?? []).contains(where: isHeard)
                : isHeard(personRecordings[person.name] ?? []))
    }

    private func state(of album: WorkIndex.Album, _ favourites: Search.Favourites) -> Search.ItemState {
        .init(isFavourite: album.isFavourite(starred: favourites.albums), isHeard: heardAlbums.contains(album.id))
    }

    private func isHeard(_ positions: [Int]) -> Bool { positions.contains { heardPositions.contains($0) } }

    /// The position of a recording, or nil for one that the index does not hold.
    func position(of recording: String) -> Int? { recordingPositions[recording] }

    /// The positions of the recordings that pass the conditions.
    func positions(matching conditions: [Search.Condition]) -> Set<Int> { remaining(conditions, in: Search.Pool()) }

    /// Whether a recording passes for the person as a performer: a role term asks whether the person holds the role
    /// there.
    func passes(_ conditions: [Search.Condition], person: String, at position: Int) -> Bool {
        conditions.allSatisfy { passes(position, $0, person: person) }
    }

    func passes(_ conditions: [Search.Condition], person: String, recording: String) -> Bool {
        position(of: recording).map { passes(conditions, person: person, at: $0) } ?? false
    }

    /// Search rows of people who do not compose: a composer row passes on the recording alone, as search.html does.
    private static func performers(_ people: [Search.Person], from start: Int) -> [Int: String] {
        var named: [Int: String] = [:]
        for (offset, person) in people.enumerated() where !person.composes {
            named[start + offset] = person.name
        }
        return named
    }

    /// All conditions must pass on the same recording, including for a person or album card.
    func recordings(matching conditions: [Search.Condition]) -> Set<String> {
        Set(positions(matching: conditions).map { recordingIDs[$0] })
    }

    /// The rows of the pool that the conditions leave.
    func count(_ conditions: [Search.Condition], in pool: Search.Pool) -> Int {
        slices(of: conditions, joining: nil, in: pool).reduce(0) { $0 + $1.count }
    }

    /// The rows of one state with the conditions that are left for their recordings. Conditions without an item term
    /// give one slice for all rows.
    private struct Slice {
        /// Nil holds the rows of every state.
        var state: Search.ItemState?
        var conditions: [Search.Condition]
        /// The open condition, or nil when the state already meets it and a term joined with "or" changes nothing.
        var open: Int?
        /// The recordings that pass, and those that pass without the open condition.
        var remain: Set<Int>
        var others: Set<Int>
        /// The rows that pass.
        var count = 0
    }

    private func slices(of conditions: [Search.Condition], joining: Int?, in pool: Search.Pool) -> [Slice] {
        let states: [Search.ItemState?] =
            conditions.askItem && !pool.states.isEmpty ? Set(pool.states).map { $0 } : [nil]
        return states.map { state in
            let rest: [(position: Int, condition: Search.Condition)] =
                state.map { conditions.remaining(for: $0) }
                ?? conditions.enumerated().map { (position: $0.offset, condition: $0.element) }
            let own = rest.map(\.condition)
            let open = joining.flatMap { joining in rest.firstIndex { $0.position == joining } }
            var slice = Slice(
                state: state, conditions: own, open: open, remain: remaining(own, in: pool), others: [])
            if let open {
                slice.others = remaining(own.enumerated().filter { $0.offset != open }.map(\.element), in: pool)
            }
            slice.count = rows(of: slice.remain, in: pool, passing: own, state: state).count
            return slice
        }
    }

    /// The rows of a slice after a tap on a term that joins the open condition, or that starts a condition.
    private func count(of slice: Slice, adding term: Search.Term, at posted: [Int], joining: Bool, in pool: Search.Pool)
        -> Int
    {
        guard joining else {
            let kept = Set(posted.filter { slice.remain.contains($0) })
            let narrowed = slice.conditions + [Search.Condition(terms: [term])]
            return rows(of: kept, in: pool, passing: narrowed, state: slice.state).count
        }
        guard let open = slice.open else { return slice.count }
        let condition = slice.conditions[open]
        let added = posted.filter { slice.others.contains($0) && !passes($0, condition) }
        var widened = slice.conditions
        widened[open].terms.append(term)
        return rows(of: slice.remain.union(added), in: pool, passing: widened, state: slice.state).count
    }

    /// The rows of the recordings. With a role condition a performer row stays only when the person holds the role
    /// on a recording that passes. `state` keeps the rows of that state only.
    private func rows(
        of positions: Set<Int>, in pool: Search.Pool, passing conditions: [Search.Condition],
        state: Search.ItemState? = nil
    ) -> Set<Int> {
        var rows = pool.rows(of: positions)
        if let state { rows = rows.filter { pool.states[$0] == state } }
        guard !pool.people.isEmpty, conditions.contains(where: { $0.terms.contains { $0.scope == .roles } }) else {
            return rows
        }
        return rows.filter { row in
            guard let person = pool.people[row] else { return true }
            return pool.positions[row].contains { position in
                positions.contains(position) && conditions.allSatisfy { passes(position, $0, person: person) }
            }
        }
    }

    /// The terms of one scope that a tap can pick, with the effect of the tap. `joining` is the condition that the
    /// next term joins with "or"; without it a term starts a new condition. `narrowing` keeps the terms whose name
    /// has a word that starts with each of its words. A term that would leave no row does not show.
    func choices(
        in scope: Search.Scope, conditions: [Search.Condition], joining: Int? = nil, narrowing: String = "",
        pool: Search.Pool
    ) -> [Search.Choice] {
        let joining = joining.flatMap { conditions.indices.contains($0) ? $0 : nil }
        let slices = self.slices(of: conditions, joining: joining, in: pool)
        let left = slices.reduce(0) { $0 + $1.count }
        // In "or" a term needs a recording that passes every other condition. As in filters.js, a condition with an
        // item term does not narrow this test.
        let available = joining.map { open in
            remaining(
                conditions.enumerated().filter { $0.offset != open && ![$0.element].askItem }.map(\.element), in: pool)
        }
        let used = Set(conditions.flatMap(\.terms))
        let tokens = Search.words(of: narrowing, unique: false)
        var choices: [Search.Choice] = []
        for term in scopes[scope] ?? [] {
            if !tokens.isEmpty, !Search.matches(tokens, Search.words(of: term.name)) { continue }
            // A term in use shows a check wherever it is used, and a tap on it removes it.
            if used.contains(term) {
                choices.append(Search.Choice(term: term, effect: .check, count: left))
                continue
            }
            let posted = postings(of: term)
            // Existing matches must not make an unrelated term available for "or".
            if let available, !posted.contains(where: { available.contains($0) }) { continue }
            let count = slices.reduce(0) {
                $0 + self.count(of: $1, adding: term, at: posted, joining: joining != nil, in: pool)
            }
            let effect: Search.Choice.Effect = joining != nil ? .or : conditions.isEmpty ? .start : .and
            let choice = Search.Choice(term: term, effect: effect, count: count)
            if choice.count > 0 || choice.effect == .check { choices.append(choice) }
        }
        return choices.sorted { lhs, rhs in
            if (lhs.effect == .check) != (rhs.effect == .check) { return lhs.effect == .check }
            if lhs.count != rhs.count { return lhs.count > rhs.count }
            return lhs.term.name.localizedStandardCompare(rhs.term.name) == .orderedAscending
        }
    }

    /// The results that pass the conditions, by the same filter as the lines of a list page and the cards of a Library
    /// row. Nil results stand for no text: every tagged work, every person and every album then counts as found, as the
    /// filter sheet lists them.
    func narrow(
        _ results: Search.Results?, by conditions: [Search.Condition], favourites: Search.Favourites = .init()
    ) -> Search.Filtered {
        guard !conditions.isEmpty else { return Search.Filtered(results: results ?? Search.Results()) }
        let filter = ItemFilter(conditions, filters: self)
        let found = results ?? everyResult
        var filtered = Search.Filtered()
        filtered.results.workTracks = found.workTracks
        filtered.results.albumTracks = found.albumTracks
        filtered.results.workNicknames = found.workNicknames
        for work in found.works {
            let passing = filter.passing(workRecordings[work.id] ?? []) { state(of: work, favourites) }
            guard passing?.isEmpty != true else { continue }
            filtered.results.works.append(work)
            filtered.matching[work.id] = passing?.count
        }
        filtered.results.people = found.people.compactMap { found in
            // A performer passes a role condition only where they hold the role themselves.
            let passing = filter.passing(
                personRecordings[found.name] ?? [], performer: found.composes ? nil : found.name
            ) { state(of: found, favourites) }
            guard let passing else { return found }
            return person(found, passing: passing)
        }
        filtered.results.albums = found.albums.filter { album in
            let passing = filter.passing(albumRecordings[album.id] ?? []) { state(of: album, favourites) }
            return passing?.isEmpty != true
        }
        return filtered
    }

    /// The recordings that `person(_:passing:)` counts for the person: their works and their recordings in each role.
    private func recordings(of person: Search.Person) -> [Int] {
        var mine = Set<Int>()
        for role in person.roles {
            if role.countsWorks {
                mine.formUnion((composerWorks[person.name] ?? []).joined())
            } else {
                mine.formUnion(personRoles[person.name]?[role.label] ?? [])
            }
        }
        return mine.sorted()
    }

    /// A person with the counts of each role over the recordings that pass, the biggest first. Nil when none pass.
    private func person(_ person: Search.Person, passing: Set<Int>) -> Search.Person? {
        var roles: [Search.Person.Role] = []
        for role in person.roles {
            var role = role
            if role.countsWorks {
                role.count = (composerWorks[person.name] ?? []).count(where: { $0.contains { passing.contains($0) } })
            } else {
                role.count = (personRoles[person.name]?[role.label] ?? []).count(where: { passing.contains($0) })
            }
            if role.count > 0 { roles.append(role) }
        }
        guard !roles.isEmpty else { return nil }
        var narrowed = person
        // The stable sort keeps the composer role first when two counts are equal, as `Search` orders them.
        narrowed.roles = roles.enumerated().sorted { ($1.element.count, $0.offset) < ($0.element.count, $1.offset) }
            .map(\.element)
        narrowed.recordings = (personRecordings[person.name] ?? []).count(where: { passing.contains($0) })
        return narrowed
    }

    private func remaining(_ conditions: [Search.Condition], in pool: Search.Pool) -> Set<Int> {
        if let members = pool.members {
            return members.filter { position in conditions.allSatisfy { passes(position, $0) } }
        }
        guard let first = conditions.first else { return Set(terms.indices) }
        // Every passing recording carries a term of the first condition, so its postings are the candidates.
        let candidates = Set(first.terms.flatMap(postings(of:)))
        return candidates.filter { position in conditions.dropFirst().allSatisfy { passes(position, $0) } }
    }

    private func postings(of term: Search.Term) -> [Int] {
        term.scope == .roles ? (rolePositions[term.name.lowercased()] ?? []).sorted() : postings[term] ?? []
    }

    /// Without a person a role term asks whether anybody on the recording holds the role.
    private func passes(_ position: Int, _ condition: Search.Condition, person: String? = nil) -> Bool {
        condition.terms.contains { term in
            if term == .onThisIPhone { return localPositions.contains(position) }
            guard term.scope == .roles else { return terms[position].contains(term) }
            guard let person else { return rolePositions[term.name.lowercased()]?.contains(position) == true }
            return roleTags.holds(person, term.name, on: recordingIDs[position])
        }
    }
}
