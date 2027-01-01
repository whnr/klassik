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
        #expect(first.displayedOffline == .online)
        first.staysOffline = true
        #expect(first.displayedOffline == .offline(.chosen))
        #expect(model().displayedOffline == .offline(.chosen))
        first.staysOffline = false
        #expect(model().displayedOffline == .online)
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

    @Test(arguments: ["lyricist", "arranger"])
    func aListedPerformerHasSomethingOnlyWithAWholeRecording(role: String) {
        let index = WorkIndex(songs: [
            WorkIndexTests.song(
                "v1", album: "Songs", track: 1, work: "Op. 98", performers: [(role, "A contributor")]),
            WorkIndexTests.song(
                "v2", album: "Songs", track: 2, work: "Op. 98", performers: [(role, "A contributor")]),
        ])
        let partial = OnThisIPhone(index: index, tracks: ["v1"])
        #expect(!partial.hasAny(person: "A contributor"))
        let whole = OnThisIPhone(index: index, tracks: ["v1", "v2"])
        #expect(whole.hasAny(person: "A contributor"))
    }

    /// An album with one whole work of several has something to play, but is not whole.
    @Test func anAlbumHasSomethingWhenOneOfItsRecordingsIsWhole() throws {
        let some = OnThisIPhone(index: Self.index, tracks: ["k3"])
        #expect(some.hasAny(try album("Kleiber")))
        #expect(some.hasAny(try album("Kleiber").recording))
        #expect(!some.hasAny(try recording("Op. 67", "Kleiber")))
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

    // MARK: Rows that dim

    private func dimming(_ tracks: Set<String>, _ offline: OfflineState = .offline(.noNetwork)) -> RowDimming {
        RowDimming(offline: offline, onThisIPhone: OnThisIPhone(index: Self.index, tracks: tracks), index: Self.index)
    }

    private func page(_ title: String, _ album: String) throws -> Page {
        .recording(work: try work(title).id, recording: try recording(title, album).id)
    }

    @Test func noRowDimsOnline() throws {
        let rows = dimming([], .online)
        #expect(!rows.dims(.composer("Ludwig van Beethoven")))
        #expect(!rows.dims(.work(try work("Op. 67").id)))
        #expect(!rows.dims(.album("Kleiber")))
        #expect(!rows.dims(try page("Op. 67", "Kleiber")))
        #expect(!rows.dims([try work("Op. 67")]))
        #expect(rows.dimmedTracks(of: try album("Kleiber").recording).isEmpty)
    }

    /// Only the rows with nothing inside them dim: the way to the music that plays stays clear.
    @Test func offlineARowDimsWhenNothingInsideItIsOnThisIPhone() throws {
        let rows = dimming(["k1", "k2"])
        #expect(!rows.dims(.composer("Ludwig van Beethoven")))
        #expect(rows.dims(.composer("Johann Sebastian Bach")))
        #expect(!rows.dims(.performer("Carlos Kleiber")))
        #expect(rows.dims(.performer("Herbert von Karajan")))
        #expect(!rows.dims(.work(try work("Op. 67").id)))
        #expect(rows.dims(.work(try work("Op. 92").id)))
        #expect(!rows.dims(.album("Kleiber")))
        #expect(rows.dims(.album("Karajan")))
        #expect(!rows.dims(try page("Op. 67", "Kleiber")))
        #expect(rows.dims(try page("Op. 67", "Karajan")))
    }

    @Test func everyOfflineCauseDims() {
        for cause in [OfflineState.Cause.noNetwork, .serverDoesNotAnswer, .chosen] {
            #expect(dimming([], .offline(cause)).dims(.composer("Ludwig van Beethoven")))
        }
    }

    @Test func aSetDimsWhenNoneOfItsWorksIsOnThisIPhone() throws {
        let rows = dimming(["k3"])
        #expect(!rows.dims([try work("Op. 67"), try work("Op. 92")]))
        #expect(rows.dims([try work("Op. 67"), try work("BWV 1007")]))
    }

    /// A movement plays with its recording, so one movement on the device alone stays dim.
    @Test func theMovementsOfARecordingThatIsNotWholeDim() throws {
        #expect(dimming(["k1"]).dimmedTracks(of: try recording("Op. 67", "Kleiber")) == ["k1", "k2"])
        #expect(dimming(["k1", "k2"]).dimmedTracks(of: try recording("Op. 67", "Kleiber")).isEmpty)
    }

    /// On an album page each track follows its own recording.
    @Test func onAnAlbumOnlyTheTracksOfAMissingRecordingDim() throws {
        #expect(dimming(["k1", "k2"]).dimmedTracks(of: try album("Kleiber").recording) == ["k3"])
    }

    /// A role or a settings page names no music of its own.
    @Test func aPageWithoutMusicNeverDims() {
        #expect(!dimming([]).dims(.genres))
        #expect(!dimming([]).dims(.performers()))
    }

    @Test func aDimmedLineSaysWhyLast() throws {
        let line = PageLine.work(try work("Op. 92"))
        #expect(
            line.spokenValue(in: .rich, isDimmed: true)
                == "\(line.spokenValue(in: .rich)), \(L("Not on this iPhone"))")
    }

    /// Tracks of a former library, such as files in the music cache, change nothing.
    @Test func tracksOutsideTheIndexCountForNothing() throws {
        let here = OnThisIPhone(index: Self.index, tracks: ["gone"])
        #expect(!here.hasAny(person: "Ludwig van Beethoven"))
        #expect(!here.hasAny(try album("Suites")))
    }
}
