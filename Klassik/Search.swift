import Foundation
import Observation

/// The search of the Search tab over the work index. It finds works, people and albums by word
/// starts, with case and diacritics folded. It knows no catalogue prefixes and no aliases: "op67" does
/// not find "Op. 67", and "K. 626" does not find "KV 626".
struct Search: Sendable {
    /// A composer or performer, with one count for each role, the biggest first.
    struct Person: Identifiable, Sendable, Equatable {
        struct Role: Sendable, Equatable {
            /// "composer", or a role label as tagged, such as "conductor" or "violin".
            var label: String
            var count: Int
            /// True for the composer role, which counts works. Every other role counts recordings.
            var countsWorks: Bool
        }

        var name: String
        var roles: [Role]
        /// The recordings that name the person in any role. People who are in more of the library come first.
        var recordings: Int
        var id: String { name }

        /// True when the index holds works of the person, so the row opens the composer page.
        var composes: Bool { roles.contains(where: \.countsWorks) }
    }

    /// The reason a text found a result. The search prepares the localized line off the main actor.
    struct MatchNote: Equatable, Sendable {
        let tag: String
        let text: String

        static func track(_ tag: String) -> MatchNote { MatchNote(tag: tag, text: L("Track: \(tag)")) }
        static func nickname(_ tag: String) -> MatchNote { MatchNote(tag: tag, text: L("Nickname: \(tag)")) }
    }

    /// The results of the text, by kind: composers, works, albums, then performers. A recording shows
    /// only inside its work.
    struct Results: Sendable {
        var works: [WorkIndex.Work] = []
        var people: [Person] = []
        var albums: [WorkIndex.Album] = []
        /// The track title that found a work or an album whose own words do not match, by the ID of the result.
        /// The row shows it, so the listener sees why the result is there.
        var workTracks: [String: MatchNote] = [:]
        var albumTracks: [String: MatchNote] = [:]
        /// The nickname that found a work whose title, composer and set do not match, by work ID.
        var workNicknames: [String: MatchNote] = [:]
        /// The fixed lines of the index that gave these results, also while a new index is building.
        var lineTemplates: LineTemplates? = nil
        /// The rows of these results in the filter index. Nil makes the index look them up.
        var places: Places? = nil

        var composers: [Person] { people.filter(\.composes) }
        var performers: [Person] { people.filter { !$0.composes } }

        var isEmpty: Bool { works.isEmpty && people.isEmpty && albums.isEmpty }

        /// The rows of the page: composers, works, albums and performers. The filter sheet counts these.
        var rowCount: Int { works.count + people.count + albums.count }

        /// The work and the album of a result row.
        func work(_ id: String) -> WorkIndex.Work? {
            lineTemplates?.workItems[id] ?? works.first { $0.id == id }
        }

        func album(_ id: String) -> WorkIndex.Album? {
            lineTemplates?.albumItems[id] ?? albums.first { $0.id == id }
        }
    }

    private struct Entry<Item: Sendable>: Sendable {
        var item: Item
        var words: [String]
    }

    /// A track title with its words.
    private struct Track: Sendable {
        var title: String
        var words: [String]
    }

    /// A work or an album with its own words and the titles of the tracks that it answers for.
    private struct Tracked<Item: Sendable>: Sendable {
        var item: Item
        var words: [String]
        var tracks: [Track]
        /// The words of every track, for a fast test before the search for the one track that matches.
        var trackWords: [String]

        init(item: Item, words: [String], titles: [String]) {
            self.item = item
            self.words = words
            var seen = Set<String>()
            tracks = titles.filter { seen.insert($0).inserted }.map { Track(title: $0, words: Search.words(of: $0)) }
            var all = Set(words)
            trackWords = tracks.flatMap(\.words).filter { all.insert($0).inserted }
        }

        /// Nil when the tokens do not match. Else the track title that the match needs, or "" for a match on the
        /// own words.
        func match(_ tokens: [String]) -> String? {
            if Search.matches(tokens, words) { return "" }
            guard Search.matches(tokens, words, trackWords) else { return nil }
            return tracks.first { Search.matches(tokens, words, $0.words) }?.title
        }
    }

