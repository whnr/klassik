import Foundation
import Testing

@testable import Klassik

@MainActor
struct OnThisIPhoneFilterTests {
    @Test func composerlessDownloadKeepsItsAlbumAndTaggedPerformer() throws {
        let song = SearchFiltersTests.song(
            "u", album: "Mystery", composer: "", work: "Lost Piece", genres: ["Chamber"],
            people: [("performer", "piano", "Pia Nissimo")])
        let index = WorkIndex(songs: [song])
        let local = OnThisIPhone(index: index, tracks: ["u"])
        #expect(local.hasAny(person: "Pia Nissimo"))
        #expect(!local.hasAny(person: Song.unknownComposer))
        let page = LibraryPage(
            index: index, favourites: .init(), rows: [LibraryRowSetup(kind: .iphone)], date: .now,
            onThisIPhone: local)
        let card = try #require(page.sections.first?.cards.first)
        #expect(card.page == .album("Mystery"))
    }

    @Test func localTermJoinsWithAndOrAndFollowsAvailability() {
        let index = SearchFiltersTests.index
        var filters = SearchFilters(index: index)
        let local = Search.Condition(terms: [.onThisIPhone])
        #expect(filters.recordings(matching: [local]).isEmpty)
        filters.update(onThisIPhone: OnThisIPhone(index: index, tracks: ["d9", "c1"]))
        let chopin = Search.Term(scope: .composers, name: SearchFiltersTests.chopin)
        let dvorak = Search.Term(scope: .composers, name: SearchFiltersTests.dvorak)
        let names = { (conditions: [Search.Condition]) in
            filters.narrow(nil, by: conditions).results.works.map(\.title).sorted()
        }
        #expect(names([local]) == ["Nocturne No. 1", "Symphony No. 9"])
        #expect(names([local, .init(terms: [dvorak])]) == ["Symphony No. 9"])
        #expect(
            names([.init(terms: [.onThisIPhone, chopin])]) == ["Ballade No. 1", "Nocturne No. 1", "Symphony No. 9"])
        filters.update(onThisIPhone: .nothing)
        #expect(filters.recordings(matching: [local]).isEmpty)
    }

    @Test func localTermSurvivesStoredConditionsWithoutAKindWord() throws {
        let recent = RecentSearch(text: "", conditions: RecentSearch.terms(of: [.init(terms: [.onThisIPhone])]))
        let restored = try JSONDecoder().decode(RecentSearch.self, from: JSONEncoder().encode(recent))
        #expect(restored.searchConditions == [.init(terms: [.onThisIPhone])])
        #expect(restored.conditionLine == L("On this iPhone"))
    }

    @Test func libraryKeepsEmptyLocalRowAndOpensFilteredRecordings() throws {
        #expect(LibraryRows.standard.last?.kind == .iphone)
        let page = LibraryPage(index: WorkIndex(), favourites: .init(), rows: LibraryRows.standard, date: .now)
        let row = try #require(page.sections.last)
        #expect(row.kindName == "iphone")
        #expect(row.cards.isEmpty)
        #expect(row.hint == L("Recordings that you download or play show here."))
        guard case .recordings(let start) = row.titlePage else {
            Issue.record("The local row must open Recordings")
            return
        }
        #expect(start.conditions == [.init(terms: [.onThisIPhone])])
    }

    @Test func libraryGroupsWholeAlbumsAndExcludesPartialRecordings() throws {
        var songs = SearchFiltersTests.songs
        songs[1].track = 2
        var secondMovement = songs[3]
        secondMovement.id = "c1-second"
        secondMovement.track = 2
        songs.append(secondMovement)
        let index = WorkIndex(songs: songs)
        func cards(_ tracks: Set<String>) -> [LibraryPage.Card] {
            LibraryPage(
                index: index, favourites: .init(), rows: [LibraryRowSetup(kind: .iphone)], date: .now,
                onThisIPhone: OnThisIPhone(index: index, tracks: tracks)
            ).sections.first?.cards ?? []
        }
        let whole = cards(["d9", "d8", "c1"])
        #expect(whole.map(\.name) == ["Dvořák Symphonies"])
        #expect(whole.first?.page == .album("Dvořák Symphonies"))
        let some = cards(["d9", "c1", "c1-second"])
        #expect(Set(some.map(\.name)) == ["Symphony No. 9", "Nocturne No. 1"])
        #expect(some.allSatisfy { if case .recording = $0.page { true } else { false } })
    }

    @Test func listSummaryGivesLocalConditionItsOwnClause() {
        let index = SearchFiltersTests.index
        let filters = SearchFilters(index: index, onThisIPhone: OnThisIPhone(index: index, tracks: ["c1"]))
        var visit = ListPageVisit(kind: .recordings, conditions: [.init(terms: [.onThisIPhone])])
        let page = ListPage(index: index, listener: .init(), visit: visit, date: .now, searchFilters: filters)
        #expect(page.count == 1)
        #expect(page.sentence == "1\u{00A0}Recording; sorted by last heard; on this iPhone")
        visit.conditions = [.init(terms: [.onThisIPhone, .init(scope: .composers, name: SearchFiltersTests.chopin)])]
        let either = ListPage(index: index, listener: .init(), visit: visit, date: .now, searchFilters: filters)
        #expect(either.count == 2)
        #expect(either.sentence.contains("filtered by on this iPhone or Composer is Frédéric Chopin"))
    }
}
