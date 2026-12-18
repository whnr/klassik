import Foundation
import Testing

@testable import Klassik

struct OfflineStateTests {
    @Test func onlineWhenThePathWorksAndTheServerAnswers() {
        for mode in [DataMode.normal, .constrained] {
            #expect(OfflineState(dataMode: mode, trouble: nil, staysOffline: false) == .online)
        }
    }

    /// A refusal is an answer: the server is there.
    @Test func aRefusedChangeIsNotOffline() {
        #expect(OfflineState(dataMode: .normal, trouble: .refused, staysOffline: false) == .online)
    }

    @Test func namesTheCause() {
        #expect(
            OfflineState(dataMode: .offline, trouble: nil, staysOffline: false) == .offline(.noNetwork))
        #expect(
            OfflineState(dataMode: .normal, trouble: .unreachable, staysOffline: false)
                == .offline(.serverDoesNotAnswer))
        #expect(OfflineState(dataMode: .normal, trouble: nil, staysOffline: true) == .offline(.chosen))
    }

    /// Without a network the server cannot answer, so the network is the cause.
    @Test func noNetworkWinsOverAServerThatDoesNotAnswer() {
        #expect(
            OfflineState(dataMode: .offline, trouble: .unreachable, staysOffline: false) == .offline(.noNetwork))
    }

    /// The listener's choice holds whatever the network does.
    @Test func theChoiceWinsOverEveryOtherCause() {
        #expect(OfflineState(dataMode: .offline, trouble: .unreachable, staysOffline: true) == .offline(.chosen))
        #expect(OfflineState(dataMode: .constrained, trouble: .refused, staysOffline: true) == .offline(.chosen))
    }

    @MainActor @Test func stayOfflineHoldsAfterARestart() {
        let defaults = UserDefaults(suiteName: "OfflineStateTests.\(UUID().uuidString)")!
        func model() -> AppModel {
            AppModel(store: CredentialStore(), library: Library(), listener: ListenerData(), defaults: defaults)
        }
        let first = model()
        #expect(first.offline == .online)
        first.staysOffline = true
        #expect(first.offline == .offline(.chosen))
        #expect(model().offline == .offline(.chosen))
        first.staysOffline = false
        #expect(model().offline == .online)
    }
}

struct OnThisIPhoneTests {
    private static func song(
        _ id: String, album: String, track: Int, composer: String = "Ludwig van Beethoven", work: String?,
        conductor: String? = nil
    ) -> Song {
        WorkIndexTests.song(
            id, album: album, track: track, composer: composer, work: work,
            performers: conductor.map { [("conductor", $0)] } ?? [])
    }

    /// Two recordings of the Fifth, one album with the Fifth and the Seventh, a Bach album and a track without a
    /// WORK tag.
    private static let index = WorkIndex(songs: [
        song("k1", album: "Kleiber", track: 1, work: "Op. 67", conductor: "Carlos Kleiber"),
        song("k2", album: "Kleiber", track: 2, work: "Op. 67", conductor: "Carlos Kleiber"),
        song("k3", album: "Kleiber", track: 3, work: "Op. 92", conductor: "Carlos Kleiber"),
        song("c1", album: "Karajan", track: 1, work: "Op. 67", conductor: "Herbert von Karajan"),
        song("c2", album: "Karajan", track: 2, work: "Op. 67", conductor: "Herbert von Karajan"),
        song("b1", album: "Suites", track: 1, composer: "Johann Sebastian Bach", work: "BWV 1007"),
        song("u1", album: "Encores", track: 1, composer: "Johann Sebastian Bach", work: nil),
    ])

    private func work(_ title: String) throws -> WorkIndex.Work {
        try #require(Self.index.composers.flatMap(\.works).first { $0.title == title })
    }

    private func recording(_ title: String, _ album: String) throws -> WorkIndex.Recording {
        try #require(try work(title).recordings.first { $0.album == album })
    }

    private func album(_ key: String) throws -> WorkIndex.Album {
        try #require(Self.index.album(key))
    }

    @Test func nothingIsOnAnEmptyIPhone() throws {
        let here = OnThisIPhone(index: Self.index, tracks: [])
        #expect(!here.isWhole(try recording("Op. 67", "Kleiber")))
        #expect(!here.hasAny(try work("Op. 67")))
        #expect(!here.hasAny(try album("Kleiber")))
        #expect(!here.hasAny(person: "Ludwig van Beethoven"))
        #expect(!here.hasAny(person: "Carlos Kleiber"))
    }

    /// A partial recording does not play offline, so it counts as nothing.
    @Test func aRecordingCountsOnlyWhole() throws {
        let partial = OnThisIPhone(index: Self.index, tracks: ["k1"])
        #expect(!partial.isWhole(try recording("Op. 67", "Kleiber")))
        #expect(!partial.hasAny(try work("Op. 67")))
        #expect(!partial.hasAny(person: "Ludwig van Beethoven"))
        #expect(!partial.hasAny(person: "Carlos Kleiber"))
        let whole = OnThisIPhone(index: Self.index, tracks: ["k1", "k2"])
        #expect(whole.isWhole(try recording("Op. 67", "Kleiber")))
        #expect(!whole.isWhole(try recording("Op. 67", "Karajan")))
    }

    @Test func aWorkHasSomethingWhenOneRecordingIsWhole() throws {
        let here = OnThisIPhone(index: Self.index, tracks: ["c1", "c2"])
        #expect(here.hasAny(try work("Op. 67")))
        #expect(!here.hasAny(try work("Op. 92")))
    }

    /// A person is a composer or a performer, by name.
    @Test func aPersonHasSomethingWhenAWorkOrARecordingOfThemIsWhole() throws {
        let here = OnThisIPhone(index: Self.index, tracks: ["c1", "c2"])
        #expect(here.hasAny(person: "Ludwig van Beethoven"))
        #expect(here.hasAny(person: "Herbert von Karajan"))
        #expect(!here.hasAny(person: "Carlos Kleiber"))
        #expect(!here.hasAny(person: "Johann Sebastian Bach"))
    }

    /// An album with one whole work of several has something to play, but is not whole.
    @Test func anAlbumHasSomethingWhenOneOfItsRecordingsIsWhole() throws {
        let some = OnThisIPhone(index: Self.index, tracks: ["k3"])
        #expect(some.hasAny(try album("Kleiber")))
        #expect(!some.isWhole(try album("Kleiber")))
        #expect(some.hasAny(person: "Carlos Kleiber"))
        let all = OnThisIPhone(index: Self.index, tracks: ["k1", "k2", "k3"])
        #expect(all.isWhole(try album("Kleiber")))
        #expect(all.isWhole(try album("Kleiber").recording))
    }

    @Test func aTrackWithoutAWorkTagIsItsOwnRecording() throws {
        let here = OnThisIPhone(index: Self.index, tracks: ["u1"])
        #expect(here.hasAny(try album("Encores")))
        #expect(here.isWhole(try album("Encores")))
        #expect(here.hasAny(person: "Johann Sebastian Bach"))
        #expect(!here.hasAny(try album("Suites")))
    }

    /// Tracks of a former library, such as files in the music cache, change nothing.
    @Test func tracksOutsideTheIndexCountForNothing() throws {
        let here = OnThisIPhone(index: Self.index, tracks: ["gone"])
        #expect(!here.hasAny(person: "Ludwig van Beethoven"))
        #expect(!here.hasAny(try album("Suites")))
    }
}
