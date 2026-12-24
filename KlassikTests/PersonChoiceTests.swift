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

    @Test(arguments: [Person.Kind.composer, .performer], [true, false])
    func aManualChoiceAppliesAtOnceAndSurvivesLaunchAndLookup(kind: Person.Kind, none: Bool) async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let service = PersonStub(PersonStub.bachRules).service
        let store = PersonFactsStore(service: service, cacheURL: url)
        let person = Person(kind: kind, tag: "Johann Sebastian Bach")
        let match = PersonMatch(qid: "Q255", name: "Another person", description: "Fixture namesake")
        store.choose(none ? nil : match, for: person)
        #expect(store.facts(of: person)?.description == (none ? nil : "Fixture namesake"))
        await store.saved()
        let relaunched = PersonFactsStore(service: service, cacheURL: url)
        await relaunched.resolve(person, artistIDs: [PersonStub.artistBach])
        await relaunched.lookUp(person, again: true)
        #expect(relaunched.resolution(of: person) == (none ? .unknown : .person("Q255")))
        #expect(relaunched.hasResolved(person))
    }

    @Test(arguments: [Person.Kind.composer, .performer])
    func anAutomaticLookupCannotReplaceAChoiceMadeWhileItWaits(kind: Person.Kind) async throws {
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
        let person = Person(kind: kind, tag: "Johann Sebastian Bach")
        let lookup = Task { await store.resolve(person) }
        await gate.waitUntilEntered()
        store.choose(nil, for: person)
        await gate.release()
        _ = await lookup.value
        #expect(store.resolution(of: person) == .unknown)
        #expect(store.hasResolved(person))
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
