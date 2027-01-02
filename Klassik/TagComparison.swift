import Foundation

/// One tag of a track, with the value as the server sent it.
struct RawTag: Hashable, Sendable {
    static let disc = "Disc"
    static let work = "Work"

    var name: String
    var value: String
}

/// What the tracks of a Tags page share, and what each track has of its own. A recording can hold thousands of tags,
/// so the page makes it once and its rows only read it.
struct TagComparison: Sendable {
    /// A tag that stands once above the tracks. `count` is the number of tracks that have it.
    struct Shared: Hashable, Sendable {
        var tag: RawTag
        var count: Int
    }

    /// A row of an open track: a tag of the track, or a shared tag that the track lacks.
    struct Row: Hashable, Sendable {
        var tag: RawTag
        var isMissing = false
    }

    struct Track: Sendable, Identifiable {
        /// The place in the recording. A queue can hold one track twice, so a server ID does not tell its rows apart.
        var id: Int
        var disc: Int?
        var label: MovementLabel
        /// The tags that the track does not share. The differing and missing ones come first.
        var rows: [Row]
        /// The names of the shared tags that have another value here.
        var differing: [String]
        /// The names of the shared tags that are absent here.
        var missing: [String]

        var isOdd: Bool { !differing.isEmpty || !missing.isEmpty }
    }

    struct Disc: Sendable, Identifiable {
        /// Nil for the tracks without a disc number.
        var number: Int?
        var tracks: [Track]
        var id: Int? { number }
    }

    /// The most tracks that may lack a shared tag. Below four tracks for each of them, every track must have it.
    private static let fewTracks = 3
    private static let tracksPerException = 4

    let shared: [Shared]
    let tracks: [Track]
    let odd: [Track]
    /// The discs in the order of their first track.
    let discs: [Disc]

    /// `isAlbum` is true for a whole album played as one work. Its tracks then also show their own work keys.
    init(of songs: [Song], isAlbum: Bool) {
        let tagged = songs.map { song in
            let key = RawTag(name: L("Own work key (derived)"), value: WorkIndex.workKey(song))
            return (isAlbum ? [key] : []) + song.tagRows
        }
        var order: [RawTag] = []
        var counts: [RawTag: Int] = [:]
        // A tag that one track holds twice stays with its tracks, because one shared row would hide the repeat.
        var repeated: Set<RawTag> = []
        for tags in tagged {
            var seen: Set<RawTag> = []
            for tag in tags {
                guard seen.insert(tag).inserted else {
                    repeated.insert(tag)
                    continue
                }
                if counts[tag] == nil { order.append(tag) }
                counts[tag, default: 0] += 1
            }
        }
        let numbers = Self.unique(songs.map(\.discNumber))
        let needed = songs.count - min(Self.fewTracks, songs.count / Self.tracksPerException)
        let common = order.filter { tag in
            songs.count > 1 && !tag.value.isEmpty && !repeated.contains(tag) && counts[tag, default: 0] >= needed
                // The sections name the discs, so the disc number is never a difference.
                && (tag.name != RawTag.disc || numbers.count == 1)
        }
        let isCommon = Set(common)
        let work =
            songs.allSatisfy { $0.works?.first != nil } ? common.first { $0.name == RawTag.work }?.value : nil

        let tracks = songs.indices.map { position in
            let song = songs[position]
            // A movement name alone does not say which work of an album it belongs to.
            let isNamedByMovement = !isAlbum || (work != nil && song.works?.first?.name == work)
            return Self.track(
                at: position, disc: song.discNumber,
                label: MovementLabel(
                    number: song.track.map { String($0) }, name: isNamedByMovement ? song.movementTitle : song.title),
                tags: tagged[position], common: common, isCommon: isCommon)
        }
        shared = common.map { Shared(tag: $0, count: counts[$0, default: 0]) }
        odd = tracks.filter(\.isOdd)
        discs = numbers.map { number in Disc(number: number, tracks: tracks.filter { $0.disc == number }) }
        self.tracks = tracks
    }

    private static func track(
        at position: Int, disc: Int?, label: MovementLabel, tags: [RawTag], common: [RawTag], isCommon: Set<RawTag>
    ) -> Track {
        let has = Set(tags)
        let absent = common.filter { !has.contains($0) }
        let own = tags.filter { !isCommon.contains($0) }
        let absentNames = Set(absent.map(\.name))
        let differing = unique(own.filter { !$0.value.isEmpty && absentNames.contains($0.name) }.map(\.name))
        let missing = unique(absent.map(\.name)).filter { !differing.contains($0) }
        let oddNames = Set(differing + missing)
        let odd = own.filter { oddNames.contains($0.name) }.map { Row(tag: $0) }
        let rest = own.filter { !oddNames.contains($0.name) }.map { Row(tag: $0) }
        return Track(
            id: position, disc: disc, label: label,
            rows: odd + absent.map { Row(tag: $0, isMissing: true) } + rest,
            differing: differing, missing: missing)
    }

    /// Each value once, in the order of its first place.
    private static func unique<Value: Hashable>(_ values: [Value]) -> [Value] {
        var seen: Set<Value> = []
        return values.filter { seen.insert($0).inserted }
    }
}

extension Song {
    /// Every field that Klassik reads, with the server's value as sent. Empty fields do not show, except the three
    /// fields of a movement: they stay together, and an absent one is an empty row.
    var tagRows: [RawTag] {
        var rows: [RawTag] = []
        func add(_ name: String, _ value: String?, keepEmpty: Bool = false) {
            if let value, !value.isEmpty {
                rows.append(RawTag(name: name, value: value))
            } else if keepEmpty {
                rows.append(RawTag(name: name, value: ""))
            }
        }
        add("Title", title)
        add(RawTag.disc, discNumber.map(String.init))
        add("Track", track.map(String.init))
        add("Album", album)
        add("Artist", artist)
        add("Year", year.map(String.init))
        add("Genre", genre)
        for genre in genres ?? [] { add("Genres", genre.name) }
        add("Composer", displayComposer)
        for contributor in contributors ?? [] {
            let role = [contributor.role, contributor.subRole].compactMap(\.self).joined(separator: "/")
            add(role, contributor.artist.name)
        }
        for work in works ?? [] {
            add(RawTag.work, work.name)
            add("MusicBrainz work", work.musicBrainzId)
        }
        for grouping in groupings ?? [] { add("Grouping", grouping) }
        for movement in movements ?? [] {
            add("Movement name", movement.name, keepEmpty: true)
            add("Movement number", movement.number.map(String.init), keepEmpty: true)
            add("Movement count", movement.count.map(String.init), keepEmpty: true)
        }
        add("Suffix", suffix)
        if let gain = replayGain {
            add("Track gain (dB)", gain.trackGain.map { String($0) })
            add("Album gain (dB)", gain.albumGain.map { String($0) })
        }
        add("Starred", starred)
        add("ID", id)
        return rows
    }
}
