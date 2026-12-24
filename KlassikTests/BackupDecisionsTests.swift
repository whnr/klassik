import Foundation
import Testing

@testable import Klassik

/// The `decisions` section of a full backup: the listener's own matches of people and works.
@MainActor
struct BackupDecisionsTests {
    typealias Decisions = Backup.Decisions

    private static let bach = PersonMatch(qid: "Q1339", name: "Johann Sebastian Bach", description: nil)

    private func makePeople(_ stub: PersonStub = PersonStub([])) -> PersonFactsStore {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).json")
        return PersonFactsStore(service: stub.service, cacheURL: url)
    }

    private func makeEnrichment(_ stub: MusicBrainzStub = MusicBrainzStub([:])) -> Enrichment {
        Enrichment(musicBrainz: stub.musicBrainz, wikidata: stub.wikidata, cacheURL: EnrichmentTests.cacheURL())
    }

    /// Writes the decisions into a full backup and reads them back.
    private func travelled(_ decisions: Decisions) throws -> Decisions {
        let listener = ServerCredentials(
            url: URL(string: "https://music.example.org")!, username: "listener", password: "secret")
        let file = Backup.device(
            DeviceStore.Data(), settings: [:], decisions: decisions, listener: listener,
            describe: { Backup.Recording(key: $0, movements: []) }, exported: .now, app: "0.31.0")
        return try #require(try Backup.read(file.encoded()).decisions)
    }

    // MARK: Export

    /// A lookup finds its own matches again, so only the listener's answers go into the file.
    @Test func onlyTheListenersDecisionsGoIntoTheFile() async throws {
        let people = makePeople(PersonStub(PersonStub.bachRules))
        await people.resolve(.composer("Johann Sebastian Bach"))
        await people.resolve(.performer("Johann Sebastian Bach"))
        people.choose(Self.bach, for: .composer("Bach"))
        people.choose(nil, for: .performer("Maria Example"))

        let enrichment = makeEnrichment(MusicBrainzStub())
        await enrichment.enrich(EnrichmentTests.index)
        let etude = EnrichmentTests.work("Étude in C major, Op. 10 No. 1")
        let lento = EnrichmentTests.work("Lento con gran espressione, KK IVa/16")
        guard case .candidates(let found) = enrichment.link(of: lento) else {
            Issue.record("KK IVa/16 needs the listener")
            return
        }
        await enrichment.confirm(found[0], for: lento)
        enrichment.reject(etude)

        let decisions = Decisions(people: people, enrichment: enrichment)
        #expect(decisions.composers == [.init(name: "Bach", wikidata: .item("Q1339"))])
        #expect(decisions.performers == [.init(name: "Maria Example", wikidata: .noMatch)])
        #expect(
            decisions.works?.sorted { $0.key < $1.key }
                == [
                    Decisions.WorkDecision(key: lento.id, musicBrainz: .item(found[0].id)),
                    Decisions.WorkDecision(key: etude.id, musicBrainz: .noMatch),
                ].sorted { $0.key < $1.key })
        #expect(try travelled(decisions) == decisions)
    }

    /// The answer to a pick list stays open while the works have no MusicBrainz IDs. The listener still gave it.
    @Test func anAnswerToThePickListTravelsWithoutMusicBrainzIDs() async throws {
        let people = makePeople(PersonStub(PersonStub.bachRules))
        await people.resolve(.composer("Bach"))
        #expect(people.decisions(.composer) == [])
        await people.choose(Self.bach, inPickListOf: "Bach")
        #expect(people.decisions(.composer) == [.init(name: "Bach", wikidata: .item("Q1339"))])
        // The IDs arrive and the works decide: the match is no longer the listener's.
        await people.resolve(.composer("Bach"), artistIDs: [PersonStub.artistBach])
        #expect(people.decisions(.composer) == [])
    }

    @Test func aPickListThatWaitsIsNoDecision() async throws {
        let people = makePeople(PersonStub(PersonStub.beethovenRules))
        await people.chooseAgain(composer: "Ludwig van Beethoven")
        #expect(people.resolution(of: .composer("Ludwig van Beethoven")) == .pick(PersonStub.beethovenHits))
        #expect(people.decisions(.composer) == [])
    }

    // MARK: Restore

    /// The restored person has no facts on this device. A visit loads them, and no name search changes the person.
    @Test(arguments: [Person.Kind.composer, .performer])
    func aRestoredPersonGetsFactsAndStays(kind: Person.Kind) async throws {
        let stub = PersonStub(PersonStub.bachRules)
        let people = makePeople(stub)
        let person = Person(kind: kind, tag: "Bach")
        people.restore([.init(name: "Bach", wikidata: .item("Q1339"))], for: kind)
        #expect(people.resolution(of: person) == .person("Q1339"))
        #expect(people.facts(of: person) == nil)

        await people.resolve(person)
        #expect(people.facts(of: person)?.born == 1685)
        #expect(people.resolution(of: person) == .person("Q1339"))
        #expect(!stub.requests.contains { $0.contains("list=search") })
        #expect(people.decisions(kind) == [.init(name: "Bach", wikidata: .item("Q1339"))])
    }

    /// The decision of the file wins, and the pass takes the person again. Other decisions of the device stay.
    @Test func aRestoreReplacesTheDecisionOfTheSameName() async throws {
        let people = makePeople(PersonStub(PersonStub.bachRules))
        people.choose(Self.bach, for: .composer("Bach"))
        people.choose(nil, for: .composer("Strauss"))
        for tag in ["Bach", "Strauss"] {
            people.markChecked(Person.composer(tag).key, at: .now, due: .distantFuture)
        }
        let file = Decisions(composers: [.init(name: "Bach", wikidata: .noMatch)])
        file.restore(into: people, enrichment: makeEnrichment())
        #expect(people.resolution(of: .composer("Bach")) == .unknown)
        #expect(people.resolution(of: .composer("Strauss")) == .unknown)
        #expect(people.cache.checked.keys.sorted() == [Person.composer("Strauss").key])
        await people.lookUp(.composer("Bach"), again: true)
        #expect(people.resolution(of: .composer("Bach")) == .unknown)
    }

    @Test func aRestoredWorkKeepsItsMatchInTheNextPass() async throws {
        let enrichment = makeEnrichment(MusicBrainzStub())
        let etude = EnrichmentTests.work("Étude in C major, Op. 10 No. 1")
        let lento = EnrichmentTests.work("Lento con gran espressione, KK IVa/16")
        let decisions = [
            Decisions.WorkDecision(key: etude.id, musicBrainz: .noMatch),
            Decisions.WorkDecision(key: lento.id, musicBrainz: .item(MusicBrainzStub.nocturne)),
        ]
        enrichment.restore(decisions)
        await enrichment.enrich(EnrichmentTests.index)
        #expect(enrichment.link(of: etude) == .unmatched)
        #expect(enrichment.link(of: lento) == .found(MusicBrainzStub.nocturne))
        #expect(enrichment.composed(lento)?.span == YearSpan(1832))
        #expect(Set(enrichment.decisions.map(\.key)) == [etude.id, lento.id])
    }

    /// A new device looks works up while the listener restores the backup. The search must not replace the decision.
    @Test(arguments: [Decisions.Match.noMatch, .item(MusicBrainzStub.nocturne)])
    func aRunningSearchCannotReplaceARestoredMatch(match: Decisions.Match) async throws {
        @MainActor final class Holder {
            var enrichment: Enrichment?
        }
        let holder = Holder()
        let stub = MusicBrainzStub()
        let index = WorkIndex(songs: [
            EnrichmentTests.song("2", composer: "Frédéric Chopin", work: "Étude in C major, Op. 10 No. 1")
        ])
        let etude = try #require(index.composers.first?.works.first)
        let key = etude.id
        let fetch: MusicBrainz.Fetch = { request in
            if Enrichment.stubKey(request.url!).hasPrefix("work?") {
                await holder.enrichment?.restore([Decisions.WorkDecision(key: key, musicBrainz: match)])
            }
            return try await stub.fetch(request)
        }
        let enrichment = Enrichment(
            musicBrainz: MusicBrainz(fetch: fetch, pacer: Pacer(interval: 0)), wikidata: stub.wikidata,
            cacheURL: EnrichmentTests.cacheURL())
        holder.enrichment = enrichment
        await enrichment.enrich(index)
        #expect(stub.requests.contains { $0.hasPrefix("work?") })
        switch match {
        case .noMatch: #expect(enrichment.link(of: etude) == .unmatched)
        case .item(let id): #expect(enrichment.link(of: etude) == .found(id))
        }
    }

    /// A backup without the section changes nothing.
    @Test func anEmptySectionKeepsEveryDecision() {
        let people = makePeople()
        let enrichment = makeEnrichment()
        people.choose(nil, for: .performer("Maria Example"))
        Decisions().restore(into: people, enrichment: enrichment)
        #expect(people.decisions(.performer) == [.init(name: "Maria Example", wikidata: .noMatch)])
        #expect(enrichment.decisions == [])
    }
}
