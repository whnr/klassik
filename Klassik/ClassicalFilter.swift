import Foundation

/// The conditions that decide which albums are classical. A track passes when every condition holds one of its terms
/// for the track. A filter without a condition passes nothing.
struct ClassicalFilter: Equatable, Sendable {
    struct Term: ConditionTerm {
        /// The raw values are stored on the device and in backups, so they never change.
        enum Kind: String, Codable, Sendable {
            case genre, genreContains, genreDoesNotContain, hasWork, hasMovement, hasComposer

            var takesName: Bool {
                switch self {
                case .genre, .genreContains, .genreDoesNotContain: true
                case .hasWork, .hasMovement, .hasComposer: false
                }
            }
        }

        let kind: Kind
        /// The genre or the text to find in a genre. Empty for a term about another tag.
        let name: String
        /// What makes two terms equal, and what a genre must hold.
        let key: String

        init(kind: Kind, name: String = "") {
            self.kind = kind
            self.name = kind.takesName ? name.trimmingCharacters(in: .whitespacesAndNewlines) : ""
            key = ClassicalFilter.folded(self.name)
        }

        static func genre(_ name: String) -> Term { Term(kind: .genre, name: name) }
        static func genreContains(_ text: String) -> Term { Term(kind: .genreContains, name: text) }
        static func genreDoesNotContain(_ text: String) -> Term { Term(kind: .genreDoesNotContain, name: text) }
        static let hasWork = Term(kind: .hasWork)
        static let hasMovement = Term(kind: .hasMovement)
        static let hasComposer = Term(kind: .hasComposer)

        static func == (lhs: Term, rhs: Term) -> Bool { lhs.kind == rhs.kind && lhs.key == rhs.key }

        func hash(into hasher: inout Hasher) {
            hasher.combine(kind)
            hasher.combine(key)
        }

        var label: String {
            switch kind {
            case .genre: name
            case .genreContains: L("contains \(name)")
            case .genreDoesNotContain: L("does not contain \(name)")
            case .hasWork: L("has a work")
            case .hasMovement: L("has a movement")
            case .hasComposer: L("has a composer")
            }
        }

        /// A term with an empty text matches no track, so that it does not let the whole library in.
        func matches(_ tags: Tags) -> Bool {
            switch kind {
            case .genre: !key.isEmpty && tags.genres.contains(key)
            case .genreContains: !key.isEmpty && tags.genres.contains { $0.contains(key) }
            case .genreDoesNotContain: !key.isEmpty && !tags.genres.contains { $0.contains(key) }
            case .hasWork: tags.hasWork
            case .hasMovement: tags.hasMovement
            case .hasComposer: tags.hasComposer
            }
        }
    }

    /// The tags of a track that a term asks for.
    struct Tags: Hashable, Sendable {
        /// Folded, each once.
        let genres: [String]
        let hasWork: Bool
        let hasMovement: Bool
        let hasComposer: Bool

        init(of song: Song, folding: inout GenreFolding) {
            genres = folding.genres(of: song)
            hasWork = song.works?.isEmpty == false
            hasMovement = song.movements?.isEmpty == false
            hasComposer =
                song.displayComposer?.isEmpty == false
                || song.contributors?.contains { $0.typedRole == .composer } == true
        }
    }

    /// A library has few genres and many tracks, so each genre is folded once.
    struct GenreFolding {
        private var known: [String: String] = [:]

        mutating func genres(of song: Song) -> [String] {
            var own: [String] = []
            for genre in song.allGenres {
                let folded = known[genre] ?? ClassicalFilter.folded(genre)
                known[genre] = folded
                if !own.contains(folded) { own.append(folded) }
            }
            return own
        }
    }

    var conditions: [Condition<Term>]

    init(_ conditions: [[Term]]) {
        self.conditions = conditions.map { Condition(terms: $0) }
    }

    /// "Genre contains Classical", or Klassik when the library has such a genre, "and has a work". Work tags alone
    /// also occur outside classical music.
    static func standard(for songs: [Song]) -> ClassicalFilter {
        let klassik = Term.genreContains("Klassik")
        var seen = Set<String>()
        let hasKlassik = songs.contains { song in
            song.allGenres.contains { seen.insert($0).inserted && folded($0).contains(klassik.key) }
        }
        let classical = Term.genreContains("Classical")
        return ClassicalFilter([hasKlassik ? [classical, klassik] : [classical], [.hasWork]])
    }

