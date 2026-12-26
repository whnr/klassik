import Foundation
import Testing

@testable import Klassik

struct SearchTests {
    static func song(
        _ id: String, album: String, track: Int = 1, title: String? = nil, composer: String, work: String? = nil,
        albumArtist: String? = nil, year: Int? = nil, people: [(role: String, sub: String?, name: String)] = [],
        grouping: String? = nil
    ) -> Song {
        Song(
            id: id, title: title ?? "Track \(track)", album: album, albumId: album, artist: albumArtist,
            displayAlbumArtist: albumArtist, track: track, discNumber: 1, year: year, displayComposer: composer,
            contributors: people.map {
                Song.Contributor(role: $0.role, subRole: $0.sub, artist: Song.Artist(id: $0.name, name: $0.name))
            },
            works: work.map { [Song.Work(name: $0)] },
            groupings: grouping.map { [$0] })
    }

    static let dvorak = "Antonín Dvořák"
    static let kubelik = "Rafael Kubelík"

    /// Two Dvořák symphonies under Kubelík, a Bach suite, a Chopin set and an album without WORK tags.
    static let songs: [Song] = [
        song(
            "d9", album: "Dvořák Symphonies", composer: dvorak, work: "Symphony No. 9 in E minor, Op. 95",
            albumArtist: kubelik, year: 1972,
            people: [("conductor", nil, kubelik), ("performer", nil, "Berliner Philharmoniker")]),
        song(
            "d8", album: "Dvořák Symphonies", track: 2, composer: dvorak, work: "Symphony No. 8 in G major, Op. 88",
            albumArtist: kubelik, year: 1972,
            people: [("conductor", nil, kubelik), ("performer", nil, "Berliner Philharmoniker")]),
        song(
            "d9b", album: "New World", composer: dvorak, work: "Symphony No. 9 in E minor, Op. 95",
            albumArtist: "Václav Talich", year: 1954, people: [("conductor", nil, "Václav Talich")]),
        song(
            "k1", album: "Kubelík plays", composer: kubelik, work: "Sonata for Violin",
            albumArtist: kubelik, year: 1960, people: [("performer", "violin", kubelik)]),
        song(
            "b1", album: "Cello Suites", composer: "Johann Sebastian Bach", work: "Suite No. 1, BWV 1007",
            albumArtist: "Clara Cellotest", people: [("performer", "cello", "Clara Cellotest")]),
        song(
            "c1", album: "Nocturnes", composer: "Frédéric Chopin", work: "Nocturne No. 1",
            people: [("performer", "piano", "Pia Nissimo")], grouping: "Nocturnes, Op. 9"),
        song(
            "e1", album: "Encores for Søren", title: "Humoresque", composer: dvorak, albumArtist: "Søren Strand",
            year: 2001),
        song(
            "e2", album: "Encores for Søren", track: 2, title: "Liebesleid", composer: "Fritz Kreisler",
            albumArtist: "Søren Strand", year: 2001),
    ]

    static let search = Search(index: WorkIndex(songs: songs))

    @Test func peopleHaveSeparateComposerAndPerformerSections() {
        let results = Search.Results(people: [
            Search.Person(
                name: "Performer", roles: [.init(label: "piano", count: 2, countsWorks: false)], recordings: 2),
            Search.Person(
                name: "Composer", roles: [.init(label: "composer", count: 1, countsWorks: true)], recordings: 1),
        ])
        #expect(results.composers.map(\.name) == ["Composer"])
        #expect(results.performers.map(\.name) == ["Performer"])
        let both = Self.search.results(for: "kubelik")
        #expect(both.composers.map(\.name) == [Self.kubelik])
        #expect(both.performers.isEmpty)
    }

    static let beethoven = "Ludwig van Beethoven"

    /// A WORK tag without the name that the track title carries. The title is unquoted, so it is no nickname.
    static let elise: [Song] = [
        song(
            "f1", album: "Piano Pieces", title: "Bagatelle No. 25 in A minor, Für Elise",
            composer: beethoven, work: "Bagatelle in A minor, WoO 59", albumArtist: "Pia Nissimo"),
        song(
            "f2", album: "Piano Pieces", track: 2, title: "Elise Waltz", composer: "Ellis Elmer",
            work: "Waltz for Elise", albumArtist: "Pia Nissimo"),
    ]

