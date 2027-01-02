import Foundation
import Testing

@testable import Klassik

/// Compares the filter of Search with a plain one that keeps nothing between two taps: it reads the tags of every
/// recording again for every term.
@MainActor
struct FilterReferenceTests {
    private typealias Term = Search.Term
    private typealias Condition = Search.Condition

    private struct PlainFilter {
        let index: WorkIndex
        let marks: Search.Favourites
        let local: OnThisIPhone
        private var recordings: [String: (composer: String?, recording: WorkIndex.Recording)] = [:]

        init(index: WorkIndex, marks: Search.Favourites, local: OnThisIPhone) {
            self.index = index
            self.marks = marks
            self.local = local
            for composer in index.composers {
                for recording in composer.works.flatMap(\.recordings) {
                    recordings[recording.id] = (composer.name, recording)
                }
            }
            for recording in index.albumOnlyWorks.flatMap(\.recordings) { recordings[recording.id] = (nil, recording) }
        }

        func holds(_ term: Search.Term, _ id: String, person: String?) -> Bool {
            guard let (composer, recording) = recordings[id] else { return false }
            switch term.scope {
            case .genres:
                return recording.songs.flatMap(\.allGenres).contains { $0.lowercased() == term.name.lowercased() }
            case .composers:
                return composer == term.name
            case .conductors:
                return recording.principalNames.contains { $0.kind == .conductor && $0.names.contains(term.name) }
            case .performers:
                return recording.principalNames.contains { $0.kind != .conductor && $0.names.contains(term.name) }
            case .roles:
                return recording.songs.flatMap { $0.contributors ?? [] }.contains {
                    RoleTags.key(of: $0) == term.name.lowercased() && (person == nil || $0.artist.name == person)
                }
            case nil:
                return term == .onThisIPhone && local.isWhole(recording)
            }
        }

        /// The recordings of an item that pass. Nil when its state meets every condition.
        func matching(_ item: any FilterItem, isFavourite: Bool, _ conditions: [Search.Condition]) -> Int? {
            let rest = conditions.filter { condition in
                !(condition.terms.contains(.favourites) && isFavourite)
                    && !(condition.terms.contains(.neverHeard) && !item.isHeard)
            }
            guard !rest.isEmpty else { return nil }
            return item.recordingIDs.filter { id in
                rest.allSatisfy { $0.terms.contains { holds($0, id, person: item.performer) } }
            }.count
        }

        func narrow(_ found: Search.Results, by conditions: [Search.Condition]) -> Search.Filtered {
            var filtered = Search.Filtered()
            for work in found.works {
                let count = matching(work, isFavourite: marks.works.contains(work.id), conditions)
                guard count != 0 else { continue }
                filtered.results.works.append(work)
                filtered.matching[work.id] = count
            }
            for person in found.people {
                let isFavourite = marks.people.contains(person.name)
                if person.composes, let composer = index.composer(named: person.name),
                    matching(composer, isFavourite: isFavourite, conditions) != 0
                {
                    filtered.results.people.append(person)
                } else if let performer = index.performer(named: person.name),
                    matching(performer, isFavourite: isFavourite, conditions) != 0
                {
                    var person = person
                    person.roles.removeAll(where: \.countsWorks)
                    filtered.results.people.append(person)
                }
            }
            filtered.results.albums = found.albums.filter { album in
                matching(album, isFavourite: album.isFavourite(starred: marks.albums), conditions) != 0
            }
            return filtered
        }

