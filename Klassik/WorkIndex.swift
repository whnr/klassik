import Foundation

/// What a work ID stands for. The start of the ID names it, and so does the start of the ID of its recordings.
/// Favourites and notes on the device store these texts, so a prefix never changes.
enum WorkKind: String, CaseIterable, Sendable {
    /// The MusicBrainz work ID of the tags.
    case musicBrainz = "mbid:"
    /// Composer and WORK tag.
    case named = "work:"
    /// Composer and album of tracks without a WORK tag.
    case untagged = "album:"
    /// A whole album played as one work. Its recording has the same ID.
    case wholeAlbum = "album|"

    init?(id: String) {
        guard let kind = Self.allCases.first(where: { id.hasPrefix($0.rawValue) }) else { return nil }
        self = kind
    }

    func id(_ value: String) -> String { rawValue + value }

    /// The text after the prefix, or nil for an ID of another kind.
    func value(in id: String) -> String? {
        id.hasPrefix(rawValue) ? String(id.dropFirst(rawValue.count)) : nil
    }
}

/// The classical tracks ordered by composer, work and recording. Klassik builds it on the device from the tags.
struct WorkIndex: Sendable {
    struct Composer: Identifiable, Sendable {
        /// Works that share a GROUPING tag, such as the nocturnes of one opus.
        struct WorkSet: Identifiable, Sendable {
            var name: String
            var works: [Work]
            var id: String { name }
        }

        var name: String
        var works: [Work]
        var id: String { name }

        /// The sets of tagged works in natural order, so "Op. 6" comes before "Op. 17".
        var sets: [WorkSet] {
            Dictionary(grouping: works.filter { $0.isTagged && $0.grouping != nil }, by: { $0.grouping ?? "" })
                .map { WorkSet(name: $0.key, works: $0.value) }
                .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }

        /// Tagged works that no set holds.
        var looseWorks: [Work] { works.filter { $0.isTagged && $0.grouping == nil } }
    }

    struct Work: Codable, Identifiable, Sendable {
        var id: String
        var title: String
        var composer: String
        /// False if the tracks carry no WORK tag. Klassik then uses the album as the work.
        var isTagged: Bool
        var recordings: [Recording]
        /// The GROUPING tag of its tracks, if any.
        var grouping: String?

        /// The album that an untagged work stands for. A tagged work has no album page of its own.
        var albumKey: String? { isTagged ? nil : recordings.first?.songs.first?.albumKey }

        /// What the track titles say about the work. A WORK tag can be as short as "Op. 67".
        var context: String {
            let first = recordings.first?.songs ?? []
            guard let common = WorkIndex.commonTitle(first.map(\.title)), common != title else { return "" }
            return common
        }

        /// Nicknames such as "Eroica". The WORK tag and the movement names leave them out, but the track titles
        /// often hold them in quotes before the movement. Search finds the work by them.
        var nicknames: [String] {
            var found: [String] = []
            for recording in recordings {
                for name in WorkIndex.nicknames(in: recording.songs.map(\.title)) where !found.contains(name) {
                    found.append(name)
                }
            }
            return found
        }
    }

    struct Recording: Codable, Identifiable, Sendable {
        var id: String
        var album: String
        var year: Int?
        /// The movements in disc and track order.
        var songs: [Song] { didSet { names = Roles.lines(of: songs) } }
        /// True if this is a whole album, which can hold several works.
        var isAlbum = false

        /// Every name of the tracks, one line per role. Stored: the work list sorts by it and each row reads it on
        /// every render, and reading all tracks is not free.
        private(set) var names: [Roles.Line]

        init(id: String, album: String, year: Int? = nil, songs: [Song], isAlbum: Bool = false) {
            self.id = id
            self.album = album
            self.year = year
            self.songs = songs
            self.isAlbum = isAlbum
            names = Roles.lines(of: songs)
        }

        private enum CodingKeys: String, CodingKey { case id, album, year, songs, isAlbum }

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            self.init(
                id: try container.decode(String.self, forKey: .id),
                album: try container.decode(String.self, forKey: .album),
                year: try container.decodeIfPresent(Int.self, forKey: .year),
                songs: try container.decode([Song].self, forKey: .songs),
                isAlbum: try container.decodeIfPresent(Bool.self, forKey: .isAlbum) ?? false)
        }

        /// The album page of a whole album.
        var albumKey: String? { isAlbum ? songs.first?.albumKey : nil }