    private struct WorkEntry: Sendable {
        var tracked: Tracked<WorkIndex.Work>
        /// The words of the title and the nicknames: a nickname names the work as its title does.
        var titleWords: [String]
        var title: String
        /// The words of the title, composer and set without the nicknames.
        var plainWords: [String]
        var nicknames: [(name: String, words: [String])]

        /// The nickname that the match needs, or nil when the plain words match.
        func nickname(for tokens: [String]) -> String? {
            guard !Search.matches(tokens, plainWords) else { return nil }
            if let whole = nicknames.first(where: { Search.matches(tokens, plainWords, $0.words) }) {
                return whole.name
            }
            // The words split over two nicknames: name the first that any word starts.
            return nicknames.first { nick in
                tokens.contains { token in nick.words.contains { $0.hasPrefix(token) } }
            }?.name
        }
    }

    private let works: [WorkEntry]
    private let people: [Entry<Person>]
    private let albums: [Tracked<WorkIndex.Album>]
    private let lineTemplates: LineTemplates

    init(index: WorkIndex) {
        // An untagged work stands for an album. The Albums section holds it.
        let tagged = index.composers.flatMap(\.works).filter(\.isTagged)
        lineTemplates = LineTemplates(works: tagged, index: index)
        works = tagged.map { work in
            let composer = work.composer == Song.unknownComposer ? "" : work.composer
            // A track title can name the work where the WORK tag does not, such as "Für Elise" for WoO 59.
            // A nickname names the work as its title does, so it joins the own words.
            let names = ([work.title] + work.nicknames).joined(separator: " ")
            let plain = [work.title, composer, work.grouping ?? ""].joined(separator: " ")
            return WorkEntry(
                tracked: Tracked(
                    item: work,
                    words: Self.words(of: [names, composer, work.grouping ?? ""].joined(separator: " ")),
                    titles: work.recordings.flatMap(\.songs).map(\.title)),
                titleWords: Self.words(of: names), title: Self.fold(work.title), plainWords: Self.words(of: plain),
                nicknames: work.nicknames.map { ($0, Self.words(of: $0)) })
        }

        people = Self.people(in: index).map { Entry(item: $0, words: Self.words(of: $0.name)) }

        // A track without a composer has no work route, so its title finds the album too.
        albums = index.albums.map { album in
            Tracked(
                item: album, words: Self.words(of: [album.title, Self.artist(of: album) ?? ""].joined(separator: " ")),
                titles: album.tracks.filter {
                    $0.works?.first == nil || $0.composerName == Song.unknownComposer
                }.map(\.title))
        }
    }

