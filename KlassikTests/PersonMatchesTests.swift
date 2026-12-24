import Foundation
import Synchronization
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
        #expect(await store.personMatches(named: "Ludwig van Beethoven", on: .wifi, retries: []) == nil)
        stub.fail([])
        #expect(await store.personMatches(named: "Ludwig van Beethoven", on: .wifi)?.isEmpty == false)
    }

    /// The path can report a connection before a server answers. The sheet stays open, and the names appear.
    @Test func theNamesAppearWhenTheFirstSearchAfterAReconnectFails() async {
        let searches = Searches(failing: 1)
        var matches = PersonMatches(current: johann)
        matches.found = await searches.store.personMatches(
            named: "Ludwig van Beethoven", on: .wifi, retries: [.milliseconds(10), .milliseconds(10)])
        #expect(matches.offered == [johann] + PersonStub.beethovenHits.filter { $0 != johann })
        #expect(searches.count == 2, "The search runs again after an answer")
    }

    @Test func theSearchEndsAfterTheLastWait() async {
        let searches = Searches(failing: .max)
        let found = await searches.store.personMatches(
            named: "Ludwig van Beethoven", on: .wifi, retries: [.milliseconds(10), .milliseconds(10)])
        #expect(found == nil)
        #expect(searches.count == 3)
    }

    /// The sheet searches again on each change of the network, so the tries wait for the network.
    @Test func theTriesRunOnlyWithANetwork() async {
        let searches = Searches(failing: 2)
        let store = searches.store
        let retries: [Duration] = [.milliseconds(10), .milliseconds(10)]
        #expect(await store.personMatches(named: "Ludwig van Beethoven", on: .none, retries: retries) == nil)
        #expect(searches.count == 1, "The search runs again without a network")
        let found = await store.personMatches(named: "Ludwig van Beethoven", on: .wifi, retries: retries)
        #expect(found == PersonStub.beethovenHits)
        #expect(searches.count == 3, "The tries do not start when the network returns")
    }

    /// The sheet cancels its task when it closes.
    @Test(.timeLimit(.minutes(1)))
    func aClosedSheetSearchesNoMore() async {
        let searches = Searches(failing: .max)
        let search = Task {
            await searches.store.personMatches(named: "Ludwig van Beethoven", on: .wifi, retries: [.seconds(3600)])
        }
        search.cancel()
        #expect(await search.value == nil)
        #expect(searches.count <= 1)
    }

    @Test func aSearchThatFindsNobodyAnswers() async {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).json")
        let stub = PersonStub([(contains: "list=search", body: PersonStub.search([]))])
        let store = PersonFactsStore(service: stub.service, cacheURL: url)
        #expect(await store.personMatches(named: "Nobody", on: .wifi) == [])
    }
}

/// Wikidata for a device whose first searches get no answer.
private final class Searches: Sendable {
    private let failing: Int
    private let made = Mutex(0)
    private let stub = PersonStub(PersonStub.beethovenRules)

    init(failing: Int) { self.failing = failing }

    var count: Int { made.withLock { $0 } }

    @MainActor var store: PersonFactsStore {
        let fetch: MusicBrainz.Fetch = { request in
            if request.url?.query()?.contains("list=search") == true {
                let search = self.made.withLock { made in
                    made += 1
                    return made
                }
                if search <= self.failing { throw URLError(.cannotConnectToHost) }
            }
            return try await self.stub.fetch(request)
        }
        return PersonFactsStore(
            service: PersonFactsService(fetch: fetch, pacer: WikimediaPacer(interval: .zero)),
            cacheURL: FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).json"))
    }
}
