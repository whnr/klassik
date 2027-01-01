import Foundation
import Testing

@testable import Klassik

struct CatalogueNumberTests {
    @Test(arguments: [
        ("Violin Concerto in G minor, Op. 8 No. 2, RV 315 \"Summer\"", "RV 315"),
        ("Étude in C major, Op. 10 No. 1", "op. 10 no. 1"),
        ("Nocturne No. 20 in C-sharp minor, KK IVa/16", "KK IVa/16"),
        ("Symphony No. 5 in C minor, Op. 67", "op. 67"),
        ("Piano Concerto No. 21 in C major, K. 467", "K. 467"),
        ("Cello Suite No. 1 in G major, BWV 1007", "BWV 1007"),
        ("Piano Sonata in B-flat major, D. 960", "D. 960"),
        ("Piano Sonata No. 62 in E-flat major, Hob. XVI:52", "Hob. XVI:52"),
        ("Sonata, op. 35", "op. 35"),
        ("Klaviertrio c-Moll, Op. 1 Nr. 3", "op. 1 no. 3"),
        ("Mazurkas, op. 59: No. 1 in A minor", "op. 59 no. 1"),
    ])
    func findsTheNumber(title: String, number: String) {
        #expect(CatalogueNumber.find(in: title)?.text == number)
    }

    @Test(arguments: ["Symphony in D major", "Nocturne No. 20 in C-sharp minor, Op. posth.", "Opera arias"])
    func findsNoNumber(title: String) {
        #expect(CatalogueNumber.find(in: title) == nil)
    }

    @Test func matchesHowMusicBrainzWritesIt() throws {
        let kk = try #require(CatalogueNumber.find(in: "Nocturne, KK IVa/16"))
        #expect(kk.matches("Nocturne no. 20 in C‐sharp minor, op. posth. 1 no. 16, B. 49, KKIVa/16"))
        let opus = try #require(CatalogueNumber.find(in: "Sonata, Op. 1"))
        #expect(!opus.matches("Sonata, op. 10"))
        let mazurka = try #require(CatalogueNumber.find(in: "Mazurka No. 36 in A minor, Op. 59 No. 1"))
        #expect(mazurka.matches("Mazurkas, op. 59: No. 1 in A minor. Moderato"))
        #expect(opus.matches("Sonata, op. 1: I. Allegro"))
    }
}

struct MusicBrainzTests {
    @Test func movementWalksUpToItsWork() async throws {
        let stub = MusicBrainzStub()
        let facts = try #require(try await stub.musicBrainz.work(id: MusicBrainzStub.summerFirstMovement))
        #expect(facts.id == MusicBrainzStub.summer)
        #expect(facts.composed == YearSpan(1723))
        #expect(facts.source == .musicBrainz)
        #expect(facts.composerID == MusicBrainzStub.vivaldi)
    }

    /// One étude of a set is a work of its own: only a movement walks up.
    @Test func partOfASetStays() async throws {
        let stub = MusicBrainzStub()
        let facts = try #require(try await stub.musicBrainz.work(id: MusicBrainzStub.etude))
        #expect(facts.id == MusicBrainzStub.etude)
        #expect(facts.composed == YearSpan(1829))
        #expect(stub.requests == ["work/\(MusicBrainzStub.etude)"])
    }

    @Test func unknownIDGivesNothing() async throws {
        #expect(try await MusicBrainzStub().musicBrainz.work(id: "00000000-0000-0000-0000-000000000000") == nil)
    }

    @Test func busyServerGetsAnotherTry() async throws {
        let stub = MusicBrainzStub()
        stub.fail("work/\(MusicBrainzStub.etude)", status: 503)
        #expect(try await stub.musicBrainz.work(id: MusicBrainzStub.etude)?.composed == YearSpan(1829))
        #expect(stub.requests.count == 2)
    }