    /// Every composer and performer of the index, people who are in more of the library first. Conditions without a
    /// text start from all of them.
    static func people(in index: WorkIndex) -> [Person] {
        let composers = index.composers
        // The composer role sorts before every role kind when two counts are equal.
        var roles: [String: [String: (count: Int, order: Int)]] = [:]
        var recordings: [String: Set<String>] = [:]
        for composer in composers {
            roles[composer.name, default: [:]]["composer"] = (composer.works.count, -1)
            recordings[composer.name, default: []].formUnion(composer.works.flatMap(\.recordings).map(\.id))
        }
        for work in index.composers.flatMap(\.works) + index.albumOnlyWorks {
            for recording in work.recordings {
                for line in recording.principalNames {
                    for name in line.names {
                        roles[name, default: [:]][line.label, default: (0, line.kind.rawValue)].count += 1
                        recordings[name, default: []].insert(recording.id)
                    }
                }
            }
        }
        return roles.map { name, roles in
            let ordered = roles.sorted {
                ($1.value.count, $0.value.order, $0.key) < ($0.value.count, $1.value.order, $1.key)
            }
            return Person(
                name: name,
                roles: ordered.map {
                    Person.Role(label: $0.key, count: $0.value.count, countsWorks: $0.value.order < 0)
                },
                recordings: recordings[name]?.count ?? 0)
        }
        .sorted {
            $0.recordings != $1.recordings
                ? $0.recordings > $1.recordings
                : $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }

    /// The results for a text. An empty text finds nothing; the page then shows its hint.
    func results(for text: String) -> Results {
        let tokens = Self.words(of: text, unique: false)
        guard !tokens.isEmpty else { return Results() }
        // A title that starts with the text comes first, then a title that holds every word, then a match on the
        // composer or the set, then a match that needs a track title.
        var results = Results(lineTemplates: lineTemplates)
        var ranked: [(work: WorkIndex.Work, rank: Int)] = []
        for entry in works {
            guard let track = entry.tracked.match(tokens) else { continue }
            let work = entry.tracked.item
            if track.isEmpty {
                ranked.append((work, Self.rank(of: entry, for: tokens)))
                if let nickname = entry.nickname(for: tokens) { results.workNicknames[work.id] = .nickname(nickname) }
            } else {
                ranked.append((work, 3))
                results.workTracks[work.id] = .track(track)
            }
        }
        results.works = ranked.sorted { lhs, rhs in
            lhs.rank != rhs.rank
                ? lhs.rank < rhs.rank
                : lhs.work.title.localizedStandardCompare(rhs.work.title) == .orderedAscending
        }
        .map(\.work)
        results.people = people.filter { Self.matches(tokens, $0.words) }.map(\.item)
        for entry in albums {
            guard let track = entry.match(tokens) else { continue }
            results.albums.append(entry.item)
            if !track.isEmpty { results.albumTracks[entry.item.id] = .track(track) }
        }
        return results
    }

    private static func rank(of entry: WorkEntry, for tokens: [String]) -> Int {
        if entry.title.hasPrefix(tokens[0]) { return 0 }
        return matches(tokens, entry.titleWords) ? 1 : 2
    }

    /// The name under the album title: the album artist, else the track artist.
    static func artist(of album: WorkIndex.Album) -> String? {
        let first = album.tracks.first
        return [first?.displayAlbumArtist, first?.artist].lazy.compactMap { $0 }.first { !$0.isEmpty }
    }

    /// Lower case without diacritics. Letters that do not decompose fold by hand, so "Dvořák" meets "dvorak" and
    /// "Søren" meets "soren".
    static func fold(_ text: String) -> String {
        var folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).lowercased()
        for (letter, plain) in [("ø", "o"), ("ł", "l"), ("đ", "d"), ("ß", "ss"), ("æ", "ae"), ("œ", "oe")] {
            folded = folded.replacingOccurrences(of: letter, with: plain)
        }
        return folded
    }

    /// The folded words of a text. Every character that is not a letter or a digit splits two words.
    static func words(of text: String, unique: Bool = true) -> [String] {
        let words = fold(text).split { !$0.isLetter && !$0.isNumber }.map(String.init)
        guard unique else { return words }
        var seen = Set<String>()
        return words.filter { seen.insert($0).inserted }
    }

    /// True when each token starts a word.
    static func matches(_ tokens: [String], _ words: [String]) -> Bool {
        tokens.allSatisfy { token in words.contains { $0.hasPrefix(token) } }
    }

    /// True when each token starts a word of either list.
    static func matches(_ tokens: [String], _ words: [String], _ more: [String]) -> Bool {
        tokens.allSatisfy { token in words.contains { $0.hasPrefix(token) } || more.contains { $0.hasPrefix(token) } }
    }
}

extension Search {
    /// The fixed facts of the lines. A new filter only changes which lines show and their marks.
    struct LineTemplates: Sendable {
        let works: [String: PageLine]
        let albums: [String: PageLine]
        /// By name, without what the listener data adds.
        let composers: [String: PageLine]
        let performers: [String: PageLine]
        /// The works and albums of the lines, for the actions of their rows.
        fileprivate let workItems: [String: WorkIndex.Work]
        fileprivate let albumItems: [String: WorkIndex.Album]

