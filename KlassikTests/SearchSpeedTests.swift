import Foundation
import Testing

@testable import Klassik

/// Times the search on a library of realistic size. The run prints the numbers; it fails on no time, because the
/// speed of a CI machine varies.
struct SearchSpeedTests {
    static let forms = [
        "Symphony", "Sonata", "Concerto", "Suite", "Quartet", "Nocturne", "Mass", "Prelude", "Serenade",
    ]
    static let keys = ["C major", "E minor", "G major", "B flat major", "D minor", "F sharp minor"]
    static let syllables = ["ba", "do", "ri", "mel", "sor", "kan", "vel", "tra", "lu", "hen", "zar", "pol"]

    static func name(_ number: Int, _ parts: Int) -> String {
        (0..<parts).map { syllables[(number / Int(pow(12, Double($0)))) % 12] }.joined().capitalized
    }

    /// 300 composers with 10 works each, on 4000 albums of 8 tracks, with 200 conductors, 100 orchestras and 600
    /// soloists.
    static func songs() -> [Song] {
        (0..<4000).flatMap { album -> [Song] in
            let work = album % 3000
            let composer = "\(name(work / 10, 2)) \(name(work / 10 + 7, 3))"
            let title = "\(forms[work % forms.count]) No. \(work % 40 + 1) in \(keys[work % keys.count]), Op. \(work)"
            let people: [(role: String, sub: String?, name: String)] = [
                ("conductor", nil, "\(name(album % 200, 2)) \(name(album % 200 + 3, 2))"),
                ("performer", nil, "\(name(album % 100, 3)) Orchestra"),
                ("performer", "piano", "\(name(album % 600, 2)) \(name(album % 600 + 5, 3))"),
            ]
            return (1...8).map { track in
                SearchTests.song(
                    "\(album)-\(track)", album: "\(composer): \(title) (\(album))", track: track,
                    title: "\(title): \(["I.", "II.", "III.", "IV."][track % 4]) \(name(track, 2))",
                    composer: composer, work: title, albumArtist: people[0].name, year: 1950 + album % 70,
                    people: people)
            }
        }
    }

    static func milliseconds(_ duration: Duration) -> Double {
        Double(duration.components.seconds) * 1000 + Double(duration.components.attoseconds) / 1e15
    }

    /// The median of five runs, in milliseconds.
    static func time(_ body: () -> Void) -> Double {
        let clock = ContinuousClock()
        let runs = (0..<5).map { _ in milliseconds(clock.measure(body)) }.sorted()
        return runs[2]
    }

    @Test func timesASearchOnALargeLibrary() {
        let clock = ContinuousClock()
        let songs = Self.songs()
        var index = WorkIndex()
        let indexTime = Self.milliseconds(clock.measure { index = WorkIndex(songs: songs) })
        var search: Search?
        let build = Self.milliseconds(clock.measure { search = Search(index: index) })
        guard let search else { return }
        let works = index.composers.flatMap(\.works).count
        print(
            "SEARCH-SPEED library songs=\(songs.count) works=\(works) albums=\(index.albums.count)"
                + " index=\(String(format: "%.1f", indexTime))ms search-build=\(String(format: "%.1f", build))ms")
        for text in ["s", "sy", "sym", "symphony", "symphony e", "b", "ba", "bado", "orchestra", "zzz"] {
            var results = Search.Results()
            let time = Self.time { results = search.results(for: text) }
            print(
                "SEARCH-SPEED text=\"\(text)\" ms=\(String(format: "%.1f", time)) works=\(results.works.count)"
                    + " people=\(results.people.count) albums=\(results.albums.count)")
        }
        #expect(works > 1000)
    }