    @Test func serverErrorThrows() async {
        let stub = MusicBrainzStub()
        stub.fail("work/\(MusicBrainzStub.etude)", status: 500)
        await #expect(throws: Web.Failure.http(500)) {
            try await stub.musicBrainz.work(id: MusicBrainzStub.etude)
        }
    }

    @Test func clearBestMatchIsConfident() async throws {
        let found = try await MusicBrainzStub().musicBrainz.candidates(
            composer: "Frédéric Chopin", catalogue: #require(CatalogueNumber.find(in: "Nocturne, Op. 9 No. 2")))
        // The two Andante movements drop, because whole works are in the list.
        #expect(found.map(\.score) == [100, 74, 68])
        #expect(
            MusicBrainz.confident(found, for: "Nocturne No. 2 in E-flat major, Op. 9 No. 2")?.id
                == MusicBrainzStub.nocturne)
    }

    /// Movements outrank their work, and MusicBrainz holds this concerto twice.
    @Test func workWinsOverItsMovementsAndItsTwin() async throws {
        let found = try await MusicBrainzStub().musicBrainz.candidates(
            composer: "Felix Mendelssohn",
            catalogue: #require(CatalogueNumber.find(in: "Violin Concerto in E minor, Op. 64")))
        #expect(found.map(\.score) == [95, 92])
        #expect(
            MusicBrainz.confident(found, for: "Violin Concerto in E minor, Op. 64")?.id
                == "c230858f-8b2b-3e77-aa3e-777743980263")
    }

    @Test func aMovementAloneStays() {
        let movement = [WorkCandidate(id: "m", title: "Mazurkas, op. 59: No. 1", score: 100)]
        #expect(movement.preferringWholeWorks == movement)
        let mixed = movement + [WorkCandidate(id: "w", title: "Mazurka, op. 59 no. 1", score: 80)]
        #expect(mixed.preferringWholeWorks.map(\.id) == ["w"])
    }

    /// Real matches for Op. 46 and Op. 28 No. 20: a ballet arrangement outranks the work, and a set of variations
    /// shares as few words as the prelude itself.
    @Test func sharedWordsDecideBetweenRivals() {
        let allegro = [
            WorkCandidate(id: "ballet", title: "Chopiniana, op. 46", score: 100),
            WorkCandidate(id: "work", title: "Allegro de concert in A major, op. 46", score: 90),
        ]
        #expect(MusicBrainz.confident(allegro, for: "Allegro de concert in A major, Op. 46")?.id == "work")
        let prelude = [
            WorkCandidate(id: "a", title: "Prelude, op. 28 no. 20", score: 100),
            WorkCandidate(id: "b", title: "Prelude, Op. 28, No. 20 and Variations", score: 89),
        ]
        #expect(MusicBrainz.confident(prelude, for: "Prelude No. 20 in C minor, Op. 28 No. 20") == nil)
    }

    @Test func keysOfTitles() {
        #expect(MusicBrainz.key(of: "Bourrée No. 1 in G major, KK VIIb/1") == "g major")
        #expect(MusicBrainz.key(of: "Mazurka no. 20 in D‐flat major, op. 30 no. 3") == "d flat major")
        #expect(MusicBrainz.key(of: "Nocturne in C-sharp minor") == "c sharp minor")
        #expect(MusicBrainz.key(of: "Three Écossaises, Op. 72 No. 3") == nil)
    }

    @Test func singleMatchWithALowScoreIsConfident() {
        let found = [WorkCandidate(id: "a", title: "Étude in E‐flat minor, op. 10 no. 6", score: 81)]
        #expect(MusicBrainz.confident(found, for: "Étude in E-flat minor, Op. 10 No. 6")?.id == "a")
        #expect(MusicBrainz.confident([WorkCandidate(id: "b", title: "Étude", score: 60)], for: "Étude") == nil)
    }

    @Test func twoGoodMatchesAreNotConfident() async throws {
        let found = try await MusicBrainzStub().musicBrainz.candidates(
            composer: "Frédéric Chopin", catalogue: #require(CatalogueNumber.find(in: "Nocturne, KK IVa/16")))
        #expect(found.count == 2)
        #expect(MusicBrainz.confident(found, for: "Lento con gran espressione, KK IVa/16") == nil)
    }

    @Test func composerByName() async throws {
        let found = try await MusicBrainzStub().musicBrainz.composerID(named: "Frédéric Chopin")
        #expect(found == MusicBrainzStub.chopin)
    }

    @Test func wikidataGivesTheEarliestYear() async throws {
        let years = try await MusicBrainzStub().wikidata.published(musicBrainzIDs: [MusicBrainzStub.nocturne])
        #expect(years == [MusicBrainzStub.nocturne: 1832])
    }

    @Test func yearsOfDates() {
        #expect(YearSpan.year(of: "1723") == 1723)
        #expect(YearSpan.year(of: "1829-10-01") == 1829)
        #expect(YearSpan.year(of: "+1725-00-00T00:00:00Z") == 1725)
        #expect(YearSpan.year(of: "-0300") == -300)
        #expect(YearSpan.year(of: "") == nil)
        #expect(YearSpan(1829, 1832).text == "1829–1832")
    }
}

