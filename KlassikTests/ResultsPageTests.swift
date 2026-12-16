import Foundation
import Testing

@testable import Klassik

/// The Results page at its model: Search for one term, with Search's results, sections and counts. The library is that
/// of `SearchFiltersTests`.
struct ResultsPageTests {
    typealias Condition = Search.Condition

    static let piano = Search.Term(scope: .genres, name: "Piano")
    static let filters = SearchFiltersTests.filters
    static let index = SearchFiltersTests.index

    private func page(_ visit: ResultsVisit, found: Search.Results? = nil) -> ResultsPage {
        ResultsPage(visit: visit, found: found, filters: Self.filters, index: Self.index)
    }

    /// The lines that Search shows for the same text and conditions.
    private func searchLines(_ conditions: [Condition], found: Search.Results? = nil) -> Search.Lines {
        Self.filters.narrow(found, by: conditions).lines(in: Self.index, listener: .init())
    }

    @Test func theTermNamesThePageAndLeadsTheCarriedConditions() {
        let chopin = Condition(terms: [.init(scope: .composers, name: SearchFiltersTests.chopin)])
        let visit = ResultsVisit(start: .init(term: Self.piano, conditions: [chopin]))
        #expect(visit.title == "Piano")
        #expect(visit.conditions == [Condition(terms: [Self.piano]), chopin])
        #expect(visit.findText.isEmpty)
    }

    @Test func resultsEqualSearchInItsSectionsAndTheCountEqualsTheRows() {
        let visit = ResultsVisit(start: .init(term: Self.piano))
        let page = page(visit)
        #expect(page.lines == searchLines(visit.conditions))
        #expect(page.lines.composers.map(\.name) == [SearchFiltersTests.chopin])
        #expect(page.lines.works.map(\.name) == ["Ballade No. 1", "Nocturne No. 1"])
        #expect(page.lines.albums.map(\.name) == ["Ballades", "Nocturnes"])
        #expect(page.lines.performers.map(\.name) == ["Pia Nissimo"])
        #expect(page.count == 6)
        #expect(page.count == page.filtered.results.rowCount)
        #expect(
            page.sentence == "6 results: 1 Composer, 2 Works, 2 Albums, 1 Performer; filtered by Genre is Piano")
    }

    @Test func findTextNarrowsAsSearchDoes() {
        var visit = ResultsVisit(start: .init(term: Self.piano))
        visit.findText = "nocturne"
        let found = SearchFiltersTests.search.results(for: visit.findText)
        let page = page(visit, found: found)
        #expect(page.lines == searchLines(visit.conditions, found: found))
        #expect(page.lines.works.map(\.name) == ["Nocturne No. 1"])
        #expect(page.count == page.lines.total)
    }

    @Test func theTitleStaysWhenTheConditionsChange() {
        var visit = ResultsVisit(start: .init(term: Self.piano))
        visit.conditions.append(Condition(terms: [.init(scope: .composers, name: SearchFiltersTests.dvorak)]))
        let none = page(visit)
        #expect(none.title == "Piano")
        #expect(none.count == 0)
        #expect(
            none.sentence == "0 results; filtered by Genre is Piano, and Composer is \(SearchFiltersTests.dvorak)")
        // Reset filters drops the term too; the page then lists every row, as Search lists them.
        visit.conditions = []
        let every = page(visit)
        #expect(every.title == "Piano")
        #expect(
            every.lines == Search.Filtered(results: Self.filters.everyResult).lines(in: Self.index, listener: .init()))
        #expect(!every.sentence.contains("filtered by"))
    }
}