    /// A track title finds its work under Works, and the result names that track. The album of a tagged track is
    /// no result, and no recording shows apart from its work.
    @Test func aTrackTitleFindsItsWorkAndSaysWhich() throws {
        let results = Search(index: WorkIndex(songs: Self.elise)).results(for: "elise")
        #expect(results.works.map(\.title) == ["Waltz for Elise", "Bagatelle in A minor, WoO 59"])
        let bagatelle = try #require(results.works.last)
        #expect(results.workTracks[bagatelle.id] == "Bagatelle No. 25 in A minor, Für Elise")
        #expect(results.workTracks[results.works[0].id] == nil, "A title match names a track")
        #expect(results.albums.isEmpty, "A tagged track title finds its album")
    }

    /// Every word must match the work or one of its track titles.
    @Test func aTrackTitleMatchNeedsEveryWord() {
        let search = Search(index: WorkIndex(songs: Self.elise))
        #expect(search.results(for: "beethoven elise").works.map(\.title) == ["Bagatelle in A minor, WoO 59"])
        #expect(search.results(for: "elise waltz").works.map(\.title) == ["Waltz for Elise"])
        #expect(search.results(for: "beethoven waltz").isEmpty)
    }

    /// The conditions keep the track that found a work.
    @Test func conditionsKeepTheTrackThatFoundAWork() {
        let index = WorkIndex(songs: Self.elise)
        let found = Search(index: index).results(for: "elise")
        let narrowed = SearchFilters(index: index).narrow(
            found, by: [Search.Condition(terms: [Search.Term(scope: .composers, name: Self.beethoven)])])
        #expect(narrowed.results.works.map(\.title) == ["Bagatelle in A minor, WoO 59"])
        #expect(narrowed.results.workTracks == found.workTracks)
    }

    @Test func foldsCaseAndDiacritics() {
        let results = Self.search.results(for: "DVORAK")
        #expect(results.people.map(\.name) == [Self.dvorak])
        #expect(Set(results.works.map(\.title)).count == 2)
        #expect(Self.search.results(for: "frederic").people.map(\.name) == ["Frédéric Chopin"])
        #expect(Self.search.results(for: "kubelik").people.map(\.name) == [Self.kubelik])
    }

    @Test func foldsLettersThatDoNotDecompose() {
        #expect(Search.fold("Søren Łukasz Straße Æther Œuvre") == "soren lukasz strasse aether oeuvre")
        #expect(Self.search.results(for: "soren").albums.map(\.title) == ["Encores for Søren"])
    }

    @Test func matchesWordStartsOnly() {
        #expect(Self.search.results(for: "sym").works.count == 2)
        #expect(Self.search.results(for: "phony").isEmpty)
        #expect(Self.search.results(for: "noct").works.map(\.title) == ["Nocturne No. 1"])
    }

    @Test func everyWordMustStartAWord() {
        let works = Self.search.results(for: "symphony e minor").works
        #expect(works.map(\.title) == ["Symphony No. 9 in E minor, Op. 95"])
        #expect(Self.search.results(for: "symphony cello").isEmpty)
    }

    /// No catalogue prefixes and no aliases: the words match as they are written.
    @Test func knowsNoCataloguePrefixesOrAliases() {
        #expect(Self.search.results(for: "op 95").works.count == 1)
        #expect(Self.search.results(for: "op95").isEmpty)
        #expect(Self.search.results(for: "bwv 1007").works.count == 1)
        #expect(Self.search.results(for: "bwv1007").isEmpty)
        #expect(Self.search.results(for: "kv 95").isEmpty)
    }

    @Test func findsAWorkThroughItsComposerAndItsSet() {
        #expect(Self.search.results(for: "bach").works.map(\.title) == ["Suite No. 1, BWV 1007"])
        #expect(Self.search.results(for: "nocturnes op 9").works.map(\.title) == ["Nocturne No. 1"])
    }