        /// What the sheet lists of `terms`, which are in their order by name.
        func choices(
            _ terms: [Search.Term], found: Search.Results, conditions: [Search.Condition], joining: Int?
        ) -> [Search.Choice] {
            var ids = Set(found.works.flatMap(\.recordingIDs))
            ids.formUnion(found.albums.flatMap(\.recordingIDs))
            for person in found.people {
                ids.formUnion(index.composer(named: person.name)?.recordingIDs ?? [])
                ids.formUnion(index.performer(named: person.name)?.recordingIDs ?? [])
            }
            let others = conditions.enumerated().filter { $0.offset != joining && ![$0.element].askItem }.map(\.element)
            var choices: [Search.Choice] = []
            for term in terms {
                if conditions.contains(where: { $0.terms.contains(term) }) {
                    let left = narrow(found, by: conditions).results.rowCount
                    choices.append(.init(term: term, effect: .check, count: left))
                    continue
                }
                var after = conditions
                if let joining {
                    after[joining].terms.append(term)
                    let isAvailable = ids.contains { id in
                        holds(term, id, person: nil)
                            && others.allSatisfy { $0.terms.contains { holds($0, id, person: nil) } }
                    }
                    guard isAvailable else { continue }
                } else {
                    after.append(.init(terms: [term]))
                }
                let count = narrow(found, by: after).results.rowCount
                let effect: Search.Choice.Effect = joining != nil ? .or : conditions.isEmpty ? .start : .and
                if count > 0 { choices.append(.init(term: term, effect: effect, count: count)) }
            }
            let checks = choices.filter { $0.effect == .check }
            let counts = Set(choices.map(\.count)).sorted(by: >)
            return checks + counts.flatMap { count in choices.filter { $0.effect != .check && $0.count == count } }
        }
    }

    enum Fixture: CaseIterable {
        case works, roles, mixed
    }

    private static func library(
        _ fixture: Fixture
    ) -> (index: WorkIndex, marks: Search.Favourites, tracks: Set<String>, texts: [String]) {
        switch fixture {
        case .works:
            let index = SearchFiltersTests.index
            let work = index.composers.flatMap(\.works).first { $0.title == "Nocturne No. 1" }
            return (
                index,
                .init(
                    works: Set([work?.id].compactMap { $0 }), people: [SearchFiltersTests.dvorak, "Pia Nissimo"],
                    albums: ["Partitas"]),
                ["c1", "d9"], ["dvorak", "symphony"]
            )
        case .roles:
            return (
                RolesPageTests.index, .init(people: [RolesPageTests.mozart, "Alfred Brendel"]), ["d960"],
                ["schubert", "sonata"]
            )
        case .mixed:
            return (ItemConditionTests.mixed, ItemConditionTests.mixedMarks, ["suite"], ["brahms", "suite"])
        }
    }

    private static func cases(_ index: WorkIndex) -> [[Condition]] {
        let names = index.composers.map { Term(scope: .composers, name: $0.name) }
        let roles = ["arranger", "Conductor", "piano", "violin"].map { Term(scope: .roles, name: $0) }
        let conductor = Term(scope: .roles, name: "conductor")
        return [
            [], [.init(terms: [])], [.init(terms: [names[0]])], [.init(terms: [names[0]]), .init(terms: [names[1]])],
            [.init(terms: [.favourites])], [.init(terms: [.neverHeard])], [.init(terms: [.onThisIPhone])],
            [.init(terms: [.favourites, .neverHeard])], [.init(terms: [.favourites]), .init(terms: [.neverHeard])],
            [.init(terms: [.favourites, names[0]]), .init(terms: [.neverHeard, names[1]])],
            [.init(terms: [conductor])], [.init(terms: roles)], [.init(terms: roles), .init(terms: [names[0]])],
            [.init(terms: [.neverHeard, conductor]), .init(terms: [.onThisIPhone, names[1]])],
        ]
    }