    /// The filter sheet builds its terms once per index; then each tap counts every term of a scope.
    @Test func timesTheFiltersOnALargeLibrary() {
        let clock = ContinuousClock()
        let index = WorkIndex(songs: Self.songs())
        var filters: SearchFilters?
        let build = Self.milliseconds(clock.measure { filters = SearchFilters(index: index) })
        guard let filters else { return }
        let found = Search(index: index).results(for: "symphony")
        let all = filters.pool(of: nil)
        let pool = Self.time { _ = filters.pool(of: found) }
        let text = filters.pool(of: found)
        let composer = filters.choices(in: .composers, conditions: [], pool: all)
        #expect(!composer.isEmpty)
        let one = [Search.Condition(terms: [composer[0].term])]
        var timings: [(String, Double)] = [("filters-build", build), ("pool symphony", pool)]
        for scope in Search.Scope.allCases {
            let time = Self.time { _ = filters.choices(in: scope, conditions: [], pool: all) }
            timings.append(("choices \(scope.title)", time))
        }
        let joined = Self.time { _ = filters.choices(in: .performers, conditions: one, pool: all) }
        let either = Self.time { _ = filters.choices(in: .composers, conditions: one, joining: 0, pool: all) }
        let texted = Self.time { _ = filters.choices(in: .performers, conditions: [], pool: text) }
        let narrowAll = Self.time { _ = filters.narrow(nil, by: one) }
        let narrowText = Self.time { _ = filters.narrow(found, by: one) }
        timings += [
            ("choices Performers and", joined), ("choices Composers or", either), ("choices Performers text", texted),
            ("narrow no text", narrowAll), ("narrow symphony", narrowText),
        ]
        for (name, time) in timings {
            print("FILTER-SPEED \(name) ms=\(String(format: "%.1f", time))")
        }
    }

    /// A third of the albums is heard, and most composers also conduct.
    static func itemSongs() -> [Song] {
        var songs = Self.songs()
        for position in songs.indices {
            let album = position / 8
            if album % 3 == 0 { songs[position].playCount = 1 }
            if album % 20 == 0 {
                let name = "\(Self.name(album / 20, 2)) \(Self.name(album / 20 + 7, 3))"
                songs[position].contributors?.append(
                    .init(role: "conductor", artist: Song.Artist(id: name, name: name)))
            }
        }
        return songs
    }

    /// The songs of the list pages. In `itemSongs`, each composer has a heard album, so Never heard leaves the
    /// composers page empty and its times say nothing. Here nobody heard one composer in ten.
    static func pageSongs() -> [Song] {
        var songs = itemSongs()
        for position in songs.indices {
            let composer = position / 8 % 3000 / 10
            if composer % 10 == 0 { songs[position].playCount = nil }
        }
        return songs
    }

    static func report(_ name: String, _ parts: [(String, Double)]) {
        for (part, time) in parts {
            print("ITEM-FILTER-SPEED \(name): \(part) ms=\(String(format: "%.1f", time))")
        }
    }

    /// Every part of one tap on the filter sheet of a list page: the listener, the page, and the counts of the sheet.
    static func timeTap(
        _ visit: ListPageVisit, named name: String, index: WorkIndex, filters: SearchFilters,
        listener: () -> ListPage.Listener
    ) {
        var known = ListPage.Listener()
        let listen = time { known = listener() }
        var page = ListPage(index: index, listener: known, visit: visit, date: .now, searchFilters: filters)
        let clock = ContinuousClock()
        var parts: [ListPage.TimingPart: [Double]] = [:]
        let draw = time {
            var start = clock.now
            page = ListPage(
                index: index, listener: known, visit: visit, date: .now, searchFilters: filters,
                timing: { part in
                    let end = clock.now
                    parts[part, default: []].append(milliseconds(start.duration(to: end)))
                    start = end
                })
        }
        var pool = Search.Pool()
        // The sheet builds a table of the rows that find keeps, before conditions.
        let rows = time {
            pool = filters.pool(rows: page.findRows, people: page.findPeople, states: page.findStates)
        }
        let sheet = time {
            _ = filters.choices(in: .composers, conditions: visit.conditions, pool: pool)
        }
        #expect(page.count > 0, "\(name)")
        #expect(filters.count(visit.conditions, in: pool) == page.count, "\(name)")
        report(name, [("listener", listen), ("page", draw), ("sheet pool", rows), ("sheet terms", sheet)])
        for part in ListPage.TimingPart.allCases {
            let samples = parts[part, default: []].sorted()
            if !samples.isEmpty { report(name, [("page \(part.rawValue)", samples[samples.count / 2])]) }
        }
        report(name, [("tap, all parts", listen + draw + rows + sheet)])
    }