        init(works: [WorkIndex.Work], index: WorkIndex) {
            self.works = Dictionary(works.map { ($0.id, PageLine.work($0)) }, uniquingKeysWith: { first, _ in first })
            albums = Dictionary(
                index.albums.map { ($0.id, PageLine.album($0)) }, uniquingKeysWith: { first, _ in first })
            composers = Dictionary(
                index.composers.map { ($0.name, PageLine.composer($0)) }, uniquingKeysWith: { first, _ in first })
            performers = Dictionary(
                index.performers.map { ($0.name, PageLine.performer($0)) }, uniquingKeysWith: { first, _ in first })
            workItems = Dictionary(works.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            albumItems = Dictionary(index.albums.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        }
    }

    /// The page lines of each section, in Search's order. Each line is the line of its list page.
    struct Lines: Equatable {
        var composers: [PageLine] = []
        var works: [PageLine] = []
        var albums: [PageLine] = []
        var performers: [PageLine] = []

        /// The rows of the page. The filter sheet counts these.
        var total: Int { composers.count + works.count + albums.count + performers.count }

        /// The sections with results, in Search's order, as the sentence names them. A section of one reads singular.
        var sectionCounts: [SectionCount] {
            [
                (composers.count, L("\(composers.count) Composers"), "Composers"),
                (works.count, L("\(works.count) Works"), "Works"),
                (albums.count, L("\(albums.count) Albums"), "Albums"),
                (performers.count, L("\(performers.count) Performers"), "Performers"),
            ].filter { $0.0 > 0 }.map { SectionCount(label: $0.1, key: $0.2) }
        }

        /// The counts that the sentence links. It names no section when only one has results.
        var linkedCounts: [SectionCount] { sectionCounts.count > 1 ? sectionCounts : [] }

        var sectionRows: [SectionRows] {
            [
                SectionRows(key: "Composers", count: composers.count),
                SectionRows(key: "Works", count: works.count),
                SectionRows(key: "Albums", count: albums.count),
                SectionRows(key: "Performers", count: performers.count),
            ]
        }

        /// "13 results: 9 Works, 4 Albums". One section names none.
        var sentence: String { L("\(total) results") + SectionSentence.list(sectionCounts) }
    }
}

extension Search.Filtered {
    /// Draws every result with the shared builders, so a person or an album reads as on its list page. A work line
    /// counts the recordings that pass the conditions, and a result that a track title or a nickname found says so.
    func lines(
        in index: WorkIndex, listener: ListPage.Listener, isFavourite: (WorkIndex.Work) -> Bool = { _ in false }
    ) -> Search.Lines {
        let templates = results.lineTemplates
        return Search.Lines(
            composers: results.composers.compactMap { person in
                let line =
                    templates?.composers[person.name]
                    ?? index.composer(named: person.name).map { PageLine.composer($0) }
                return line?.adding(listener.people[person.name])
            },
            works: results.works.map { work in
                var line = templates?.works[work.id] ?? PageLine.work(work)
                line.isFavourite = isFavourite(work)
                if let count = matching[work.id] { line.count = .matching(count, of: work.recordings.count) }
                line.note = (results.workNicknames[work.id] ?? results.workTracks[work.id])?.text
                return line
            },
            albums: results.albums.map { album in
                var line = templates?.albums[album.id] ?? PageLine.album(album)
                line.isFavourite = listener.albums.contains(album.id)
                line.note = results.albumTracks[album.id]?.text
                return line
            },
            performers: results.performers.compactMap { person in
                let line =
                    templates?.performers[person.name]
                    ?? index.performer(named: person.name).map { PageLine.performer($0) }
                return line?.adding(listener.people[person.name])
            })
    }
}

/// The results that the Search page shows while the text changes. Each text searches off the main actor, so a
/// keystroke never waits for a search. The results of an older text never replace those of a newer one, and a text
/// that was searched before over the same index shows its results at once.
@MainActor @Observable
final class LiveSearch {
    /// The text that `results` belong to.
    private(set) var text = ""
    private(set) var results = Search.Results()
    /// The newest text asked for.
    @ObservationIgnored private var latest = ""
    @ObservationIgnored private var version: Int?
    @ObservationIgnored private var cache: [String: Search.Results] = [:]
    private static let cacheLimit = 64

    /// True when `results` belong to this text, so an empty result means no match and not a search that runs.
    func isShowing(_ text: String) -> Bool { self.text == text }

    /// Shows the results for a text over the index of a version. `find` runs the search.
    func show(_ text: String, version: Int, find: @MainActor (String) async -> Search.Results) async {
        latest = text
        if version != self.version {
            self.version = version
            cache = [:]
        }
        if Search.words(of: text, unique: false).isEmpty { return apply(Search.Results(), for: text) }
        if let cached = cache[text] { return apply(cached, for: text) }
        guard !Task.isCancelled else { return }
        let found = await find(text)
        guard version == self.version else { return }
        if cache.count >= Self.cacheLimit { cache = [:] }
        cache[text] = found
        guard text == latest else { return }
        apply(found, for: text)
    }

    private func apply(_ results: Search.Results, for text: String) {
        self.text = text
        self.results = results
    }
}