    @Test(arguments: Fixture.allCases)
    func theKeptRowsGiveTheResultsAndTheTermsOfAPlainFilter(fixture: Fixture) {
        let (index, marks, tracks, texts) = Self.library(fixture)
        let local = OnThisIPhone(index: index, tracks: tracks)
        let filters = SearchFilters(index: index, onThisIPhone: local)
        let plain = PlainFilter(index: index, marks: marks, local: local)
        let everyTerm = Search.Scope.allCases.map { scope in
            filters.choices(in: scope, conditions: [], pool: filters.pool(of: nil)).map(\.term)
                .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
        #expect(!everyTerm[Search.Scope.composers.rawValue].isEmpty)
        let search = Search(index: index)
        let searches: [Search.Results?] = [nil] + texts.map { search.results(for: $0) }
        for found in searches {
            for conditions in Self.cases(index) {
                if !conditions.isEmpty {
                    let expected = plain.narrow(found ?? filters.everyResult, by: conditions)
                    for results in [found, found.map(filters.placing)] {
                        let filtered = filters.narrow(results, by: conditions, favourites: marks)
                        #expect(filtered.results.works.map(\.id) == expected.results.works.map(\.id), "\(conditions)")
                        #expect(filtered.results.people == expected.results.people, "\(conditions)")
                        #expect(filtered.results.albums.map(\.id) == expected.results.albums.map(\.id), "\(conditions)")
                        #expect(filtered.matching == expected.matching, "\(conditions)")
                    }
                }
                let pool = filters.pool(of: found, conditions: conditions, favourites: marks)
                for joining in [nil] + Array(conditions.indices) {
                    for scope in Search.Scope.allCases {
                        let choices = filters.choices(in: scope, conditions: conditions, joining: joining, pool: pool)
                        let expected = plain.choices(
                            everyTerm[scope.rawValue], found: found ?? filters.everyResult, conditions: conditions,
                            joining: joining)
                        #expect(choices == expected, "\(scope) after \(conditions), joining \(joining ?? -1)")
                    }
                }
            }
        }
    }

    /// The kept lines of people take the facts of the listener as the lines of a list page do.
    @Test func theKeptLinesReadAsNewOnes() {
        let index = ItemConditionTests.mixed
        let results = SearchFilters(index: index).everyResult
        let listener = ListPage.Listener(
            people: [
                index.composers[0].name: .init(years: "1833 to 1897", isFavourite: true),
                index.performers[0].name: .init(years: "1930 to 2004"),
            ], albums: [index.albums[0].id])
        let kept = Search.Filtered(results: results).lines(in: index, listener: listener)
        var plain = results
        plain.lineTemplates = nil
        #expect(kept == Search.Filtered(results: plain).lines(in: index, listener: listener))
        #expect(kept.composers.contains { $0.isFavourite && !$0.facts.isEmpty })
        #expect(kept.works.count == results.works.count)
    }

    /// A tag edit moves the recordings and keeps their number. A pool of the old index must then count nothing.
    @Test func anIndexOfEqualSizeRefusesThePoolsOfAnother() throws {
        let old = SearchFiltersTests.filters
        let filters = SearchFilters(
            index: WorkIndex(
                songs: SearchFiltersTests.songs.map { song in
                    guard song.composerName == SearchFiltersTests.bach else { return song }
                    return SearchFiltersTests.song(
                        song.id, album: song.id, composer: "Jan Dismas Zelenka", work: "Sonata \(song.id)",
                        genres: ["Piano"], people: [("performer", "oboe", "Otto Rohrblatt")])
                }))
        #expect(filters.recordings(matching: []).count == old.recordings(matching: []).count)
        let symphony = try #require(old.everyResult.works.first { $0.title == "Symphony No. 9" }?.recordings.first?.id)
        let before = try #require(old.position(of: symphony))
        let after = try #require(filters.position(of: symphony))
        #expect(before != after)

        let pools = [
            old.pool(of: nil), old.pool(of: SearchFiltersTests.search.results(for: "dvorak")),
            old.pool(rows: [[symphony]]),
        ]
        var downloaded = old
        downloaded.update(onThisIPhone: OnThisIPhone(index: SearchFiltersTests.index, tracks: ["d9"]))
        for pool in pools {
            #expect(filters.count([], in: pool) == 0)
            for scope in Search.Scope.allCases {
                #expect(filters.choices(in: scope, conditions: [], pool: pool).isEmpty, "\(scope)")
            }
            // A download moves no recording, so the pool still counts.
            #expect(downloaded.count([], in: pool) == old.count([], in: pool))
            #expect(downloaded.count([], in: pool) > 0)
        }
    }

    enum Edit: CaseIterable {
        case role, recordingAdded, recordingRemoved
    }

    /// The library before and after an edit, each with its index, its search and its filters.
    private struct Snapshot {
        let index: WorkIndex
        let search: Search
        let filters: SearchFilters

        init(_ edit: Edit? = nil) {
            func nocturne(_ id: String, album: String, role: String) -> Song {
                SearchFiltersTests.song(
                    id, album: album, composer: SearchFiltersTests.chopin, work: "Nocturne No. 1",
                    genres: ["Classical", "Piano"], people: [("performer", role, "Pia Nissimo")])
            }
            var songs = SearchFiltersTests.songs
            switch edit {
            case nil: break
            case .role: songs = songs.map { $0.id == "c1" ? nocturne("c1", album: "Nocturnes", role: "celesta") : $0 }
            case .recordingAdded: songs.append(nocturne("c3", album: "Recital", role: "piano"))
            case .recordingRemoved: songs.removeAll { $0.id == "c2" }
            }
            index = WorkIndex(songs: songs)
            search = Search(index: index)
            filters = SearchFilters(index: index)
        }
    }

    private static func lines(_ page: ResultsPage) -> [PageLine] {
        page.lines.composers + page.lines.works + page.lines.albums + page.lines.performers
    }

    /// After a sync the search and the filters finish at different times. Until both are done, a filtered page shows
    /// the rows, the lines and the counts of one index: that of the filters.
    @Test(arguments: Edit.allCases)
    func aFilteredPageShowsOneIndexWhileAnotherBuilds(edit: Edit) {
        let old = Snapshot()
        let new = Snapshot(edit)
        let visit = ResultsVisit(start: .init(term: Term(scope: .genres, name: "Piano")))
        for (text, edited) in [("n", true), ("chopin", false)] {
            // The search is late, then the filters are late.
            for (late, shown) in [(old, new), (new, old)] {
                let found = late.search.results(for: text)
                let whole = ResultsPage(
                    visit: visit, found: shown.search.results(for: text), filters: shown.filters, index: shown.index)
                if edited {
                    let other = ResultsPage(visit: visit, found: found, filters: late.filters, index: late.index)
                    #expect(whole.lines != other.lines, "The edit must change a line")
                }
                for results in [found, late.filters.placing(found), shown.filters.placing(found)] {
                    let page = ResultsPage(visit: visit, found: results, filters: shown.filters, index: new.index)
                    #expect(page.count > 0)
                    for line in Self.lines(page) { #expect(Self.lines(whole).contains(line), "\(line.name)") }
                    for work in page.filtered.results.works {
                        let acted = page.filtered.results.work(work.id)
                        #expect(acted?.recordings.map(\.id) == shown.index.work(work.id)?.recordings.map(\.id))
                    }
                    let pool = shown.filters.pool(of: results, conditions: visit.conditions)
                    #expect(shown.filters.count(visit.conditions, in: pool) == page.count)
                }
            }
        }
    }

    /// Without conditions the page shows the results of the text as one index gave them, until the next search ends.
    @Test(arguments: Edit.allCases)
    func aPageWithoutConditionsShowsTheIndexOfItsSearch(edit: Edit) {
        let old = Snapshot()
        let new = Snapshot(edit)
        var visit = ResultsVisit(start: .init(term: Term(scope: .genres, name: "Piano")))
        visit.conditions = []
        let found = old.search.results(for: "n")
        let page = ResultsPage(visit: visit, found: found, filters: new.filters, index: new.index)
        var plain = found
        plain.lineTemplates = nil
        #expect(page.lines == Search.Filtered(results: plain).lines(in: old.index, listener: .init()))
        #expect(page.count == found.rowCount)
    }

    /// The work that the new index lost leaves the filtered page, and its old pool counts nothing.
    @Test func aSmallerIndexDropsTheRowsThatItLost() {
        let old = SearchFiltersTests.filters
        let filters = SearchFilters(index: WorkIndex(songs: Array(SearchFiltersTests.songs.dropFirst(2))))
        let condition = [Condition(terms: [Term(scope: .composers, name: SearchFiltersTests.dvorak)])]
        let found = old.placing(SearchFiltersTests.search.results(for: "dvorak"))
        let filtered = filters.narrow(found, by: condition)
        #expect(filtered.results.works.map(\.title) == ["Symphony No. 9"])
        #expect(filters.choices(in: .composers, conditions: [], pool: old.pool(of: nil)).isEmpty)
        #expect(filters.count([], in: old.pool(of: nil)) == 0)
    }
}
