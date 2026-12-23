import Foundation
import Testing

@testable import Klassik

struct WorkIndexTests {
    static func song(
        _ id: String, album: String, track: Int, composer: String = "Ludwig van Beethoven", work: String? = nil,
        year: Int? = nil, performers: [(String, String)] = [], movement: (number: Int, count: Int)? = nil,
        contributors: [Song.Contributor]? = nil, grouping: String? = nil
    ) -> Song {
        Song(
            id: id, title: "Track \(track)", album: album, albumId: album, artist: "Album Artist", track: track,
            discNumber: 1, year: year, displayComposer: composer,
            contributors: contributors
                ?? performers.map { Song.Contributor(role: $0.0, artist: Song.Artist(id: $0.1, name: $0.1)) },
            works: work.map { [Song.Work(name: $0)] },
            movements: movement.map { [Song.Movement(name: "M", number: $0.number, count: $0.count)] },
            groupings: grouping.map { [$0] })
    }

    @Test func groupsTaggedWorksIntoRecordingsByAlbum() throws {
        let index = WorkIndex(songs: [
            Self.song("b2", album: "Karajan", track: 2, work: "Op. 67", year: 1963),
            Self.song("b1", album: "Karajan", track: 1, work: "Op. 67", year: 1963),
            Self.song("a1", album: "Kleiber", track: 1, work: "Op. 67", year: 1975),
            Self.song("k1", album: "Bach", track: 1, composer: "Johann Sebastian Bach", work: "BWV 1007"),
        ])
        #expect(index.composers.map(\.name) == ["Johann Sebastian Bach", "Ludwig van Beethoven"])
        let fifth = try #require(index.composers.last?.works.first)
        #expect(fifth.isTagged)
        #expect(fifth.recordings.map(\.album) == ["Karajan", "Kleiber"])
        #expect(fifth.recordings.first?.songs.map(\.id) == ["b1", "b2"])
    }

    @Test(arguments: [false, true])
    func tracksWithoutComposerHaveOnlyAnAlbumRoute(tagged: Bool) throws {
        let tracks = [
            Self.song("a", album: "Mystery", track: 1, composer: "", work: tagged ? "Lost Piece" : nil),
            Self.song("b", album: "Mystery", track: 2, composer: "", work: tagged ? "Lost Piece" : nil),
        ]
        let index = WorkIndex(songs: tracks)
        #expect(index.composers.isEmpty)
        let album = try #require(index.album("Mystery"))
        #expect(album.parts.isEmpty)
        #expect(!album.showsWorkHeadings)
        #expect(album.item.recording.songs.map(\.id) == ["a", "b"])
        #expect(Page(playing: album.item) == .album(album.id))
    }

    @Test func workIDDoesNotSupplyAMissingComposer() throws {
        var credited = Self.song("a", album: "Named", track: 1, work: "Sonata")
        var uncredited = Self.song("b", album: "Mystery", track: 1, composer: "", work: "Sonata")
        credited.works = [Song.Work(name: "Sonata", musicBrainzId: "same-work")]
        uncredited.works = credited.works
        for tracks in [[credited, uncredited], [uncredited, credited]] {
            let index = WorkIndex(songs: tracks)
            #expect(index.composers.map(\.name) == ["Ludwig van Beethoven"])
            #expect(index.composers.flatMap(\.works).flatMap(\.recordings).flatMap(\.songs).map(\.id) == ["a"])
            #expect(try #require(index.album("Mystery")).tracks.map(\.id) == ["b"])
        }
    }

    @Test func albumOnlyRoutesKeepNotePlacesAndBackupDescriptions() throws {
        let index = WorkIndex(songs: [
            Self.song("u", album: "Mystery", track: 1, composer: "", work: "Lost Piece")
        ])
        let album = try #require(index.album("Mystery"))
        let key = "work:Unknown Composer|Lost Piece|Mystery"
        #expect(NotePlace.places(in: album.recording, index: index) == [NotePlace(recording: key, movement: 0)])
        let description = index.backupRecording(key)
        #expect(description.album == "Mystery")
        #expect(description.movements.map(\.title) == ["Track 1"])
        #expect(index.backupCandidates.map(\.id) == [key])
    }