        /// The conductor, soloists and ensembles, which tell recordings apart.
        var principalNames: [Roles.Line] { names.filter { $0.kind.isPrincipal } }

        /// The other names: arranger, lyricist and names without a role.
        var otherNames: [Roles.Line] { names.filter { !$0.kind.isPrincipal } }

        /// All names as one text, for the lock screen and other places that need one string.
        var summary: String { Roles.Line.list(names.flatMap(\.names)) }

        /// The conductor, soloists and ensembles, each once.
        var performerNames: [String] { principalNames.flatMap(\.names) }

        /// The people of the Performers page: every named role but the composer, so a lyricist and an arranger have
        /// a person page too. Each name once.
        var listedPerformers: [String] {
            var seen = Set<String>()
            return names.filter { $0.kind.isPrincipal || $0.kind == .arranger || $0.kind == .lyricist }
                .flatMap(\.names).filter { seen.insert($0).inserted }
        }

        /// How many movements the tags name for the work, if the tags say.
        var movementTotal: Int? {
            songs.compactMap { $0.movements?.first?.count }.max().flatMap { $0 > 0 ? $0 : nil }
        }

        /// The movements present and the movement total, when the tags prove a movement missing: they give a total,
        /// and a number from 1 to the total is absent. Without a total, Klassik cannot tell and counts the recording
        /// as whole.
        private var part: (present: Int, total: Int)? {
            guard !isAlbum, let total = movementTotal else { return nil }
            let numbers = Set(songs.compactMap { $0.movements?.first?.number })
            let present = (1...total).filter(numbers.contains).count
            return present < total ? (present, total) : nil
        }

        /// True when the recording holds only part of its work.
        var isPartial: Bool { part != nil }

        /// True when the tags prove that every movement is there.
        var isComplete: Bool { WorkIndex.isComplete(songs) }

        /// "3 of 5 movements" when the recording holds only part of its work.
        var completeness: String? { part.map { L("\($0.present) of \($0.total) movements") } }