    /// What one key costs on the main actor: a broad text with Favourites, Never heard and a joined tag. Every tenth
    /// item is a favourite.
    @Test func timesTheItemTermsOnALargeLibrary() {
        let songs = Self.itemSongs()
        let index = WorkIndex(songs: songs)
        let filters = SearchFilters(index: index)
        let every = filters.everyResult
        func tenth(_ names: [String]) -> Set<String> {
            Set(names.enumerated().filter { $0.offset % 10 == 0 }.map(\.element))
        }
        let marks = Search.Favourites(
            works: tenth(every.works.map(\.id)), people: tenth(every.people.map(\.name)),
            albums: tenth(every.albums.compactMap { $0.tracks.first?.albumId }))
        let tags = filters.choices(in: .conductors, conditions: [], pool: filters.pool(of: nil)).prefix(20).map(\.term)
        let favourite = Search.Condition(terms: [Search.Term.favourites] + tags)
        let unheard = Search.Condition(terms: [Search.Term.neverHeard] + tags)
        let cases: [(name: String, conditions: [Search.Condition], expectedRows: Int)] = [
            ("favourites", [Search.Condition(terms: [.favourites])], 557),
            ("never heard", [Search.Condition(terms: [.neverHeard])], 3854),
            ("both, each or a conductor", [favourite, unheard], 1620),
        ]
        let looked = Search(index: index).results(for: "s")
        // The app places the results off the main actor, with the search.
        let found = filters.placing(looked)
        Self.report("any", [("places, off the main actor", Self.time { _ = filters.placing(looked) })])
        for (name, conditions, expectedRows) in cases {
            var filtered = Search.Filtered()
            let narrow = Self.time { filtered = filters.narrow(found, by: conditions, favourites: marks) }
            var lines = Search.Lines()
            let draw = Self.time { lines = filtered.lines(in: index, listener: .init()) }
            var pool = Search.Pool()
            let rows = Self.time { pool = filters.pool(of: found, conditions: conditions, favourites: marks) }
            var choices: [Search.Choice] = []
            let sheet = Self.time { choices = filters.choices(in: .composers, conditions: conditions, pool: pool) }
            #expect(lines.total == expectedRows, "\(name)")
            #expect(filters.count(conditions, in: pool) == expectedRows, "\(name)")
            #expect(!choices.isEmpty, "\(name)")
            // Lines and places that the index keeps change no result.
            var plain = filters.narrow(looked, by: conditions, favourites: marks)
            plain.results.lineTemplates = nil
            #expect(lines == plain.lines(in: index, listener: .init()), "\(name)")
            for choice in choices.prefix(5) + choices.suffix(5) {
                let after = filters.narrow(
                    found, by: conditions + [Search.Condition(terms: [choice.term])], favourites: marks)
                #expect(choice.count == after.results.rowCount, "\(choice.term.name) after \(name)")
            }
            Self.report(
                name,
                [
                    ("narrow", narrow), ("lines", draw), ("sheet pool", rows), ("sheet terms", sheet),
                    ("tap, all four", narrow + draw + rows + sheet),
                ])
            for scope in Search.Scope.allCases where scope != .composers {
                let time = Self.time { _ = filters.choices(in: scope, conditions: conditions, pool: pool) }
                Self.report(name, [("sheet terms \(scope)", time)])
            }
            let typed = Self.time {
                _ = filters.choices(in: .composers, conditions: conditions, narrowing: "ba", pool: pool)
            }
            let either = Self.time {
                _ = filters.choices(in: .composers, conditions: conditions, joining: 0, pool: pool)
            }
            Self.report(name, [("sheet terms with a find text", typed), ("sheet terms or", either)])
            print("ITEM-FILTER-SPEED \(name): found=\(found.rowCount) rows=\(lines.total) songs=\(songs.count)")
        }
        let pages = WorkIndex(songs: Self.pageSongs())
        let pageFilters = SearchFilters(index: pages)
        for kind in [ListPageKind.composers, .performers, .albums, .recordings] {
            Self.timeTap(
                ListPageVisit(kind: kind, conditions: cases[1].conditions, sort: .az),
                named: "list page \(kind), never heard", index: pages, filters: pageFilters, listener: { .init() })
        }
    }

    /// The taps of a listener with person facts, stars and favourites, also in the sorts that read dates. Without a
    /// condition, Last heard puts the played recordings before the others.
    @Test @MainActor func timesTheListTapsOfAListenerOnALargeLibrary() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let listening = try await Listening(songs: Self.datedSongs(), root: root)
        let index = listening.library.index
        let filters = listening.library.searchFilters

        let added = Set(index.albums.compactMap(\.added))
        #expect(added.count == 4000)
        #expect(index.albums.count == 4000)
        let recordings = ListPage.recordings(in: index).map(\.recording)
        let played = recordings.filter(\.isHeard).compactMap(\.lastHeard)
        #expect(played.count > 1000)
        #expect(Set(played).count == played.count)
        let known = listening.listener(of: .composers).people.values.filter {
            $0.isFavourite && $0.years != nil && $0.measures?.pageViews != nil
        }
        #expect(!known.isEmpty)
        let albums = listening.listener(of: .albums).albums
        #expect(!albums.isEmpty)
        let starred = recordings.filter(listening.listener(of: .recordings).isFavouriteRecording)
        #expect(!starred.isEmpty)