@MainActor
struct EnrichmentTests {
    nonisolated static func song(_ id: String, composer: String, work: String, workID: String? = nil) -> Song {
        Song(
            id: id, title: work, album: "Album \(id)", albumId: id, displayComposer: composer,
            works: [Song.Work(name: work, musicBrainzId: workID)])
    }

    nonisolated static let index = WorkIndex(songs: [
        song("1", composer: "Antonio Vivaldi", work: "Summer", workID: MusicBrainzStub.summerFirstMovement),
        song("2", composer: "Frédéric Chopin", work: "Étude in C major, Op. 10 No. 1"),
        song("3", composer: "Frédéric Chopin", work: "Nocturne in E-flat major, Op. 9 No. 2"),
        song("4", composer: "Frédéric Chopin", work: "Lento con gran espressione, KK IVa/16"),
        song("5", composer: "Frédéric Chopin", work: "Nocturne in C-sharp minor, Op. posth."),
    ])

    nonisolated static func work(_ title: String) -> WorkIndex.Work {
        index.composers.flatMap(\.works).first { $0.title == title }!
    }

    static func cacheURL() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "enrichment-\(UUID().uuidString).json")
    }

    @Test func passFillsDatesAndLinks() async {
        let stub = MusicBrainzStub()
        let enrichment = Enrichment(musicBrainz: stub.musicBrainz, wikidata: stub.wikidata, cacheURL: Self.cacheURL())
        await enrichment.enrich(Self.index)

        let summer = Self.work("Summer")
        #expect(enrichment.link(of: summer) == .tagged(MusicBrainzStub.summerFirstMovement))
        #expect(enrichment.composed(summer)?.span == YearSpan(1723))
        #expect(enrichment.composed(summer)?.source == .musicBrainz)

        let etude = Self.work("Étude in C major, Op. 10 No. 1")
        #expect(enrichment.link(of: etude) == .found(MusicBrainzStub.etude))
        #expect(enrichment.composed(etude)?.span == YearSpan(1829))

        // MusicBrainz has no date for this nocturne; Wikidata has.
        let nocturne = Self.work("Nocturne in E-flat major, Op. 9 No. 2")
        #expect(enrichment.composed(nocturne)?.span == YearSpan(1832))
        #expect(enrichment.composed(nocturne)?.source == .wikidata)

        guard case .candidates(let found) = enrichment.link(of: Self.work("Lento con gran espressione, KK IVa/16"))
        else {
            Issue.record("KK IVa/16 needs the listener")
            return
        }
        #expect(found.count == 2)
        #expect(enrichment.link(of: Self.work("Nocturne in C-sharp minor, Op. posth.")) == .unmatched)

        // The dates of a composer come from Wikidata, with the person.
        #expect(!stub.requests.contains { $0.hasPrefix("artist/") })
        #expect(enrichment.lastError == nil)
    }

    /// Only a list of works needs the MusicBrainz ID of the composer.
    @Test func oneOpenWorkAsksForNoComposer() async {
        let stub = MusicBrainzStub()
        let enrichment = Enrichment(musicBrainz: stub.musicBrainz, wikidata: stub.wikidata, cacheURL: Self.cacheURL())
        let title = "Étude in C major, Op. 10 No. 1"
        await enrichment.enrich(WorkIndex(songs: [Self.song("2", composer: "Frédéric Chopin", work: title)]))
        #expect(enrichment.composed(Self.work(title))?.span == YearSpan(1829))
        #expect(
            stub.requests == ["work?\"op. 10 no. 1\" AND artist:\"Chopin\"", "work/\(MusicBrainzStub.etude)"])
    }

    @Test func countsActualRequestsIncludingParentsAndRetries() async {
        let stub = MusicBrainzStub()
        stub.fail("work/\(MusicBrainzStub.summerFirstMovement)", status: 503)
        let enrichment = Enrichment(musicBrainz: stub.musicBrainz, wikidata: stub.wikidata, cacheURL: Self.cacheURL())
        await enrichment.enrich(Self.index)
        #expect(enrichment.requests == stub.requests.count)
        #expect(enrichment.wikidataRequests == 1)
        #expect(enrichment.musicBrainzRequests == stub.requests.count - 1)
        #expect(enrichment.count == LookupCount(done: 5, total: 5))
        #expect(enrichment.wikidataCount == LookupCount(done: 5, total: 5))
    }

    @Test func repeatedParentsUseOneRequest() async {
        let other = "00000000-0000-4000-8000-000000000001"
        var bodies = MusicBrainzStub.recorded
        bodies["work/\(other)"] = bodies["work/\(MusicBrainzStub.summerFirstMovement)"]?
            .replacingOccurrences(of: MusicBrainzStub.summerFirstMovement, with: other)
        bodies["work/\(MusicBrainzStub.summer)"] = bodies["work/\(MusicBrainzStub.summer)"]?
            .replacingOccurrences(of: "\"begin\":\"1723\",\"end\":\"1723\",", with: "")
        bodies["sparql?\(MusicBrainzStub.summer)"] = "{\"results\":{\"bindings\":[]}}"
        let stub = MusicBrainzStub(bodies)
        let index = WorkIndex(songs: [
            Self.song("1", composer: "Antonio Vivaldi", work: "Summer", workID: MusicBrainzStub.summerFirstMovement),
            Self.song("2", composer: "Antonio Vivaldi", work: "Summer II", workID: other),
        ])
        let enrichment = Enrichment(musicBrainz: stub.musicBrainz, wikidata: stub.wikidata, cacheURL: Self.cacheURL())
        for work in index.composers.flatMap(\.works) { enrichment.prefer(work: work.id) }
        await enrichment.enrich(index)
        #expect(stub.requests.filter { $0 == "work/\(MusicBrainzStub.summer)" }.count == 1)
        #expect(stub.requests.filter { $0 == "sparql?\(MusicBrainzStub.summer)" }.count == 1)
        #expect(enrichment.count == LookupCount(done: 2, total: 2))
        #expect(enrichment.wikidataCount == LookupCount(done: 2, total: 2))
    }

    @Test func secondPassFetchesNothing() async {
        let stub = MusicBrainzStub()
        let enrichment = Enrichment(musicBrainz: stub.musicBrainz, wikidata: stub.wikidata, cacheURL: Self.cacheURL())
        await enrichment.enrich(Self.index)
        let count = stub.requests.count
        await enrichment.enrich(Self.index)
        #expect(stub.requests.count == count)
    }

    @Test func listenerConfirmsOnce() async throws {
        let stub = MusicBrainzStub()
        let url = Self.cacheURL()
        let enrichment = Enrichment(musicBrainz: stub.musicBrainz, wikidata: stub.wikidata, cacheURL: url)
        await enrichment.enrich(Self.index)
        let work = Self.work("Lento con gran espressione, KK IVa/16")
        guard case .candidates(let found) = enrichment.link(of: work) else {
            Issue.record("KK IVa/16 needs the listener")
            return
        }
        await enrichment.confirm(found[0], for: work)
        #expect(enrichment.link(of: work) == .found(found[0].id))

        // The cache is written in a detached task. A fixed delay is shorter than the write on a busy runner.
        var reloaded = Enrichment(musicBrainz: stub.musicBrainz, wikidata: stub.wikidata, cacheURL: url)
        let deadline = ContinuousClock.now + .seconds(10)
        while reloaded.link(of: work) != .found(found[0].id), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(50))
            reloaded = Enrichment(musicBrainz: stub.musicBrainz, wikidata: stub.wikidata, cacheURL: url)
        }
        #expect(reloaded.link(of: work) == .found(found[0].id))
    }

    @Test func rejectedMatchStaysRejected() async {
        let stub = MusicBrainzStub()
        let enrichment = Enrichment(musicBrainz: stub.musicBrainz, wikidata: stub.wikidata, cacheURL: Self.cacheURL())
        await enrichment.enrich(Self.index)
        let etude = Self.work("Étude in C major, Op. 10 No. 1")
        enrichment.reject(etude)
        #expect(enrichment.link(of: etude) == .unmatched)
        await enrichment.enrich(Self.index)
        #expect(enrichment.link(of: etude) == .unmatched)
        await enrichment.lookUpAgain(etude)
        #expect(enrichment.link(of: etude) == .found(MusicBrainzStub.etude))
    }

    @Test func networkFailureEndsThePassAndTheNextGoesOn() async {
        let stub = MusicBrainzStub()
        for _ in 0..<2 { stub.fail("work/\(MusicBrainzStub.summerFirstMovement)", status: 500) }
        let enrichment = Enrichment(musicBrainz: stub.musicBrainz, wikidata: stub.wikidata, cacheURL: Self.cacheURL())
        await enrichment.enrich(Self.index)
        #expect(enrichment.lastError != nil)
        #expect(enrichment.composed(Self.work("Summer")) == nil)
        await enrichment.enrich(Self.index)
        #expect(enrichment.lastError == nil)
        #expect(enrichment.composed(Self.work("Summer"))?.span == YearSpan(1723))
    }
}