        /// A movement name alone does not say which work of an album it belongs to.
        func title(of song: Song) -> String {
            isAlbum ? song.title : song.movementTitle
        }
    }

    /// One track without movement tags is complete. Else the tags must give a movement total, and every movement from
    /// 1 to the total must be among the tracks.
    static func isComplete(_ songs: [Song]) -> Bool {
        guard let first = songs.first else { return false }
        if songs.count == 1, first.movements?.isEmpty ?? true { return true }
        guard let total = songs.compactMap({ $0.movements?.first?.count }).max(), total > 0 else { return false }
        let numbers = Set(songs.compactMap { $0.movements?.first?.number })
        return (1...total).allSatisfy(numbers.contains)
    }

    /// A performer with every recording that names them, grouped by work for the performer page.
    struct Performer: Identifiable, Sendable {
        struct Entry: Identifiable, Sendable {
            var work: Work
            var recording: Recording
            var id: String { recording.id }
        }
        /// A role from the tags, most recordings first. `isAppWord` marks a role that the app words itself.
        struct Role: Equatable, Sendable {
            var label: String
            var isAppWord: Bool
        }
        var name: String
        var entries: [Entry]
        var roles: [Role] = []
        var id: String { name }
    }

    /// One album with its tracks in disc order, its works in disc order, and its year. Albums that carry no WORK
    /// tag are in it too, as one entry each.
    struct Album: Identifiable, Sendable {
        /// A work that the album holds, with the recording page of this album's tracks of it.
        struct Part: Identifiable, Sendable {
            var workID: String
            var title: String
            var recordingID: String
            var id: String { workID }
        }

        /// A run of consecutive tracks of the album page. `part` is nil for a plain list and for tracks without a
        /// WORK tag.
        struct Block: Identifiable, Sendable {
            var part: Part?
            /// The position of the first track in the album's tracks.
            var start: Int
            var tracks: [Song]
            var id: Int { start }
        }

        /// The smallest of `keys`.
        var id: String
        /// Every `Song.albumKey` of the tracks. The server gives one album several keys when its tracks carry
        /// different release dates.
        var keys: [String]
        /// The whole album as one work with one recording: one queue item.
        var work: Work
        var recording: Recording
        /// The works in the order of their first track. Tracks without a WORK tag name none.
        var parts: [Part]
        /// Only when a work has two movements on consecutive tracks.
        var showsWorkHeadings: Bool

        var title: String { work.title }
        var composer: String { work.composer }
        var year: Int? { recording.year }

        /// True when the tags prove that every movement of every work on the album is there. A track without a WORK
        /// tag gives no proof, and track numbers decide nothing.
        var isComplete: Bool {
            let works = Dictionary(grouping: tracks) { (song: Song) -> String? in
                song.works?.first == nil ? nil : WorkIndex.workKey(song)
            }
            return !tracks.isEmpty && works.keys.allSatisfy { $0 != nil }
                && works.values.allSatisfy(WorkIndex.isComplete)
        }
        var tracks: [Song] { recording.songs }
        var item: QueueItem { QueueItem(work: work, recording: recording) }
        /// The IDs of the index recordings that its tracks belong to, which search conditions match.
        var recordingIDs: [String] { Array(Set(tracks.map(WorkIndex.recordingID(of:)))) }
        /// The newest `created` of its tracks, or nil when the server gave none. The server writes one ISO 8601 form,
        /// so the text compares as the date does.
        var added: String? { tracks.compactMap(\.created).max() }

        /// The tracks the page lists, in disc order. With work headings, a block holds the tracks of one work.
        var blocks: [Block] {
            guard showsWorkHeadings else { return [Block(part: nil, start: 0, tracks: tracks)] }
            var blocks: [Block] = []
            var last: String?
            for (position, song) in tracks.enumerated() {
                let key = Self.workKey(of: song)
                if key != nil, key == last, !blocks.isEmpty {
                    blocks[blocks.count - 1].tracks.append(song)
                } else if key == nil, last == nil, let open = blocks.last, open.part == nil {
                    blocks[blocks.count - 1].tracks.append(song)
                } else {
                    blocks.append(
                        Block(part: parts.first { $0.workID == key }, start: position, tracks: [song]))
                }
                last = key
            }
            return blocks
        }

        init?(tracks: [Song]) {
            let albumKeys = Set(tracks.map(\.albumKey)).sorted()
            guard let first = albumKeys.first, let whole = WorkIndex.album(tracks, key: first) else { return nil }
            id = first
            keys = albumKeys
            work = whole.work
            recording = whole.recording
            let keys = recording.songs.map(Self.workKey)
            showsWorkHeadings = zip(keys, keys.dropFirst()).contains { $0 != nil && $0 == $1 }
            var parts: [Part] = []
            for (song, key) in zip(recording.songs, keys) {
                guard let key, let tag = song.works?.first, !parts.contains(where: { $0.workID == key }) else {
                    continue
                }
                parts.append(Part(workID: key, title: tag.name, recordingID: WorkIndex.recordingID(of: song)))
            }
            self.parts = parts
        }

        /// A work heading needs both a work tag and a composer to open a recording page.
        private static func workKey(of song: Song) -> String? {
            song.works?.first == nil || song.composerName == Song.unknownComposer ? nil : WorkIndex.workKey(song)
        }
    }

    private(set) var composers: [Composer] = []
    private var composerPositions: [String: Int] = [:]
    private var workPositions: [String: (composer: Int, work: Int)] = [:]
    /// Composerless tracks have album routes only. Their recordings still supply search conditions and tagged performers.
    private(set) var albumOnlyWorks: [Work] = []
    private(set) var performers: [Performer] = []
    private var performerPositions: [String: Int] = [:]
    /// The tagged roles of every person on every recording.
    private(set) var roleTags = RoleTags()
    /// Server identities for person favourites. A page reads this without scanning the library in a tap.
    private(set) var artists: [String: Song.Artist] = [:]
    /// By title. Every album of the tracks that built the index.
    private(set) var albums: [Album] = []
    private var albumPositions: [String: Int] = [:]
    /// Full list pages filter these orders without sorting the kept items again.
    private(set) var listComposerOrder: [Int] = []
    private(set) var listPerformerOrder: [Int] = []
    private(set) var listRecordings: [(work: Work, recording: Recording)] = []
    /// Tells this index from every other one, also from one with as many recordings: positions count in one index only.
    let identity = UUID()

    init() {}

    func album(_ key: String) -> Album? {
        albumPositions[key].map { albums[$0] }
    }

    /// The album that an untagged work stands for.
    func album(of work: Work) -> Album? {
        work.albumKey.flatMap { album($0) }
    }

    /// The recordings without a composer on one album. They have no page of their own, so the album stands in for them.
    struct UncreditedPart: Identifiable, Sendable {
        var album: Album
        var recordings: [Recording]
        var id: String { album.id }
    }

    /// The albums that hold such recordings, by title, each with those that `isIncluded` accepts.
    func uncreditedParts(where isIncluded: (Recording) -> Bool) -> [UncreditedPart] {
        let included = Dictionary(
            albumOnlyWorks.flatMap(\.recordings).filter(isIncluded).map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first })
        guard !included.isEmpty else { return [] }
        return albums.compactMap { album in
            // `recordingIDs` has no stable order, and the Library page is built again when the order changes.
            let recordings = album.recordingIDs.compactMap { included[$0] }.sorted { $0.id < $1.id }
            return recordings.isEmpty ? nil : UncreditedPart(album: album, recordings: recordings)
        }
    }

    /// The albums of some tracks, by title. The tracks of one server album stay together. Server albums with one
    /// name and one album artist form one album when no track position is in two of them.
    static func albums(of songs: [Song]) -> [Album] {
        var groups: [[Song]] = []
        var open: [String: [Int]] = [:]
        for (_, tracks) in Dictionary(grouping: songs, by: \.albumKey).sorted(by: { $0.key < $1.key }) {
            guard let release = releaseName(tracks) else {
                groups.append(tracks)
                continue
            }
            let positions = Set(tracks.map(trackPosition))
            let fits = { (group: Int) in Set(groups[group].map(trackPosition)).isDisjoint(with: positions) }
            if let target = open[release]?.first(where: fits) {
                groups[target] += tracks
            } else {
                open[release, default: []].append(groups.count)
                groups.append(tracks)
            }
        }
        return groups.compactMap { Album(tracks: $0) }
            .sorted {
                let order = $0.title.localizedStandardCompare($1.title)
                return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
            }
    }

    /// Navidrome puts the release date into its album ID, so the tracks of one album can carry several IDs. Each
    /// ID then holds other track positions. Two releases with one name and one album artist share positions, so
    /// they stay apart. Without one album name and one album artist on all tracks, the ID alone decides.
    private static func releaseName(_ tracks: [Song]) -> String? {
        let first = tracks.first
        guard let name = first?.album, let artist = first?.displayAlbumArtist, !name.isEmpty, !artist.isEmpty else {
            return nil
        }
        guard tracks.allSatisfy({ $0.album == name && $0.displayAlbumArtist == artist }) else { return nil }
        return "\(name)|\(artist)"
    }

    private static func trackPosition(_ song: Song) -> String {
        "\(song.discNumber ?? 0)|\(song.track ?? 0)"
    }

    init(songs: [Song]) { self.init(songs: songs, checkpoint: {}) }

    /// The index of a large library takes seconds. `checkpoint` runs many times during the build, and its error ends
    /// the build.
    init(songs: [Song], checkpoint: () throws -> Void) rethrows {
        try checkpoint()
        for artist in songs.flatMap({ $0.contributors ?? [] }).map(\.artist) where !artist.id.isEmpty {
            if artists[artist.name] == nil { artists[artist.name] = artist }
        }
        albums = Self.albums(of: songs)
        // Each server album is in one album, so the keys are unique. A broken grouping must still not trap.
        albumPositions = Dictionary(
            albums.enumerated().flatMap { position, album in album.keys.map { ($0, position) } },
            uniquingKeysWith: { first, _ in first })
        var works: [String: Work] = [:]
        for (key, tracks) in Dictionary(grouping: songs, by: Self.workKey) {
            try checkpoint()
            let first = tracks[0]
            let tag = first.works?.first
            let recordings = Dictionary(grouping: tracks, by: \.albumKey).map { album, tracks in
                Self.recording(id: Self.recordingID(work: key, album: album), tracks)
            }
            works[key] = Work(
                id: key, title: tag?.name ?? first.album ?? first.title, composer: first.composerName,
                isTagged: tag != nil,
                recordings: Self.byYearThenNames(recordings),
                grouping: tracks.lazy.compactMap { $0.groupings?.first { !$0.isEmpty } }.first)
        }
        let groups = Dictionary(grouping: works.values, by: \.composer)
            .map { name, works in
                Composer(
                    name: name, works: works.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
                )
            }
            .sorted { Self.sortName($0.name).localizedStandardCompare(Self.sortName($1.name)) == .orderedAscending }
        composers = groups.filter { $0.name != Song.unknownComposer }
        albumOnlyWorks = groups.first { $0.name == Song.unknownComposer }?.works ?? []
        for (position, composer) in composers.enumerated() {
            composerPositions[composer.id] = position
            for (place, work) in composer.works.enumerated() { workPositions[work.id] = (position, place) }
        }

        var entries: [String: [Performer.Entry]] = [:]
        for work in groups.flatMap(\.works) {
            try checkpoint()
            for recording in work.recordings {
                for name in recording.listedPerformers {
                    entries[name, default: []].append(Performer.Entry(work: work, recording: recording))
                }
            }
        }
        let roles = Self.taggedRoles(in: groups)
        try checkpoint()
        roleTags = RoleTags(composers: groups)
        performers = entries.map { Performer(name: $0.key, entries: $0.value, roles: roles[$0.key] ?? []) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        for (position, performer) in performers.enumerated() { performerPositions[performer.id] = position }
        try checkpoint()
        let keys = ListPage.nameSortKeys(in: self)
        listComposerOrder = composers.indices.sorted {
            ListPage.namePrecedes(composers[$0].name, composers[$1].name, keys: keys)
        }
        listPerformerOrder = performers.indices.sorted {
            ListPage.namePrecedes(performers[$0].name, performers[$1].name, keys: keys)
        }
        listRecordings = ListPage.recordings(ListPage.recordings(in: self), by: .az)
    }

    /// The tagged roles of every person in one pass, so a people page never walks the library per person. Counts
    /// recordings, so repeated movement tags cannot give one role extra weight.
    static func taggedRoles(in composers: [Composer]) -> [String: [Performer.Role]] {
        // Person, then role key, then each spelling of that role with the recordings that carry it.
        var tagged: [String: [String: [String: Set<String>]]] = [:]
        var appWords: [String: Set<String>] = [:]
        for recording in composers.flatMap(\.works).flatMap(\.recordings) {
            for contributor in recording.songs.flatMap({ $0.contributors ?? [] }) {
                let name = contributor.artist.name
                let role = contributor.typedRole
                let label = role == .performer ? contributor.instrument ?? "" : role.key
                guard !label.isEmpty else { continue }
                if role != .performer { appWords[name, default: []].insert(label.lowercased()) }
                tagged[name, default: [:]][label.lowercased(), default: [:]][label, default: []].insert(recording.id)
            }
        }
        return Dictionary(
            uniqueKeysWithValues: tagged.map { name, roles in
                let counted = roles.map { key, spellings in
                    let label = Spelling.mostCommon(spellings.mapValues(\.count)) ?? key
                    return (key: key, label: label, count: Set(spellings.values.flatMap { $0 }).count)
                }
                let ordered = counted.sorted { $0.count == $1.count ? $0.key < $1.key : $0.count > $1.count }
                let words = appWords[name] ?? []
                return (
                    name,
                    ordered.map {
                        words.contains($0.key)
                            ? Performer.Role(label: $0.key, isAppWord: true)
                            : Performer.Role(label: $0.label, isAppWord: false)
                    }
                )
            })
    }

    /// The oldest first, then by names. The names text is built once for each recording, not once for each comparison.
    private static func byYearThenNames(_ recordings: [Recording]) -> [Recording] {
        recordings.map { (recording: $0, names: $0.summary) }
            .sorted { ($0.recording.year ?? .max, $0.names) < ($1.recording.year ?? .max, $1.names) }
            .map(\.recording)
    }

    /// The MusicBrainz work ID if there is one, then composer and work name, then composer and album.
    static func workKey(_ song: Song) -> String { workKey(song, composer: song.composerName) }

    private static func workKey(_ song: Song, composer: String) -> String {
        if let work = song.works?.first {
            // A work ID must not attach an uncredited track to another track's composer.
            if let id = work.musicBrainzId, !id.isEmpty, composer != Song.unknownComposer {
                return WorkKind.musicBrainz.id(id)
            }
            return WorkKind.named.id("\(composer)|\(work.name)")
        }
        return WorkKind.untagged.id("\(composer)|\(song.albumKey)")
    }

    /// Notes and downloads on the device store this text, so its form never changes.
    static func recordingID(work: String, album: String) -> String { "\(work)|\(album)" }

    /// The recording that holds the track: its work on its server album.
    static func recordingID(of song: Song) -> String { recordingID(work: workKey(song), album: song.albumKey) }

    /// The recording ID of the track when only the exact role tag `composer` names a composer. Notes and downloads of
    /// older device files are under this ID. Nil when it is the ID of the recording that holds the track.
    static func exactRoleRecordingID(of song: Song) -> String? {
        let composer = song.exactRoleComposerName
        guard composer != song.composerName else { return nil }
        let id = recordingID(work: workKey(song, composer: composer), album: song.albumKey)
        return id == recordingID(of: song) ? nil : id
    }

    /// The tracks of a recording in disc and track order. Notes store a position in this order.
    static func movements(_ tracks: [Song]) -> [Song] {
        let ordered = tracks.sorted {
            ($0.discNumber ?? 0, $0.track ?? 0, $0.id) < ($1.discNumber ?? 0, $1.track ?? 0, $1.id)
        }
        // A file that the server holds twice must not play twice.
        var seen = Set<String>()
        return ordered.filter { seen.insert("\($0.discNumber ?? 0)|\($0.track ?? 0)|\($0.title)").inserted }
    }

    private static func recording(id: String, _ tracks: [Song]) -> Recording {
        let songs = movements(tracks)
        let first = songs[0]
        return Recording(
            id: id, album: first.album ?? "", year: songs.compactMap(\.year).min(), songs: songs)
    }

    /// A whole album as one work with one recording, to play it from start to end.
    static func album(_ tracks: [Song], key: String? = nil) -> (work: Work, recording: Recording)? {
        guard let first = tracks.first else { return nil }
        var whole = Self.recording(id: WorkKind.wholeAlbum.id(key ?? first.albumKey), tracks)
        whole.isAlbum = true
        let work = Work(
            id: whole.id, title: whole.album.isEmpty ? first.title : whole.album,
            composer: first.composerName, isTagged: false, recordings: [whole])
        return (work, whole)
    }

    /// The part that all movement titles share, such as "Symphonie Nr.5 c-moll" in "Symphonie Nr.5 c-moll (1)".
    static func commonTitle(_ titles: [String]) -> String? {
        guard var prefix = titles.first else { return nil }
        guard titles.count > 1 else { return prefix }
        for title in titles.dropFirst() { prefix = prefix.commonPrefix(with: title) }
        // Drops a partly shared word, such as the "I" that "I. Allegro" and "II. Andante" share.
        guard let cut = prefix.lastIndex(where: { " :(-–,[".contains($0) }) else { return nil }
        let common = prefix[..<cut].trimmingCharacters(in: CharacterSet(charactersIn: " :(-–,.["))
        return common.count >= 3 ? common : nil
    }

    /// The quoted names in the part that all track titles of one recording share, such as "Eroica" in
    /// `Symphonie Nr.3 Es-Dur "Eroica": I. Allegro con brio`. A single track counts up to its first colon, where
    /// the movement starts. Quotes in a movement name are not nicknames of the work.
    static func nicknames(in titles: [String]) -> [String] {
        let shared: String?
        if titles.count == 1, let title = titles.first {
            shared = title.range(of: ":").map { String(title[..<$0.lowerBound]) } ?? title
        } else {
            shared = commonTitle(titles)
        }
        guard let shared else { return [] }
        var names: [String] = []
        var index = shared.startIndex
        while index < shared.endIndex {
            let start = shared.index(after: index)
            if let pair = quotes.first(where: { $0.open == shared[index] }),
                let close = shared[start...].firstIndex(where: pair.close.contains)
            {
                let name = shared[start..<close].trimmingCharacters(in: .whitespaces)
                if !name.isEmpty { names.append(name) }
                index = shared.index(after: close)
            } else {
                index = start
            }
        }
        return names
    }

    /// Straight, English, German, French and single typographic quotes.
    private static let quotes: [(open: Character, close: Set<Character>)] = [
        ("\"", ["\""]), ("“", ["”"]), ("„", ["“", "”"]), ("«", ["»"]), ("»", ["«"]), ("‘", ["’"]),
    ]

    /// Sorts "Ludwig van Beethoven" under B.
    private static func sortName(_ name: String) -> String {
        (name.split(separator: " ").last.map(String.init) ?? name) + " " + name
    }
}

