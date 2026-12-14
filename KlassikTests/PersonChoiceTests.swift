import Foundation
import Testing

@testable import Klassik

@MainActor
struct PersonChoiceTests {
    @Test func theChooserIncludesPeopleOutsideTheComposerOccupation() async throws {
        let rules =
            [(contains: "haswbstatement:P106", body: PersonStub.search(["Q255"]))]
            + PersonStub.beethovenRules
        let matches = try await PersonStub(rules).service.people(named: "Ludwig van Beethoven")
        #expect(matches.map(\.qid) == PersonStub.beethovenHits.map(\.qid))
    }

    @Test(arguments: [true, false], [true, false])
    func aManualChoiceAppliesAtOnceAndSurvivesLaunchAndLookup(composer: Bool, none: Bool) async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let service = PersonStub(PersonStub.bachRules).service
        let store = PersonFactsStore(service: service, cacheURL: url)
        let tag = "Johann Sebastian Bach"
        let match = PersonMatch(qid: "Q255", name: "Another person", description: "Fixture namesake")
        store.choosePerson(none ? nil : match, tag: tag, composer: composer)
        let facts = composer ? store.facts(ofComposer: tag) : store.facts(ofPerformer: tag)
        #expect(facts?.description == (none ? nil : "Fixture namesake"))
        await store.saved()
        let relaunched = PersonFactsStore(service: service, cacheURL: url)
        if composer {
            await relaunched.resolve(composer: tag, artistIDs: [PersonStub.artistBach])
            await relaunched.lookUp(composer: tag, again: true)
            #expect(relaunched.resolution(ofComposer: tag) == (none ? .unknown : .person("Q255")))
        } else {
            relaunched.reopen(performer: tag)
            await relaunched.resolve(performer: tag)
            #expect(relaunched.qid(ofPerformer: tag) == (none ? nil : "Q255"))
            #expect(relaunched.hasResolved(performer: tag))
        }
    }

    @Test(arguments: [true, false])
    func anAutomaticLookupCannotReplaceAChoiceMadeWhileItWaits(composer: Bool) async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let stub = PersonStub(PersonStub.bachRules)
        let gate = PersonChoiceGate()
        let service = PersonFactsService(
            fetch: { request in
                await gate.enter()
                return try await stub.fetch(request)
            }, pacer: WikimediaPacer(interval: .zero))
        let store = PersonFactsStore(service: service, cacheURL: url)
        let tag = "Johann Sebastian Bach"
        let lookup = Task {
            if composer {
                await store.resolve(composer: tag, artistIDs: [])
            } else {
                await store.resolve(performer: tag)
            }
        }
        await gate.waitUntilEntered()
        store.choosePerson(nil, tag: tag, composer: composer)
        await gate.release()
        _ = await lookup.value
        if composer {
            #expect(store.resolution(ofComposer: tag) == .unknown)
        } else {
            #expect(store.qid(ofPerformer: tag) == nil)
            #expect(store.hasResolved(performer: tag))
        }
    }
}

private actor PersonChoiceGate {
    private var entered = false
    private var waiting: CheckedContinuation<Void, Never>?
    private var observer: CheckedContinuation<Void, Never>?

    func enter() async {
        guard !entered else { return }
        entered = true
        observer?.resume()
        observer = nil
        await withCheckedContinuation { waiting = $0 }
    }

    func waitUntilEntered() async {
        if entered { return }
        await withCheckedContinuation { observer = $0 }
    }

    func release() {
        waiting?.resume()
        waiting = nil
    }
}