    /// A title that starts with the text comes first, then a title that holds it, then a composer match.
    @Test func ranksTitleStartsFirst() {
        let titles = Self.search.results(for: "s").works.map(\.title)
        #expect(
            titles == [
                "Sonata for Violin", "Suite No. 1, BWV 1007", "Symphony No. 8 in G major, Op. 88",
                "Symphony No. 9 in E minor, Op. 95",
            ])
        let minor = Self.search.results(for: "minor").works.map(\.title)
        #expect(minor == ["Symphony No. 9 in E minor, Op. 95"])
    }

    /// The WORK tag and the movement names leave out a nickname. The track titles keep it, and it finds the work.
    @Test func aNicknameInTheTrackTitlesFindsTheWork() throws {
        let beethoven = "Ludwig van Beethoven"
        let work = "Symphonie Nr. 3 Es-Dur, Op. 55"
        let index = WorkIndex(songs: [
            Self.song(
                "e1", album: "Beethoven 3", title: "Symphonie Nr.3 Es-Dur \"Eroica\": I. Allegro con brio",
                composer: beethoven, work: work),
            Self.song(
                "e2", album: "Beethoven 3", track: 2, title: "Symphonie Nr.3 Es-Dur \"Eroica\": II. Marcia funebre",
                composer: beethoven, work: work),
            Self.song("f1", album: "Beethoven 5", title: "Symphonie Nr.5", composer: beethoven, work: "Op. 67"),
        ])
        let found = Search(index: index).results(for: "eroica").works
        #expect(found.map(\.title) == [work])
        #expect(Search(index: index).results(for: "eroica").workTracks.isEmpty)
        #expect(Search(index: index).results(for: "eroica").workNicknames[try #require(found.first).id] == "Eroica")
        #expect(Search(index: index).results(for: "symphonie").workNicknames.isEmpty, "A plain title match")
        #expect(try #require(found.first).nicknames == ["Eroica"])
    }

    @Test func albumsMatchOnNameArtistAndUntaggedTrackTitles() {
        #expect(Self.search.results(for: "encores").albums.map(\.title) == ["Encores for Søren"])
        #expect(Self.search.results(for: "strand").albums.map(\.title) == ["Encores for Søren"])
        let liebesleid = Self.search.results(for: "liebesleid")
        #expect(liebesleid.albums.map(\.title) == ["Encores for Søren"])
        #expect(liebesleid.works.isEmpty)
        #expect(liebesleid.albumTracks.values.sorted() == ["Liebesleid"])
        #expect(Self.search.results(for: "encores").albumTracks.isEmpty)
        // A track with a WORK tag finds its work, not its album.
        let track = Self.search.results(for: "track")
        #expect(track.albums.isEmpty)
        #expect(track.works.count == 5)
        #expect(Set(track.workTracks.values) == ["Track 1", "Track 2"])
    }

    /// An album without WORK tags is an album, not a work.
    @Test func anUntaggedAlbumIsNoWork() {
        let results = Self.search.results(for: "humoresque")
        #expect(results.works.isEmpty)
        #expect(results.albums.map(\.title) == ["Encores for Søren"])
    }

    @Test func emptyTextFindsNothing() {
        #expect(Self.search.results(for: "").isEmpty)
        #expect(Self.search.results(for: "  ,. ").isEmpty)
    }

    /// One count for each role, the biggest first. A person who composes is a composer result.
    @Test func countsEachRoleOfAPerson() throws {
        func roles(_ text: String) throws -> [Search.Person.Role] {
            try #require(Self.search.results(for: text).people.first).roles
        }
        let kubelik = try #require(Self.search.results(for: "rafael").people.first)
        #expect(kubelik.composes)
        #expect(
            try roles("rafael") == [
                .init(label: "conductor", count: 2, countsWorks: false),
                .init(label: "composer", count: 1, countsWorks: true),
                .init(label: "violin", count: 1, countsWorks: false),
            ])
        #expect(try roles("antonin") == [.init(label: "composer", count: 3, countsWorks: true)])
        let talich = try #require(Self.search.results(for: "talich").people.first)
        #expect(!talich.composes)
        #expect(try roles("talich") == [.init(label: "conductor", count: 1, countsWorks: false)])
    }

    /// People in more of the library come first.
    @Test func peopleWithMoreRecordingsComeFirst() {
        let names = Self.search.results(for: "b").people.map(\.name)
        #expect(names == ["Berliner Philharmoniker", "Johann Sebastian Bach"])
    }

    /// A result is the line of its list page: a person and an album read on Search as on Composers, Performers and
    /// Albums.
    @Test func resultsDrawTheLinesOfTheListPages() throws {
        let index = WorkIndex(songs: Self.songs)
        let album = try #require(index.albums.first { $0.title == "Dvořák Symphonies" })
        let listener = ListPage.Listener(
            people: [
                Self.dvorak: .init(years: "1841–1904", isFavourite: true),
                "Clara Cellotest": .init(years: "born 1970"),
            ],
            albums: [album.id])
        func listed(_ kind: ListPageKind, _ name: String) throws -> PageLine {
            try #require(
                ListPage(index: index, listener: listener, visit: .init(kind: kind), date: .now)
                    .sections.flatMap(\.lines).first { $0.name == name })
        }
        func lines(_ text: String) -> Search.Lines {
            Search.Filtered(results: Self.search.results(for: text)).lines(in: index, listener: listener)
        }
        let composer = try listed(.composers, Self.dvorak)
        #expect(composer.facts == ["1841–1904"])
        #expect(lines("dvorak").composers == [composer])
        #expect(lines("dvorak").albums.filter { $0.id == "album|\(album.id)" } == [try listed(.albums, album.title)])
        let performer = try listed(.performers, "Clara Cellotest")
        #expect(performer.facts == ["born\u{00A0}1970", "cello"])
        #expect(lines("clara").performers == [performer])
        #expect(lines("clara").composers.isEmpty)
    }

    /// Each count reads with the plural form of its number.
    @Test func theSentenceCountsEachSection() {
        let line = PageLine(id: "x", picture: .none, name: "X", destination: .genre("X"))
        let lines = Search.Lines(composers: [line], works: [line, line], performers: [line])
        #expect(lines.sentence == "4 results: 1 Composer, 2 Works, 1 Performer")
        #expect(lines.sectionCounts.map(\.key) == ["Composers", "Works", "Performers"])
    }

    /// A tap on a count passes the open sections above the heading. A folded one has no rows.
    @Test func aCountPassesTheOpenRowsAboveItsHeading() {
        let line = PageLine(id: "x", picture: .none, name: "X", destination: .genre("X"))
        let lines = Search.Lines(
            composers: [line], works: Array(repeating: line, count: 3000), albums: [line, line], performers: [line])
        var folds = SectionFolds()
        #expect(lines.rows(above: "Composers", folds: folds) == 0)
        #expect(lines.rows(above: "Works", folds: folds) == 1)
        #expect(lines.rows(above: "Performers", folds: folds) == 3003)
        folds.toggle("Works")
        #expect(lines.rows(above: "Performers", folds: folds) == 3)
    }

    /// A work line reads its composer and recordings, or with conditions the recordings that match, and then the
    /// track title or nickname that found it.
    @Test func aWorkLineReadsComposerRecordingsAndWhatFoundIt() throws {
        let index = WorkIndex(songs: Self.songs)
        let found = Self.search.results(for: "symphony 9")
        let nine = try #require(found.works.first)
        var filtered = Search.Filtered(results: found)
        let line = try #require(filtered.lines(in: index, listener: .init()) { $0.id == nine.id }.works.first)
        #expect(line.name == nine.title)
        #expect(line.facts == [Self.dvorak])
        #expect(line.count == .recordings(2))
        #expect(line.picture == .none)
        #expect(line.destination == .work(nine.id))
        #expect(line.isFavourite)
        #expect(line.note == nil)
        filtered.matching = [nine.id: 1]
        let narrowed = try #require(filtered.lines(in: index, listener: .init()).works.first)
        #expect(narrowed.count == .matching(1, of: 2))
        #expect(!narrowed.isFavourite)
        let track = Search.Filtered(results: Self.search.results(for: "humoresque")).lines(in: index, listener: .init())
        #expect(track.albums.map(\.note) == [L("Track: Humoresque")])
        let byTrack = Search.Filtered(results: Self.search.results(for: "track 2")).lines(in: index, listener: .init())
        #expect(byTrack.works.map(\.note) == [L("Track: Track 2")])
    }

    /// A track without a composer reaches its album, including when it carries a work tag.
    @Test func unknownComposerIsNoPerson() {
        let index = WorkIndex(songs: [
            Self.song("u", album: "Mystery", title: "Lost Piece", composer: "", work: "Lost Piece")
        ])
        let search = Search(index: index)
        #expect(search.results(for: "unknown").isEmpty)
        #expect(search.results(for: "lost").works.isEmpty)
        #expect(search.results(for: "lost").albums.map(\.title) == ["Mystery"])
        #expect(Search.people(in: index).isEmpty)
    }
}