    @Test func findsEveryComposerWorkAndPerformerByID() {
        let index = WorkIndex(songs: [
            Self.song("a", album: "One", track: 1, work: "Op. 67", performers: [("conductor", "Kleiber")]),
            Self.song("b", album: "One", track: 2, work: "Op. 60", performers: [("conductor", "Kleiber")]),
            Self.song("c", album: "Two", track: 1, composer: "Bach", work: "BWV 1007", performers: [("cello", "Ma")]),
            Self.song("d", album: "Two", track: 2, composer: "Bach", performers: [("conductor", "Karajan")]),
        ])
        #expect(index.composers.count == 2)
        #expect(index.composers.flatMap(\.works).count == 4)
        #expect(!index.performers.isEmpty)
        for composer in index.composers {
            #expect(index.composer(named: composer.name)?.works.map(\.id) == composer.works.map(\.id))
            for work in composer.works {
                #expect(index.work(work.id)?.title == work.title)
                #expect(index.work(work.id)?.composer == composer.name)
            }
        }
        for performer in index.performers {
            #expect(index.performer(named: performer.name)?.entries.map(\.id) == performer.entries.map(\.id))
        }
        #expect(index.composer(named: "Nobody") == nil)
        #expect(index.work("work:Nobody|Nothing") == nil)
        #expect(index.performer(named: "Nobody") == nil)
    }

    /// A work without a composer has no page, so a lookup by ID must not open one.
    @Test func aWorkWithoutAComposerIsNotFoundByID() throws {
        let index = WorkIndex(songs: [Self.song("u", album: "Mystery", track: 1, composer: "", work: "Lost Piece")])
        let work = try #require(index.albumOnlyWorks.first)
        #expect(index.work(work.id) == nil)
        #expect(index.composer(named: Song.unknownComposer) == nil)
    }

    /// Notes, favourites and downloads on the device store these texts.
    @Test func idsKeepTheirStoredText() throws {
        let named = Self.song("a", album: "One", track: 1, work: "Op. 67")
        var tagged = named
        tagged.works = [Song.Work(name: "Op. 67", musicBrainzId: "fifth")]
        let untagged = Self.song("b", album: "One", track: 2)
        let texts: [(Song, String, WorkKind)] = [
            (named, "work:Ludwig van Beethoven|Op. 67", .named),
            (tagged, "mbid:fifth", .musicBrainz),
            (untagged, "album:Ludwig van Beethoven|One", .untagged),
        ]
        for (song, text, kind) in texts {
            #expect(WorkIndex.workKey(song) == text)
            #expect(WorkKind(id: text) == kind)
            #expect(WorkIndex.recordingID(of: song) == "\(text)|One")
            #expect(WorkKind(id: "\(text)|One") == kind)
            let recordings = WorkIndex(songs: [song]).composers.flatMap(\.works).flatMap(\.recordings)
            #expect(recordings.map(\.id) == ["\(text)|One"])
        }
        let whole = try #require(WorkIndex.album([named, untagged]))
        #expect(whole.work.id == "album|One")
        #expect(whole.recording.id == "album|One")
        #expect(WorkKind(id: whole.work.id) == .wholeAlbum)
        #expect(WorkKind.wholeAlbum.value(in: whole.work.id) == "One")
        #expect(WorkKind.wholeAlbum.value(in: "album:Bach|One") == nil)
        #expect(WorkKind(id: "w") == nil)
    }