extension Song {
    static let unknownComposer = "Unknown Composer"

    var composerName: String { joinedComposers { $0.typedRole == .composer } }

    /// The composer name that the recording IDs of older device files hold.
    fileprivate var exactRoleComposerName: String { joinedComposers { $0.role == "composer" } }

    private func joinedComposers(where isComposer: (Contributor) -> Bool) -> String {
        if let name = displayComposer, !name.isEmpty { return name }
        let names = (contributors ?? []).filter(isComposer).map(\.artist.name)
        return names.isEmpty ? Self.unknownComposer : names.joined(separator: ", ")
    }

    /// The movement name if tagged, else the track title.
    var movementTitle: String {
        if let name = movements?.first?.name, !name.isEmpty { return name }
        return title
    }
}

extension WorkIndex.Recording {
    /// The quiet facts in prose: "Recorded in 1972 on Dvořák Symphonies. 42 minutes, 4 movements."
    /// The album goes out where the page already names it.
    func facts(includingAlbum: Bool = true) -> String {
        var sentences: [String] = []
        let named = includingAlbum && !album.isEmpty
        switch (year, named) {
        case (let year?, true): sentences.append(L("Recorded in \(String(year)) on \(album)."))
        case (let year?, false): sentences.append(L("Recorded in \(String(year))."))
        case (nil, true): sentences.append(L("Recorded on \(album)."))
        case (nil, false): break
        }
        var measures: [String] = []
        if let minutes = Self.duration(songs.compactMap(\.duration).reduce(0, +)) { measures.append(minutes) }
        measures.append(completeness ?? Self.count(songs.count, isAlbum ? .track : .movement))
        sentences.append(measures.joined(separator: ", ") + ".")
        return sentences.joined(separator: " ")
    }

