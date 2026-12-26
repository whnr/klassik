import Foundation

/// The tags that the tagging guide names. The movement number and the total stand together, because a recording is
/// complete only when both say so.
enum GuideTag: CaseIterable, Hashable, Sendable {
    case composer, work, genre, movementName, movementNumber
}

/// How many albums of a server library have each tag of the tagging guide. An album has a tag when every track has it.
///
/// Genre counts all albums, and the other tags count the albums that pass the genre conditions. A tag that decides
/// which albums count would always be near all.
struct TaggingGuide: Sendable {
    struct Count: Equatable, Sendable {
        let tagged: Int
        let total: Int
        var lacking: Int { total - tagged }
    }

    /// The page in the repository that this guide shortens.
    static let fullGuide = URL(string: "https://github.com/whnr/klassik/blob/main/docs/tagging.md")!

    /// The tracks of one server album, and whether it has each tag that counts it. The classical filter counts server
    /// albums too, so a release that the server holds as two albums is two here.
    private struct Album {
        let tracks: [Song]
        let has: [GuideTag: Bool]
    }

    private let albums: [Album]

    init(songs: [Song], filter: ClassicalFilter) {
        let conditions = filter.genreConditions
        let passing = conditions.map { Set($0.classical(songs).lazy.map(\.albumKey)) }
        var folding = ClassicalFilter.GenreFolding()
        albums = Dictionary(grouping: songs, by: \.albumKey).map { key, tracks in
            let tags = tracks.map { ClassicalFilter.Tags(of: $0, folding: &folding) }
            var has = [GuideTag.genre: tags.allSatisfy { !$0.genres.allSatisfy(\.isEmpty) }]
            if passing?.contains(key) ?? true {
                has[.composer] = tags.allSatisfy(\.hasComposer)
                has[.work] = tags.allSatisfy(\.hasWork)
                let movements = Self.tracksInSplitWorks(tracks).map { $0.movements?.first }
                if !movements.isEmpty {
                    has[.movementName] = movements.allSatisfy { $0?.name.isEmpty == false }
                    has[.movementNumber] = movements.allSatisfy { ($0?.number ?? 0) > 0 && ($0?.count ?? 0) > 0 }
                }
            }
            return Album(tracks: tracks, has: has)
        }
    }

    /// Nil for a library without an album. The guide then looks as before sign-in.
    var counts: [GuideTag: Count]? {
        guard !albums.isEmpty else { return nil }
        let counts = GuideTag.allCases.map { tag in
            let answers = albums.compactMap { $0.has[tag] }
            return (tag, Count(tagged: answers.count(where: { $0 }), total: answers.count))
        }
        return Dictionary(uniqueKeysWithValues: counts)
    }

    /// The albums that the count of a tag lacks, by title.
    func albums(without tag: GuideTag) -> [WorkIndex.Album] {
        albums.filter { $0.has[tag] == false }
            .compactMap { WorkIndex.Album(tracks: $0.tracks) }
            .sorted {
                let order = $0.title.localizedStandardCompare($1.title)
                return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
            }
    }

    /// The tracks whose work has another track on the album. A work in a single track needs no movement tags.
    private static func tracksInSplitWorks(_ tracks: [Song]) -> [Song] {
        let tagged = tracks.filter { $0.works?.first != nil }
        return Dictionary(grouping: tagged, by: WorkIndex.workKey).values.filter { $0.count > 1 }.flatMap(\.self)
    }
}

extension ClassicalFilter {
    /// The filter with only its genre conditions, or nil when it has none. A condition that joins a genre with another
    /// tag by "or" is none: it would let that tag decide which albums count.
    fileprivate var genreConditions: ClassicalFilter? {
        // Only a genre term takes a name.
        let genres = conditions.map(\.terms).filter { $0.allSatisfy(\.kind.takesName) }
        return genres.isEmpty ? nil : ClassicalFilter(genres)
    }
}

extension PageLine {
    /// The line of an album that lacks a tag. An album that the filter keeps out has no page and no cover. `index` is
    /// nil in Onboarding, which has no album pages yet.
    static func albumToTag(_ album: WorkIndex.Album, in index: WorkIndex?, favourites: Set<String>) -> PageLine {
        guard let shown = index?.album(album.id) else {
            var line = PageLine.album(album)
            line.picture = .cover(nil)
            line.destination = .closedAlbum
            return line
        }
        // The page can hold more tracks than this server album, so the line keeps its own identity.
        var line = PageLine.album(album, isFavourite: favourites.contains(shown.id))
        line.destination = .album(shown.id)
        return line
    }
}