        let raw = ListPage.recordings(in: index)
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        for onlyUnheard in [false, true] {
            let items = raw.filter { !onlyUnheard || !$0.recording.isHeard }
            var dates: [Date?] = []
            let lookup = Self.time {
                dates = items.map { item in
                    guard item.recording.isHeard else { return nil }
                    return item.recording.songs.compactMap { song in
                        song.played.flatMap { formatter.date(from: $0) }
                    }.max()
                }
            }
            // The index build reads each date once, and after a sync it holds the main actor.
            var built: [Date?] = []
            let build = Self.time {
                built = items.map { $0.recording.isHeard ? $0.recording.lastHeard : nil }
            }
            #expect(
                zip(built, dates).allSatisfy { actual, expected in
                    switch (actual, expected) {
                    case (let actual?, let expected?): abs(actual.timeIntervalSince(expected)) < 0.001
                    case (nil, nil): true
                    default: false
                    }
                })
            Self.report("kept recording order, never heard=\(onlyUnheard)", [("date lookup in the build", build)])
            var order: [Int] = []
            let compare = Self.time {
                order = items.indices.sorted {
                    if dates[$0] != dates[$1] { return (dates[$0] ?? .distantPast) > (dates[$1] ?? .distantPast) }
                    let title = items[$0].work.title.localizedStandardCompare(items[$1].work.title)
                    return title == .orderedSame
                        ? items[$0].recording.id < items[$1].recording.id : title == .orderedAscending
                }
            }
            let kept = index.listHeardRecordingOrder.map { index.listRecordings[$0] }
                .filter { !onlyUnheard || !$0.recording.isHeard }
            #expect(kept.map(\.recording.id) == order.map { items[$0].recording.id })
            Self.report(
                "legacy recording order, never heard=\(onlyUnheard)", [("date lookup", lookup), ("compare", compare)])
        }

        let unheard = [Search.Condition(terms: [.neverHeard])]
        let cases: [(kind: ListPageKind, sort: ListPageSort, conditions: [Search.Condition])] = [
            (.composers, .az, unheard), (.performers, .az, unheard), (.albums, .az, unheard),
            (.recordings, .az, unheard), (.albums, .newest, unheard), (.albums, .newest, []),
            (.recordings, .heard, unheard), (.recordings, .heard, []),
        ]
        for (kind, sort, conditions) in cases {
            let visit = ListPageVisit(kind: kind, conditions: conditions, sort: sort)
            // A visit takes another sort when the page does not offer this one.
            #expect(visit.sort == sort)
            let filter = conditions.isEmpty ? "no filter" : "never heard"
            Self.timeTap(
                visit, named: "listener's list page \(kind) by \(sort), \(filter)", index: index, filters: filters,
                listener: { listening.listener(of: kind) })
        }
        let favourites = Self.time { _ = listening.listener(of: .favourites) }
        Self.report("listener's list page favourites", [("listener", favourites)])
        let heardRecording = try #require(index.listRecordings.first { $0.recording.isHeard })
        var song = try #require(heardRecording.recording.songs.first)
        song.playCount = (song.playCount ?? 0) + 1
        song.played = "2027-01-02T12:00:00Z"
        let library = listening.library
        library.projectedPlays = { _ in [song] }
        let singlePlay = Self.milliseconds(ContinuousClock().measure { library.localPlay(song.id) })
        let first = try #require(library.index.listHeardRecordingOrder.first)
        #expect(library.index.listRecordings[first].recording.id == heardRecording.recording.id)
        Self.report("single local play", [("update index and filters", singlePlay)])
    }

    /// Each album has its own added date, and each heard album its own play date. Neither follows the order of the
    /// albums. The times have the form of the server, with nanoseconds.
    static func datedSongs() -> [Song] {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        func stamp(_ seconds: Int) -> String {
            start.addingTimeInterval(Double(seconds)).formatted(.iso8601).replacing("Z", with: ".123456789Z")
        }
        var songs = pageSongs()
        for position in songs.indices {
            let album = position / 8
            // 1237 and 4000 share no factor, so no two albums get the same place.
            let place = album * 1237 % 4000
            songs[position].genres = [.init(name: "Classical")]
            songs[position].created = stamp(place * 60)
            if songs[position].playCount != nil { songs[position].played = stamp(place * 3600 + position % 8 * 240) }
            if album % 10 == 0 { songs[position].starred = stamp(place * 60) }
        }
        return songs
    }
}