/// A composer with several open works: Klassik lists their works once and matches on the device.
@MainActor
struct ComposerListTests {
    static let chopin = MusicBrainzStub.chopin

    nonisolated static let index = WorkIndex(
        songs: [
            "Étude in C major, Op. 10 No. 1", "Nocturne in E-flat major, Op. 9 No. 2",
            "Allegro de concert in A major, Op. 46", "Cantabile in B-flat major, KK IVb/6",
            "Mazurka in A-flat major, KK IVb/4",
        ].enumerated().map { EnrichmentTests.song(String($0.offset), composer: "Frédéric Chopin", work: $0.element) })

    /// Shaped like a page of musicbrainz.org/ws/2/work?artist=…; the IDs other than the étude and nocturne are made up.
    static let page = """
        {"work-count":9,"work-offset":0,"works":[
          {"id":"\(MusicBrainzStub.etude)","title":"Étude in C major, op. 10 no. 1: Allegro","relations":[
            {"type":"composer","direction":"backward","begin":"1829","artist":{"id":"\(chopin)"}}]},
          {"id":"\(MusicBrainzStub.nocturne)","title":"Nocturne, op. 9 no. 2","relations":[
            {"type":"composer","direction":"backward","artist":{"id":"\(chopin)"}}]},
          {"id":"00000000-0000-4000-8000-000000000001","title":"Chopiniana, op. 46","relations":[
            {"type":"composer","direction":"backward","artist":{"id":"\(chopin)"}}]},
          {"id":"00000000-0000-4000-8000-000000000002","title":"Allegro de concert in A major, op. 46","relations":[
            {"type":"composer","direction":"backward","begin":"1841","artist":{"id":"\(chopin)"}}]},
          {"id":"00000000-0000-4000-8000-000000000003","title":"Cantabile in B‐flat major, BI 84","relations":[
            {"type":"composer","direction":"backward","begin":"1834","artist":{"id":"\(chopin)"}}]},
          {"id":"00000000-0000-4000-8000-000000000004","title":"Mazurka in A‐flat major, BI 7","relations":[
            {"type":"composer","direction":"backward","artist":{"id":"\(chopin)"}}]},
          {"id":"00000000-0000-4000-8000-000000000007","title":"Cantabile in D major","relations":[
            {"type":"composer","direction":"backward","artist":{"id":"\(chopin)"}}]},
          {"id":"00000000-0000-4000-8000-000000000006","title":"Song in B‐flat major, op. 74 no. 6","relations":[
            {"type":"composer","direction":"backward","artist":{"id":"\(chopin)"}}]},
          {"id":"00000000-0000-4000-8000-000000000005","title":"Mazurka in A‐flat major, op. 7 no. 4","relations":[
            {"type":"composer","direction":"backward","artist":{"id":"\(chopin)"}}]}]}
        """