    /// Text ignores case, diacritics and the spaces around it.
    static func folded(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    func matches(_ song: Song) -> Bool {
        var folding = GenreFolding()
        return matches(Tags(of: song, folding: &folding))
    }

    func matches(_ tags: Tags) -> Bool {
        !conditions.isEmpty && conditions.allSatisfy { $0.matches(tags) }
    }

    /// An album counts when more than half of its tracks match.
    static func counts(_ matching: Int, of tracks: Int) -> Bool { matching * 2 > tracks }

    /// The classical tracks: every track of each album that counts.
    func classical(_ songs: [Song]) -> [Song] {
        var folding = GenreFolding()
        var albums: [String: (matching: Int, all: Int)] = [:]
        for song in songs {
            albums[song.albumKey, default: (0, 0)].all += 1
            if matches(Tags(of: song, folding: &folding)) { albums[song.albumKey, default: (0, 0)].matching += 1 }
        }
        return songs.filter { song in
            albums[song.albumKey].map { Self.counts($0.matching, of: $0.all) } ?? false
        }
    }
}

extension Condition<ClassicalFilter.Term> {
    func matches(_ tags: ClassicalFilter.Tags) -> Bool { terms.contains { $0.matches(tags) } }
}

extension ClassicalFilter {
    /// What a filter lets through, as the pages of the Library count it.
    struct Totals: Equatable, Sendable {
        var composers = 0
        var works = 0
        var albums = 0

        init() {}

        init(of songs: [Song]) {
            var composers = Set<String>()
            var works = Set<String>()
            var albums = Set<String>()
            for song in songs {
                albums.insert(song.albumKey)
                let composer = song.composerName
                guard composer != Song.unknownComposer else { continue }
                composers.insert(composer)
                if song.works?.first != nil { works.insert(WorkIndex.workKey(song)) }
            }
            self.composers = composers.count
            self.works = works.count
            self.albums = albums.count
        }
    }

    /// The kinds of terms that the page lists, one kind at a time.
    enum Scope: CaseIterable, Sendable {
        case genres, tags

        var title: String {
            switch self {
            case .genres: L("Genres")
            case .tags: L("Tags")
            }
        }

        /// The prompt of the field that narrows the terms of this kind.
        var findPrompt: String {
            switch self {
            case .genres: L("Find in genres")
            case .tags: L("Find in tags")
            }
        }
    }

    /// The genres of the songs, A to Z. Tags that differ only in case, diacritics or the spaces around them are one
    /// genre, spelled as most songs spell it.
    static func genres(of songs: [Song]) -> [String] {
        var counts: [String: Int] = [:]
        for genre in songs.lazy.flatMap(\.allGenres) { counts[genre, default: 0] += 1 }
        let spellings = Dictionary(grouping: counts) { folded($0.key) }
        return spellings.values
            .compactMap { Spelling.mostCommon(Dictionary(uniqueKeysWithValues: $0.map { ($0.key, $0.value) })) }
            .filter { !$0.isEmpty }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }
}

/// The form on the device and in a backup: each condition lists its terms under `anyOf`, as the conditions of a search
/// do in a backup. The rules of older versions have another form and do not decode, so they give the default filter.
extension ClassicalFilter: Codable {
    private enum CodingKeys: String, CodingKey { case conditions }

    private struct StoredCondition: Codable {
        var anyOf: [StoredTerm]
    }

    private struct StoredTerm: Codable {
        var kind: Term.Kind
        var name: String?
    }

    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let stored = try values.decode([StoredCondition].self, forKey: .conditions)
        self.init(
            try stored.map { condition in
                try condition.anyOf.map { term in
                    guard !term.kind.takesName || term.name != nil else {
                        throw DecodingError.dataCorruptedError(
                            forKey: .conditions, in: values, debugDescription: "A genre term has no name")
                    }
                    return Term(kind: term.kind, name: term.name ?? "")
                }
            })
    }

    func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        let stored = conditions.map { condition in
            StoredCondition(
                anyOf: condition.terms.map { StoredTerm(kind: $0.kind, name: $0.kind.takesName ? $0.name : nil) })
        }
        try values.encode(stored, forKey: .conditions)
    }
}

extension Song {
    /// Groups tracks into albums. A track without an album is an album of its own.
    var albumKey: String { albumId ?? album ?? id }

    /// The server sends the first genre twice: as `genre` and in `genres`.
    var allGenres: [String] {
        var seen = Set<String>()
        return ((genres ?? []).map(\.name) + [genre].compactMap(\.self)).filter { seen.insert($0).inserted }
    }
}