/// The stores of a signed-in listener. Every tenth person, album and work is a favourite, and each person has facts.
@MainActor
private struct Listening {
    let library: Library
    let order: RecordingOrder
    let facts: PersonFactsStore

    init(songs: [Song], root: URL) async throws {
        let credentials = ServerCredentials(
            url: URL(string: "https://music.example.org")!, username: "listener", password: "fixture")
        let cache = root.appending(path: "library.json")
        try LibraryCache(server: credentials.url, username: credentials.username, syncedAt: .now, songs: songs)
            .write(to: cache)
        let library = Library(cacheURL: cache, defaults: try #require(UserDefaults(suiteName: UUID().uuidString)))
        await library.load(for: credentials)
        // The library builds more off the main actor after a load. Work on another core would change the times.
        var waits = 0
        while !library.hasSearchFilters, waits < 3000 {
            waits += 1
            try await Task.sleep(for: .milliseconds(20))
        }
        try #require(library.hasSearchFilters)
        _ = await library.results(for: "symphony")
        await library.filterSettled()

        func tenth<Value>(_ values: [Value]) -> [Value] {
            values.enumerated().filter { $0.offset % 10 == 0 }.map(\.element)
        }
        let index = library.index
        let composers = index.composers.map(\.name)
        let performers = index.performers.map(\.name)
        var marks = DeviceStore.Data()
        marks.favouriteWorks = Set(tenth(index.composers.flatMap(\.works).map(\.id)))
        marks.favouriteAlbums = Set(tenth(index.albums.compactMap { $0.tracks.first?.albumId }))
        marks.favouriteArtists = Set(tenth(composers) + tenth(performers)).map { Song.Artist(id: $0, name: $0) }
        let file = ListenerFile(store: nil)
        try file.save(marks)

        var cached = PersonFactsStore.Cache()
        for (number, name) in Set(composers + performers).enumerated() {
            let item = "Q\(number + 1)"
            cached.people[item] = PersonFacts(
                qid: item, name: name, description: "musician", born: 1700 + number % 200, died: 1760 + number % 200,
                bio: "\(name) was a musician.", sitelinkCount: 1 + number % 90, pageViews: 100 + number * 7)
            cached.composers[name] = .person(item)
            cached.performers[name] = .person(item)
        }
        let saved = root.appending(path: "person-facts.json")
        try JSONFile.write(cached, to: saved)
        self.library = library
        order = RecordingOrder(library: library, file: file)
        facts = PersonFactsStore(cacheURL: saved)
    }

    /// The same calls as `ListPageView.listener`, which a test cannot reach. Change both together.
    func listener(of kind: ListPageKind) -> ListPage.Listener {
        switch kind {
        case .albums: return ListPage.Listener(albums: Set(order.favouriteAlbums.map(\.id)))
        case .genres, .roles: return ListPage.Listener()
        case .recordings:
            let starred = library.starredSongs
            return ListPage.Listener(isFavouriteRecording: { $0.isFavourite(starred: starred) })
        case .favourites:
            let starred = library.starredSongs
            return ListPage.Listener(
                people: people(.composer), albums: Set(order.favouriteAlbums.map(\.id)),
                isFavouriteRecording: { $0.isFavourite(starred: starred) }, performers: people(.performer),
                works: Set(order.favouriteWorks.map(\.id)))
        case .composers: return ListPage.Listener(people: people(.composer))
        case .performers: return ListPage.Listener(people: people(.performer))
        }
    }

    private func people(_ kind: Person.Kind) -> [String: ListPage.Listener.Person] {
        let index = library.index
        let everyone = kind == .performer ? ListPage.performers(in: index) : ListPage.composers(in: index)
        return Dictionary(
            everyone.map {
                let found = facts.facts(of: Person(kind: kind, tag: $0.name))
                return (
                    $0.name,
                    ListPage.Listener.Person(
                        years: found?.years, isFavourite: order.isFavourite(person: $0.name),
                        measures: .init(sitelinks: found?.sitelinkCount, pageViews: found?.pageViews))
                )
            }, uniquingKeysWith: { first, _ in first })
    }
}