    static func work(_ title: String) -> WorkIndex.Work {
        index.composers.flatMap(\.works).first { $0.title == title }!
    }

    @Test func oneListServesAllWorks() async {
        var bodies = MusicBrainzStub.recorded
        bodies["work?artist=\(Self.chopin)&offset=0"] = Self.page
        let stub = MusicBrainzStub(bodies)
        let enrichment = Enrichment(
            musicBrainz: stub.musicBrainz, wikidata: stub.wikidata, cacheURL: EnrichmentTests.cacheURL())
        await enrichment.enrich(Self.index)

        #expect(enrichment.composed(Self.work("Étude in C major, Op. 10 No. 1"))?.span == YearSpan(1829))
        // A ballet with the same opus number loses on the title words.
        #expect(enrichment.composed(Self.work("Allegro de concert in A major, Op. 46"))?.span == YearSpan(1841))
        // MusicBrainz has no KK number in the title; the words and the key find the one cantabile: not the
        // song in the same key, not the cantabile in another key.
        #expect(enrichment.composed(Self.work("Cantabile in B-flat major, KK IVb/6"))?.span == YearSpan(1834))
        // Two mazurkas in A-flat major: the words do not decide.
        guard case .candidates(let found) = enrichment.link(of: Self.work("Mazurka in A-flat major, KK IVb/4")) else {
            Issue.record("two mazurkas need the listener")
            return
        }
        #expect(found.count == 2)
        // Wikidata dates the nocturne, in one query for all undated works.
        #expect(enrichment.composed(Self.work("Nocturne in E-flat major, Op. 9 No. 2"))?.span == YearSpan(1832))
        #expect(
            stub.requests == [
                "artist?(artist:\"Frédéric Chopin\" OR alias:\"Frédéric Chopin\") AND type:person",
                "work?artist=\(Self.chopin)&offset=0", "sparql?\(MusicBrainzStub.nocturne)",
            ])
        let summary = enrichment.summary(of: Self.index)
        #expect((summary.works, summary.linked, summary.toConfirm.count, summary.dated) == (5, 4, 1, 4))
    }

    @Test func moreListPagesCanReplaceIndividualSearchesAndFacts() async {
        var bodies = MusicBrainzStub.recorded
        for offset in stride(from: 0, to: 600, by: 100) {
            bodies["work?artist=\(Self.chopin)&offset=\(offset)"] = """
                {"work-count":700,"works":[]}
                """
        }
        bodies["work?artist=\(Self.chopin)&offset=600"] = Self.page.replacingOccurrences(
            of: "\"work-count\":9", with: "\"work-count\":700")
        let stub = MusicBrainzStub(bodies)
        let enrichment = Enrichment(
            musicBrainz: stub.musicBrainz, wikidata: stub.wikidata, cacheURL: EnrichmentTests.cacheURL())
        await enrichment.enrich(Self.index)
        #expect(enrichment.count == LookupCount(done: 5, total: 5))
        #expect(enrichment.musicBrainzRequests == 8)
        #expect(!stub.requests.contains { $0.hasPrefix("work/") })
        #expect(!stub.requests.contains { $0.hasPrefix("work?\"") })
    }

    @Test func aLargeCatalogueDoesNotSendCostlyPages() async {
        var bodies = MusicBrainzStub.recorded
        bodies["work?artist=\(Self.chopin)&offset=0"] = Self.page.replacingOccurrences(
            of: "\"work-count\":9", with: "\"work-count\":1000")
        let stub = MusicBrainzStub(bodies)
        let enrichment = Enrichment(
            musicBrainz: stub.musicBrainz, wikidata: stub.wikidata, cacheURL: EnrichmentTests.cacheURL())
        await enrichment.enrich(Self.index)
        #expect(stub.requests.filter { $0.hasPrefix("work?artist=") }.count == 1)
        #expect(enrichment.count == LookupCount(done: 5, total: 5))
        #expect(enrichment.wikidataCount == LookupCount(done: 5, total: 5))
    }

    static let list = "work?artist=\(chopin)&offset=0"
    static let cantabile = "Cantabile in B-flat major"

    /// Works of Chopin by title and tagged ID. The cantabile has neither an ID nor a number.
    private static func library(_ works: [(title: String, id: String?)]) -> WorkIndex {
        WorkIndex(
            songs: works.enumerated().map {
                EnrichmentTests.song(
                    String($0.offset), composer: "Frédéric Chopin", work: $0.element.title, workID: $0.element.id)
            })
    }

    private static func work(_ title: String, in index: WorkIndex) -> WorkIndex.Work {
        index.composers.flatMap(\.works).first { $0.title == title }!
    }

    private func makeStub(listFailures: Int = 0) -> MusicBrainzStub {
        var bodies = MusicBrainzStub.recorded
        bodies[Self.list] = Self.page
        let stub = MusicBrainzStub(bodies)
        for _ in 0..<listFailures { stub.fail(Self.list, status: 500) }
        return stub
    }

    private func makeEnrichment(_ stub: MusicBrainzStub) -> Enrichment {
        Enrichment(musicBrainz: stub.musicBrainz, wikidata: stub.wikidata, cacheURL: EnrichmentTests.cacheURL())
    }

    /// The étude settles without the list. The next pass must still read the list for the one work that is left.
    @Test(arguments: [nil, MusicBrainzStub.etude])
    func aFailedListLeavesAWorkWithoutANumberOpen(etude: String?) async {
        let index = Self.library([("Étude in C major, Op. 10 No. 1", etude), (Self.cantabile, nil)])
        let cantabile = Self.work(Self.cantabile, in: index)
        let stub = makeStub(listFailures: 2)
        let enrichment = makeEnrichment(stub)
        await enrichment.enrich(index)
        enrichment.stop()
        #expect(enrichment.composed(Self.work("Étude in C major, Op. 10 No. 1", in: index))?.span == YearSpan(1829))
        #expect(enrichment.link(of: cantabile) == .pending)
        await enrichment.enrich(index)
        #expect(enrichment.composed(cantabile)?.span == YearSpan(1834))
        #expect(enrichment.hasAllDates)
    }

    @Test func aTaggedWorkNamesTheComposerForTheList() async {
        let index = Self.library([(Self.cantabile, nil), ("Étude", MusicBrainzStub.etude)])
        let stub = makeStub()
        let enrichment = makeEnrichment(stub)
        await enrichment.enrich(index)
        #expect(stub.requests == ["work/\(MusicBrainzStub.etude)", Self.list])
        #expect(enrichment.composed(Self.work(Self.cantabile, in: index))?.span == YearSpan(1834))
    }

    /// An ambiguous name must not decide while the tagged work can still name the composer.
    @Test func aFailedTaggedWorkLeavesTheOthersOpen() async {
        let index = Self.library([(Self.cantabile, nil), ("Étude", MusicBrainzStub.etude)])
        let stub = makeStub()
        for _ in 0..<2 { stub.fail("work/\(MusicBrainzStub.etude)", status: 500) }
        let enrichment = makeEnrichment(stub)
        await enrichment.enrich(index)
        enrichment.stop()
        #expect(enrichment.link(of: Self.work(Self.cantabile, in: index)) == .pending)
        #expect(!stub.requests.contains { $0.hasPrefix("artist?") })
    }

    @Test func aFailedWorkKeepsTheListForTheOthers() async {
        let broken = "00000000-0000-4000-8000-000000000099"
        let index = Self.library([
            ("Étude", MusicBrainzStub.etude), ("Broken", broken), (Self.cantabile, nil), ("Song in B-flat major", nil),
        ])
        let stub = makeStub()
        stub.fail("work/\(broken)", status: 500)
        let enrichment = makeEnrichment(stub)
        await enrichment.enrich(index)
        enrichment.stop()
        #expect(enrichment.composed(Self.work(Self.cantabile, in: index))?.span == YearSpan(1834))
        #expect(enrichment.link(of: Self.work("Song in B-flat major", in: index)) != .unmatched)
        #expect(enrichment.facts(of: Self.work("Broken", in: index)) == nil)
        #expect(stub.requests.count(where: { $0 == Self.list }) == 1)
    }

    /// The composer relation of a work can name another person first.
    @Test func aLaterWorkDoesNotChangeTheComposer() async {
        let index = Self.library([("Étude", MusicBrainzStub.etude), ("Summer", MusicBrainzStub.summer)])
        let enrichment = makeEnrichment(makeStub())
        enrichment.prefer(work: Self.work("Étude", in: index).id)
        await enrichment.enrich(index)
        #expect(enrichment.facts(of: Self.work("Summer", in: index))?.composerID == MusicBrainzStub.vivaldi)
        #expect(enrichment.cache.composerIDs["Frédéric Chopin"] == Self.chopin)
    }

    /// "Look Up Again" for a work without a number needs the list too.
    @Test func lookingUpAgainReadsTheList() async {
        let index = Self.library([("Étude", MusicBrainzStub.etude), (Self.cantabile, nil)])
        let cantabile = Self.work(Self.cantabile, in: index)
        let enrichment = makeEnrichment(makeStub())
        await enrichment.enrich(index)
        enrichment.reject(cantabile)
        #expect(enrichment.link(of: cantabile) == .unmatched)
        await enrichment.lookUpAgain(cantabile)
        #expect(enrichment.composed(cantabile)?.span == YearSpan(1834))
    }

    @Test func failedListFallsBackToSearch() async {
        let stub = MusicBrainzStub()
        let enrichment = Enrichment(
            musicBrainz: stub.musicBrainz, wikidata: stub.wikidata, cacheURL: EnrichmentTests.cacheURL())
        await enrichment.enrich(Self.index)
        #expect(enrichment.composed(Self.work("Étude in C major, Op. 10 No. 1"))?.span == YearSpan(1829))
        #expect(stub.requests.contains("work?\"op. 10 no. 1\" AND artist:\"Chopin\""))
    }
}

@MainActor
struct LookupStatusTextTests {
    @Test func retryTextNamesTheServiceAndItsCondition() {
        let until = Date(timeIntervalSince1970: 1000)
        let busy = LookupStatus.retryText(source: .musicBrainz, failed: false, until: until)
        let down = LookupStatus.retryText(source: .wikidata, failed: true, until: until)
        #expect(busy.hasPrefix("MusicBrainz is busy. Klassik tries again at "))
        #expect(down.hasPrefix("Wikidata is unavailable. Klassik tries again at "))
        #expect(busy.contains(until.localized(date: .omitted, time: .standard)))
        #expect(down.contains(until.localized(date: .omitted, time: .standard)))
    }

    @Test func namesMusicBrainzEvenWithoutAComposer() {
        let text = LookupStatus.text(.init(done: 3, total: 9))
        #expect(text == "Checked 3 of 9 works in MusicBrainz.")
    }

    @Test func namesWikidataInProse() {
        let text = LookupStatus.text(.init(done: 3, total: 9, source: .wikidata))
        #expect(text == "Checked dates for 3 of 9 works in Wikidata.")
        #expect(!text.contains("·"))
    }
}
