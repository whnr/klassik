import Foundation

extension WorkIndex {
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
        var recording: Recording {
            didSet {
                recordingIDs = Self.recordingIDs(of: recording.songs)
                isHeard = !Self.heardRecordings(of: recording.songs).isEmpty
            }
        }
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
        private(set) var recordingIDs: [String]
        /// Heard when one of the works of the album is heard.
        private(set) var isHeard: Bool

        private static func recordingIDs(of tracks: [Song]) -> [String] {
            Array(Set(tracks.map(WorkIndex.recordingID(of:))))
        }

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
            recordingIDs = Self.recordingIDs(of: whole.recording.songs)
            isHeard = !Self.heardRecordings(of: whole.recording.songs).isEmpty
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

        /// Heard is based on works across the album, even when the server splits it into several keys.
        static func heardRecordings(of tracks: [Song]) -> [[Song]] {
            Dictionary(grouping: tracks, by: WorkIndex.workKey).values
                .filter { songs in songs.filter { ($0.playCount ?? 0) > 0 }.count * 2 > songs.count }
        }

        /// A work heading needs both a work tag and a composer to open a recording page.
        private static func workKey(of song: Song) -> String? {
            song.works?.first == nil || song.composerName == Song.unknownComposer ? nil : WorkIndex.workKey(song)
        }
    }
}