    @Test func setsFollowTheGroupingTagInNaturalOrder() throws {
        func piece(_ id: String, _ work: String, _ grouping: String?) -> Song {
            Self.song(id, album: "Edition", track: 1, composer: "Frédéric Chopin", work: work, grouping: grouping)
        }
        let chopin = try #require(
            WorkIndex(songs: [
                piece("a", "Mazurka No. 5", "Mazurkas, Op. 7"),
                piece("b", "Mazurka No. 1", "Mazurkas, Op. 17"),
                piece("c", "Mazurka No. 2", "Mazurkas, Op. 7"),
                piece("d", "Waltz in A minor", nil),
            ]).composers.first)
        #expect(chopin.sets.map(\.name) == ["Mazurkas, Op. 7", "Mazurkas, Op. 17"])
        #expect(chopin.sets.first?.works.map(\.title) == ["Mazurka No. 2", "Mazurka No. 5"])
        #expect(chopin.looseWorks.map(\.title) == ["Waltz in A minor"])
    }

    @Test func genresShowOnceWhenTheServerSendsThemTwice() {
        let song = Song(id: "g", title: "T", genre: "Classical", genres: [Song.Genre(name: "Classical")])
        #expect(song.allGenres == ["Classical"])
    }

    @Test func tagsScreenExplainsAWholeAlbum() throws {
        let tracks = [Self.song("t1", album: "Box", track: 1, work: "Op. 60")]
        let whole = try #require(WorkIndex.album(tracks)).work
        #expect(whole.groupingReason.hasPrefix("A whole album"))
    }

    /// A whole album plays in disc and track order and names each track in full, because it can hold several works.
    @Test func albumPlaysAllTracksOnce() throws {
        var movement = Self.song("m2", album: "Encores", track: 2, work: "Op. 98")
        movement.movements = [Song.Movement(name: "Allegro giocoso")]
        let duplicate = Self.song("x1", album: "Encores", track: 1)
        let album = try #require(WorkIndex.album([movement, Self.song("m1", album: "Encores", track: 1), duplicate]))
        #expect(album.recording.isAlbum)
        #expect(album.recording.songs.map(\.id) == ["m1", "m2"])
        #expect(album.recording.title(of: movement) == "Track 2")
        #expect(album.recording.names.flatMap(\.names) == ["Album Artist"])
        #expect(album.work.title == "Encores")
        #expect(WorkIndex.album([]) == nil)
    }

    @Test(arguments: [false, true])
    func albumPerformersMatchDirectAndRecordingWalks(visitRecordingFirst: Bool) throws {
        let brahms = Self.song(
            "b", album: "Romantic Encores", track: 1, work: "Op. 98",
            performers: [("performer", "Sine Wave Chamber Orchestra"), ("conductor", "Carl Fixture")])
        let mozart = Self.song(
            "m", album: "Romantic Encores", track: 2, work: "K. 467",
            contributors: [
                .init(role: "conductor", artist: .init(id: "c", name: "Carl Fixture")),
                .init(
                    role: "performer", subRole: "orchestra", artist: .init(id: "o", name: "Sine Wave Chamber Orchestra")
                ),
                .init(role: "performer", subRole: "piano", artist: .init(id: "p", name: "Daniel Keys")),
            ])
        var encore = Self.song("e", album: "Romantic Encores", track: 1)
        encore.discNumber = 2
        encore.artist = "Guest Soloist"

        // Sync responses and contributor lists can arrive in either order.
        for tracks in [[brahms, mozart, encore], [encore, mozart, brahms], [mozart, brahms, encore]] {
            for reverseContributors in [false, true] {
                let tracks = tracks.map { song in
                    var song = song
                    if reverseContributors { song.contributors = song.contributors?.reversed() }
                    return song
                }
                if visitRecordingFirst {
                    let index = WorkIndex(songs: tracks)
                    let recording = try #require(index.composers.first?.works.first?.recordings.first)
                    #expect(!recording.songs.isEmpty)
                }
                let album = try #require(WorkIndex.album(tracks))
                #expect(
                    album.recording.names.flatMap(\.names)
                        == ["Carl Fixture", "Daniel Keys", "Sine Wave Chamber Orchestra", "Guest Soloist"])
                #expect(album.recording.summary.contains("•") == false)
                #expect(album.recording.songs.map(\.id) == ["b", "m", "e"])
            }
        }
    }

    @Test func albumOrdersEqualTrackNumbersByID() throws {
        let first = Self.song("a", album: "A", track: 1, performers: [("performer", "First Soloist")])
        var second = Self.song("b", album: "A", track: 1, performers: [("performer", "Second Soloist")])
        second.title = "Other Track"
        for tracks in [[first, second], [second, first]] {
            let album = try #require(WorkIndex.album(tracks))
            #expect(album.recording.names.flatMap(\.names) == ["First Soloist", "Second Soloist"])
        }
    }

    @Test func albumIsTheWorkWithoutWorkTag() throws {
        let index = WorkIndex(songs: [
            Self.song("s1", album: "Symphonie Nr.5", track: 1), Self.song("s2", album: "Symphonie Nr.5", track: 2),
        ])
        let work = try #require(index.composers.first?.works.first)
        #expect(!work.isTagged)
        #expect(work.title == "Symphonie Nr.5")
        #expect(work.recordings.first?.songs.count == 2)
    }

    /// The server holds some files twice; each movement plays once.
    @Test func dropsDuplicateTracks() {
        let index = WorkIndex(songs: [
            Self.song("s1", album: "Symphonie Nr.5", track: 1), Self.song("s1-copy", album: "Symphonie Nr.5", track: 1),
        ])
        #expect(index.composers.first?.works.first?.recordings.first?.songs.map(\.id) == ["s1"])
    }

    @Test func conductorLeadsAndTheTrackArtistStandsInWithoutRoles() {
        let tagged = Self.song(
            "t", album: "A", track: 1, performers: [("conductor", "Anna Probe"), ("performer", "Eva Bogen")])
        #expect(Roles.lines(of: [tagged]).flatMap(\.names) == ["Anna Probe", "Eva Bogen"])
        #expect(Roles.lines(of: [Self.song("u", album: "A", track: 1)]).flatMap(\.names) == ["Album Artist"])
    }

    @Test(
        arguments: [
            (["Symphonie Nr.5 c-moll (1)", "Symphonie Nr.5 c-moll (2)"], "Symphonie Nr.5 c-moll"),
            (
                ["Violin Concerto in E minor, Op. 64: I. Allegro", "Violin Concerto in E minor, Op. 64: II. Andante"],
                "Violin Concerto in E minor, Op. 64"
            ),
            (["Symphony No. 9: IV. Presto"], "Symphony No. 9: IV. Presto"),
            (["Blue Sine", "Square Dance"], nil),
        ] as [([String], String?)])
    func sharedTitleNamesTheWork(titles: [String], expected: String?) {
        #expect(WorkIndex.commonTitle(titles) == expected)
    }

    /// A WORK tag such as "Op. 67" alone does not say which symphony it is.
    @Test func contextNamesTheWorkFromTitlesAndAlbum() throws {
        var first = Self.song("s1", album: "Symphonie Nr.5", track: 1, work: "Op. 67")
        var second = Self.song("s2", album: "Symphonie Nr.5", track: 2, work: "Op. 67")
        first.title = "Symphonie Nr.5 c-moll (1)"
        second.title = "Symphonie Nr.5 c-moll (2)"
        let work = try #require(WorkIndex(songs: [first, second]).composers.first?.works.first)
        #expect(work.context == "Symphonie Nr.5 c-moll")
    }

    /// A row in a list of works shows the title and one detail line, never the track titles (sz-rs30.1.105.75).
    @Test func workRowDetailLeavesOutTheTrackTitles() throws {
        var first = Self.song("s1", album: "Symphonie Nr.3", track: 1, work: "Op. 55")
        first.title = "Symphonie Nr.3 Es-Dur \"Eroica\": I. Allegro con brio"
        let work = try #require(WorkIndex(songs: [first]).composers.first?.works.first)
        #expect(!work.context.isEmpty)
        #expect(WorkRow.detail(of: work, composed: "1804") == "Composed\u{00A0}1804, 1\u{00A0}recording")
        #expect(WorkRow.detail(of: work, composed: nil) == "1\u{00A0}recording")
    }

    /// A nickname sits in quotes in the part that all track titles share. Quotes in a movement name do not count.
    @Test func nicknamesComeFromTheSharedPartOfTheTrackTitles() {
        let eroica = [
            "Symphonie Nr.3 Es-Dur \"Eroica\": I. Allegro con brio", "Symphonie Nr.3 Es-Dur \"Eroica\": II. Marcia",
        ]
        #expect(WorkIndex.nicknames(in: eroica) == ["Eroica"])
        #expect(WorkIndex.nicknames(in: ["Klavierkonzert Nr. 5 „Emperor“: I. Allegro"]) == ["Emperor"])
        #expect(WorkIndex.nicknames(in: ["Symphony No. 94 “Surprise”"]) == ["Surprise"])
        #expect(WorkIndex.nicknames(in: ["Quartett «Kaiser»: II. Poco adagio"]) == ["Kaiser"])
        #expect(WorkIndex.nicknames(in: ["Sonata: II. \"Marcia funebre\""]).isEmpty)
        #expect(WorkIndex.nicknames(in: ["Symphonie Nr.5 c-moll (1)", "Symphonie Nr.5 c-moll (2)"]).isEmpty)
        #expect(WorkIndex.nicknames(in: ["Beethoven’s Fifth: I", "Beethoven’s Fifth: II"]).isEmpty)
        #expect(WorkIndex.nicknames(in: []).isEmpty)
    }

    @Test func namesKeepTheirOrderWhateverOrderTheServerSends() {
        func contributor(_ role: String, _ name: String, _ subRole: String? = nil) -> Song.Contributor {
            Song.Contributor(role: role, subRole: subRole, artist: Song.Artist(id: name, name: name))
        }
        let contributors = [
            contributor("conductor", "Anna Probe"), contributor("performer", "Testing Philharmonic", "orchestra"),
            contributor("performer", "Eva Bogen", "violin"), contributor("performer", "Adam Alto", "viola"),
        ]
        let song = Self.song("t", album: "A", track: 1, contributors: contributors)
        let names = Roles.lines(of: [song]).flatMap(\.names)
        #expect(names == ["Anna Probe", "Adam Alto", "Eva Bogen", "Testing Philharmonic"])
        let shuffled = Self.song("t", album: "A", track: 1, contributors: contributors.reversed())
        #expect(Roles.lines(of: [shuffled]).flatMap(\.names) == names)
    }

    @Test func completenessNamesMissingMovements() {
        let part = WorkIndex.Recording(
            id: "r", album: "A",
            songs: [
                Self.song("a", album: "A", track: 1, movement: (1, 5)),
                Self.song("b", album: "A", track: 2, movement: (3, 5)),
                Self.song("c", album: "A", track: 3, movement: (4, 5)),
            ])
        #expect(part.completeness == "3 of 5 movements")
        #expect(part.isPartial)
        let whole = WorkIndex.Recording(
            id: "r", album: "A", songs: [Self.song("a", album: "A", track: 1, movement: (1, 1))])
        #expect(whole.completeness == nil)
        #expect(!whole.isPartial)
        #expect(WorkIndex.Recording(id: "r", album: "A", songs: []).completeness == nil)
        // Without a movement total the tags do not say, so the recording counts as whole.
        #expect(!WorkIndex.Recording(id: "r", album: "A", songs: [Self.song("a", album: "A", track: 2)]).isPartial)
    }

    /// The tags prove a movement missing when they give a total and a number from 1 to the total is absent.
    @Test(arguments: [
        (numbers: [1, 2, 3], total: 3, partial: false),
        (numbers: [1, 2], total: 3, partial: true),
        (numbers: [2, 3, 4], total: 3, partial: true),
        (numbers: [1, 3], total: 3, partial: true),
        (numbers: [1, 2, 4], total: 4, partial: true),
        (numbers: [3], total: 4, partial: true),
        (numbers: [1], total: 1, partial: false),
        (numbers: [1, 1, 2, 3], total: 3, partial: false),
    ])
    func partialMeansAMovementNumberIsAbsent(numbers: [Int], total: Int, partial: Bool) {
        let songs = numbers.enumerated().map { index, number in
            Self.song("s\(index)", album: "A", track: index + 1, movement: (number, total))
        }
        #expect(WorkIndex.Recording(id: "r", album: "A", songs: songs).isPartial == partial)
    }

    /// A gap counts only the movements 1 to the total that the recording holds.
    @Test func gapCompletenessCountsTheMovementsInRange() {
        let songs = [2, 3, 4].enumerated().map { index, number in
            Self.song("s\(index)", album: "A", track: index + 1, movement: (number, 3))
        }
        #expect(WorkIndex.Recording(id: "r", album: "A", songs: songs).completeness == "2 of 3 movements")
    }

    /// Without a total in the tags, nothing proves a movement missing: one track, several tracks and an album stay
    /// out of the partial list.
    @Test func noTotalIsNeverPartial() {
        let one = [Self.song("a", album: "A", track: 1)]
        let several = [Self.song("a", album: "A", track: 1), Self.song("b", album: "A", track: 3)]
        #expect(!WorkIndex.Recording(id: "r", album: "A", songs: one).isPartial)
        #expect(!WorkIndex.Recording(id: "r", album: "A", songs: several).isPartial)
        let album = WorkIndex.Recording(
            id: "r", album: "A", songs: [Self.song("a", album: "A", track: 1, movement: (1, 4))], isAlbum: true)
        #expect(!album.isPartial)
    }

    /// One work with two movements on consecutive tracks gives every work a heading.
    @Test func albumHeadsWorksWhenOneWorkHasConsecutiveMovements() throws {
        let index = WorkIndex(songs: [
            Self.song("e1", album: "Recital", track: 1, work: "Etude"),
            Self.song("s1", album: "Recital", track: 2, work: "Sonata", movement: (1, 2)),
            Self.song("s2", album: "Recital", track: 3, work: "Sonata", movement: (2, 2)),
            Self.song("w1", album: "Recital", track: 4, work: "Waltz"),
        ])
        let album = try #require(index.album("Recital"))
        #expect(album.showsWorkHeadings)
        #expect(album.parts.map(\.title) == ["Etude", "Sonata", "Waltz"])
        #expect(album.blocks.map { $0.part?.title } == ["Etude", "Sonata", "Waltz"])
        #expect(album.blocks.map(\.start) == [0, 1, 3])
        #expect(album.blocks[1].tracks.map(\.id) == ["s1", "s2"])
        // A heading opens the recording of this album's tracks of the work.
        for part in album.parts {
            let work = try #require(index.composers.flatMap(\.works).first(where: { $0.id == part.workID }))
            #expect(work.recordings.contains { $0.id == part.recordingID })
        }
    }

    @Test func albumOfSinglePiecesIsAPlainListWithTitlesAsTagged() throws {
        let index = WorkIndex(songs: [
            Self.song("a", album: "Chopin Album", track: 1, work: "Nocturne"),
            Self.song("b", album: "Chopin Album", track: 2, work: "Waltz"),
            Self.song("c", album: "Chopin Album", track: 3, work: "Polonaise"),
        ])
        let album = try #require(index.album("Chopin Album"))
        #expect(!album.showsWorkHeadings)
        let block = try #require(album.blocks.first)
        #expect(album.blocks.count == 1 && block.part == nil && block.start == 0)
        #expect(block.tracks.map { album.title(of: $0, in: block) } == ["Track 1", "Track 2", "Track 3"])
        // The works stay in the index in disc order, whatever the page shows.
        #expect(album.parts.map(\.title) == ["Nocturne", "Waltz", "Polonaise"])
    }

    @Test func aWorkSplitByAnotherTrackGivesNoHeadings() throws {
        let index = WorkIndex(songs: [
            Self.song("a", album: "Split", track: 1, work: "Sonata", movement: (1, 2)),
            Self.song("b", album: "Split", track: 2, work: "Etude"),
            Self.song("c", album: "Split", track: 3, work: "Sonata", movement: (2, 2)),
        ])
        let album = try #require(index.album("Split"))
        #expect(!album.showsWorkHeadings)
    }

    @Test func tracksWithoutWorkTagStandInOneBlockUnderHeadings() throws {
        let index = WorkIndex(songs: [
            Self.song("s1", album: "Mixed", track: 1, work: "Sonata", movement: (1, 2)),
            Self.song("s2", album: "Mixed", track: 2, work: "Sonata", movement: (2, 2)),
            Self.song("x1", album: "Mixed", track: 3),
            Self.song("x2", album: "Mixed", track: 4),
        ])
        let album = try #require(index.album("Mixed"))
        #expect(album.showsWorkHeadings)
        #expect(album.blocks.map { $0.part?.title } == ["Sonata", nil])
        #expect(album.blocks[1].tracks.map(\.id) == ["x1", "x2"])
        #expect(album.blocks[1].start == 2)
    }

    @Test func albumHoldsTracksInDiscOrderAndItsYear() throws {
        var late = Self.song("d2", album: "Box", track: 1, year: 1990)
        late.discNumber = 2
        let early = Self.song("d1", album: "Box", track: 5, year: 1988)
        let index = WorkIndex(songs: [late, early])
        let album = try #require(index.album("Box"))
        #expect(album.tracks.map(\.id) == ["d1", "d2"])
        #expect(album.year == 1988)
        #expect(album.item.recording.isAlbum)
        #expect(album.item.recording.songs.count == 2)
    }

    /// The index holds each album once, in title order.
    @Test func indexHoldsEachAlbumOnceByTitle() {
        let index = WorkIndex(songs: [
            Self.song("z", album: "Zeta", track: 1, work: "Op. 1"),
            Self.song("a1", album: "Alpha", track: 1, work: "Op. 2"),
            Self.song("a2", album: "Alpha", track: 2, work: "Op. 2"),
        ])
        #expect(index.albums.map(\.title) == ["Alpha", "Zeta"])
        #expect(index.album("Missing") == nil)
    }

    @Test func albumWithoutWorkTagIsOneEntryUnderItsComposerAndOpensTheAlbumPage() throws {
        let index = WorkIndex(songs: [
            Self.song("s1", album: "Symphonie Nr.5", track: 1), Self.song("s2", album: "Symphonie Nr.5", track: 2),
        ])
        let composer = try #require(index.composers.first)
        #expect(composer.works.count == 1)
        let entry = try #require(composer.works.first)
        #expect(!entry.isTagged)
        let album = try #require(entry.albumKey.flatMap { index.album($0) })
        #expect(album.title == "Symphonie Nr.5")
        #expect(album.parts.isEmpty && !album.showsWorkHeadings)
        // The whole album is one queue item.
        #expect(album.item.recording.isAlbum && album.item.recording.songs.map(\.id) == ["s1", "s2"])
        #expect(Page(playing: album.item) == .album(album.id))
    }

    @Test func taggedWorkHasNoAlbumPageOfItsOwn() throws {
        let index = WorkIndex(songs: [Self.song("a", album: "A", track: 1, work: "Op. 1")])
        let work = try #require(index.composers.first?.works.first)
        #expect(work.albumKey == nil)
    }
}
