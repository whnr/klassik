import Foundation
import Testing

@testable import Klassik

/// What Choose Person offers, and when it says that the search needs the internet.
@MainActor
struct PersonMatchesTests {
    private let beethoven = PersonStub.beethovenHits[0]
    private let johann = PersonStub.beethovenHits[2]

    @Test func theHintShowsOnlyWithoutANetworkWhileMoreNamesAreMissing() {
        var matches = PersonMatches(current: beethoven)
        #expect(matches.needsInternet(on: .none))
        #expect(!matches.needsInternet(on: .wifi))
        #expect(!matches.needsInternet(on: .cellular))
        matches.found = [beethoven, johann]
        #expect(!matches.needsInternet(on: .none))
    }

    @Test func anEmptyAnswerIsAnAnswer() {
        #expect(!PersonMatches(found: []).needsInternet(on: .none))
    }

    @Test func theCurrentMatchStaysAloneUntilTheSearchAnswersAndThenLeads() {
        var matches = PersonMatches(current: johann)
        #expect(matches.offered == [johann])
        matches.found = [beethoven, johann]
        #expect(matches.offered == [johann, beethoven])
        matches.found = [beethoven]
        #expect(matches.offered == [johann, beethoven])
        #expect(PersonMatches(found: [beethoven]).offered == [beethoven])
        #expect(PersonMatches().offered.isEmpty)
    }

    @Test func aFailedSearchIsNoAnswerAndTheNextOneIs() async {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).json")
        let stub = PersonStub(PersonStub.beethovenRules)
        let store = PersonFactsStore(service: stub.service, cacheURL: url)
        stub.fail(["wikidata.org"])
        #expect(await store.personMatches(named: "Ludwig van Beethoven") == nil)
        stub.fail([])
        #expect(await store.personMatches(named: "Ludwig van Beethoven")?.isEmpty == false)
    }

    @Test func aSearchThatFindsNobodyAnswers() async {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).json")
        let stub = PersonStub([(contains: "list=search", body: PersonStub.search([]))])
        let store = PersonFactsStore(service: stub.service, cacheURL: url)
        #expect(await store.personMatches(named: "Nobody") == [])
    }
}