    /// Rounds to the nearest minute, never under one: 41:58 is "42 minutes".
    static func duration(_ seconds: Int) -> String? {
        guard seconds > 0 else { return nil }
        let minutes = max(1, Int((Double(seconds) / 60).rounded()))
        guard minutes >= 60 else { return count(minutes, .minute) }
        let hours = count(minutes / 60, .hour)
        return minutes % 60 == 0 ? hours : L("\(hours) \(count(minutes % 60, .minute))")
    }

    /// What a count names. A title noun begins with a capital, because a cover page names its items as its title does,
    /// as list.js resultsCount does.
    enum Noun {
        case work, composer, performer, album, recording, track, movement, minute, hour, condition, result
        case composerTitle, performerTitle, workTitle, albumTitle, recordingTitle, genreTitle, roleTitle
        case favouriteShown
    }

    /// A number and its noun, such as "3 movements", in the app language.
    static func counted(_ number: Int, _ noun: Noun) -> String {
        switch noun {
        case .work: L("\(number) works")
        case .composer: L("\(number) composers")
        case .performer: L("\(number) performers")
        case .album: L("\(number) albums")
        case .composerTitle: L("\(number) Composers")
        case .performerTitle: L("\(number) Performers")
        case .workTitle: L("\(number) Works")
        case .albumTitle: L("\(number) Albums")
        case .recordingTitle: L("\(number) Recordings")
        case .genreTitle: L("\(number) Genres")
        case .recording: L("\(number) recordings")
        case .track: L("\(number) tracks")
        case .movement: L("\(number) movements")
        case .minute: L("\(number) minutes")
        case .hour: L("\(number) hours")
        case .condition: L("\(number) conditions")
        case .result: L("\(number) results")
        case .roleTitle: L("\(number) Roles")
        case .favouriteShown: L("\(number) favourites shown")
        }
    }

    /// A number never wraps away from its word.
    static func count(_ number: Int, _ noun: Noun) -> String {
        counted(number, noun).replacing(" ", with: "\u{00A0}", maxReplacements: 1)
    }
}

extension WorkIndex {
    func composer(named name: String) -> Composer? {
        composerPositions[name].map { composers[$0] }
    }

    func work(_ id: String) -> Work? {
        workPositions[id].map { composers[$0.composer].works[$0.work] }
    }

    /// The work that sounds while `song` of `item` plays. A whole album can hold works of several composers, and
    /// its own work names only the composer of its first track, so the track decides.
    func work(playing item: QueueItem?, song: Song?) -> Work? {
        guard let item else { return nil }
        guard item.recording.isAlbum, let song else { return item.work }
        return work(Self.workKey(song)) ?? item.work
    }

    func performer(named name: String) -> Performer? {
        performerPositions[name].map { performers[$0] }
    }
}
