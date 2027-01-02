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

    /// What one key costs on the main actor: a broad text with Favourites, Never heard and a joined tag. A third of
    /// the albums is heard, every tenth item is a favourite, and most composers also conduct.
    @Test func timesTheItemTermsOnALargeLibrary() {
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
        func report(_ name: String, _ parts: [(String, Double)]) {
            for (part, time) in parts {
                print("ITEM-FILTER-SPEED \(name): \(part) ms=\(String(format: "%.1f", time))")
            }
        }
        let looked = Search(index: index).results(for: "s")
        // The app places the results off the main actor, with the search.
        let found = filters.placing(looked)
        report("any", [("places, off the main actor", Self.time { _ = filters.placing(looked) })])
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
            report(
                name,
                [
                    ("narrow", narrow), ("lines", draw), ("sheet pool", rows), ("sheet terms", sheet),
                    ("tap, all four", narrow + draw + rows + sheet),
                ])
            for scope in Search.Scope.allCases where scope != .composers {
                let time = Self.time { _ = filters.choices(in: scope, conditions: conditions, pool: pool) }
                report(name, [("sheet terms \(scope)", time)])
            }
            let typed = Self.time {
                _ = filters.choices(in: .composers, conditions: conditions, narrowing: "ba", pool: pool)
            }
            let either = Self.time {
                _ = filters.choices(in: .composers, conditions: conditions, joining: 0, pool: pool)
            }
            report(name, [("sheet terms with a find text", typed), ("sheet terms or", either)])
            print("ITEM-FILTER-SPEED \(name): found=\(found.rowCount) rows=\(lines.total) songs=\(songs.count)")
        }
        // The sheet builds a table of the rows that find keeps, before conditions.
        for kind in [ListPageKind.composers, .performers, .albums, .recordings] {
            let visit = ListPageVisit(kind: kind, conditions: cases[1].conditions, sort: .az)
            var page = ListPage(index: index, listener: .init(), visit: visit, date: .now, searchFilters: filters)
            let clock = ContinuousClock()
            var parts: [ListPage.TimingPart: [Double]] = [:]
            let draw = Self.time {
                var start = clock.now
                page = ListPage(
                    index: index, listener: .init(), visit: visit, date: .now, searchFilters: filters,
                    timing: { part in
                        let end = clock.now
                        parts[part, default: []].append(Self.milliseconds(start.duration(to: end)))
                        start = end
                    })
            }
            var pool = Search.Pool()
            let rows = Self.time {
                pool = filters.pool(rows: page.findRows, people: page.findPeople, states: page.findStates)
            }
            let sheet = Self.time {
                _ = filters.choices(in: .composers, conditions: visit.conditions, pool: pool)
            }
            #expect(filters.count(visit.conditions, in: pool) == page.count, "\(kind)")
            let name = "list page \(kind), never heard"
            report(name, [("page", draw), ("sheet pool", rows), ("sheet terms", sheet)])
            for part in ListPage.TimingPart.allCases {
                let samples = parts[part, default: []].sorted()
                if !samples.isEmpty { report(name, [("page \(part.rawValue)", samples[samples.count / 2])]) }
            }
            report(name, [("tap, all parts", draw + rows + sheet)])
        }
    }
}
