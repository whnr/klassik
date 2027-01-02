import SwiftUI

/// The tags behind a recording and why Klassik put its tracks together. Klassik shows what the server sends.
///
/// A tag that the tracks share stands once. Every track is a closed disclosure with the tags of its own.
struct RawTagsView: View {
    /// An odd track has two rows, and each opens alone.
    private struct TrackRow: Hashable {
        enum Place { case odd, disc }

        var place: Place
        var track: TagComparison.Track.ID
    }

    let work: WorkIndex.Work
    let recording: WorkIndex.Recording
    /// Nil until the page appears. The body never compares the tags: it runs again on each tap.
    @State private var tags: TagComparison?
    @State private var widestNumber: String?
    /// The page holds the open rows, so a track stays open when its row scrolls away.
    @State private var openRows: Set<TrackRow> = []

    var body: some View {
        GroupedPageList {
            Section {
                Text(work.groupingReason)
                    .ink()
                    .textSelection(.enabled)
                TagLine(name: L("Work key (derived)"), value: work.id)
                TagLine(name: L("Album ID"), value: recording.songs.first?.albumId ?? L("None"))
            } header: {
                Text("Grouping (derived by Klassik)")
            }

            if let tags {
                if !tags.odd.isEmpty {
                    trackSection(L("Different or Missing Tags"), tags.odd, place: .odd, of: tags)
                }
                if !tags.shared.isEmpty {
                    Section("Shared Tags") {
                        ForEach(tags.shared, id: \.self) { shared in
                            TagLine(
                                name: shared.tag.name, value: shared.tag.value,
                                note: shared.count < tags.tracks.count
                                    ? L("\(shared.count) of \(tags.tracks.count) tracks") : nil)
                        }
                    }
                }
                ForEach(tags.discs) { disc in
                    trackSection(title(of: disc, in: tags), disc.tracks, place: .disc, of: tags)
                }
            }
        }
        .onChange(of: recording.songs, initial: true) { _, songs in prepare(songs) }
        .pageTitle(L("Tags"))
    }

    private func prepare(_ songs: [Song]) {
        let isFirst = tags == nil
        let compared = TagComparison(of: songs, isAlbum: WorkKind(id: work.id) == .wholeAlbum)
        tags = compared
        widestNumber = MovementTitle.widestNumber(of: compared.tracks.map(\.label))
        // A page with one track has nothing to choose from, so it opens that track.
        if isFirst, compared.tracks.count == 1 { openRows = [TrackRow(place: .disc, track: 0)] }
    }

    private func title(of disc: TagComparison.Disc, in tags: TagComparison) -> String {
        guard tags.discs.count > 1 else { return L("Tracks") }
        return disc.number.map { L("Disc \($0)") } ?? L("Disc None")
    }

    private func trackSection(
        _ title: String, _ tracks: [TagComparison.Track], place: TrackRow.Place, of tags: TagComparison
    ) -> some View {
        Section {
            ForEach(tracks) { track in
                TagTrack(
                    track: track, widestNumber: widestNumber, namesDisc: tags.discs.count > 1,
                    isOpen: isOpen(TrackRow(place: place, track: track.id)))
            }
        } header: {
            Text(verbatim: "\(title) (\(tracks.count.localized()))")
        }
    }

    private func isOpen(_ row: TrackRow) -> Binding<Bool> {
        Binding(
            get: { openRows.contains(row) },
            set: { isOpen in openRows = isOpen ? openRows.union([row]) : openRows.subtracting([row]) })
    }
}

/// The row of a track, and the tags that it does not share as rows of the list below it. The motion, the arrow and the
/// indentation are those of the system.
private struct TagTrack: View {
    let track: TagComparison.Track
    let widestNumber: String?
    /// The page has several discs, so an odd track says where it is.
    let namesDisc: Bool
    @Binding var isOpen: Bool

    var body: some View {
        DisclosureGroup(isExpanded: $isOpen) {
            ForEach(track.rows.indices, id: \.self) { index in
                let row = track.rows[index]
                TagLine(
                    name: row.tag.name, value: row.tag.value,
                    note: row.isMissing ? L("Missing from this track") : nil
                )
                .listRowBackground(Palette.backgroundRow.color)
            }
        } label: {
            VStack(alignment: .leading, spacing: Layout.rowLineGap) {
                MovementTitle(
                    label: track.label, widestNumber: widestNumber, style: .body, spoken: track.label.inline)
                if let exceptions {
                    Text(verbatim: exceptions)
                        .typeStyle(.footnote)
                        .foregroundStyle(Palette.textSecondary)
                        .keepsEveryLine()
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityValue(isOpen ? "Expanded" : "Collapsed")
        }
    }

    /// What is odd about the track. Nil for a track like the others.
    private var exceptions: String? {
        guard track.isOdd else { return nil }
        var parts: [String] = []
        if namesDisc { parts.append(track.disc.map { L("Disc \($0)") } ?? L("Disc not tagged")) }
        if !track.differing.isEmpty {
            parts.append(L("Differs in: \(track.differing.localizedList(width: .narrow))"))
        }
        if !track.missing.isEmpty { parts.append(L("Missing: \(track.missing.localizedList(width: .narrow))")) }
        return parts.joined(separator: ". ")
    }
}

/// A tag with its raw value, which the listener can select and copy. The note stands below both.
private struct TagLine: View {
    let name: String
    let value: String
    var note: String?

    var body: some View {
        if let note {
            VStack(alignment: .leading, spacing: 0) {
                line
                Text(verbatim: note)
                    .typeStyle(.footnote)
                    .foregroundStyle(Palette.textSecondary)
            }
        } else {
            line
        }
    }

    private var line: some View {
        LabeledContent {
            Text(verbatim: value)
                .foregroundStyle(Palette.textSecondary)
                .keepsEveryLine()
                .textSelection(.enabled)
        } label: {
            Text(verbatim: name)
        }
        .ink()
    }
}

extension WorkIndex.Work {
    /// Which tags put the tracks of this work together.
    var groupingReason: String {
        switch WorkKind(id: id) {
        case .musicBrainz: L("Grouped by the MusicBrainz work ID in the tags.")
        case .named: L("Grouped by composer and the WORK tag. No MusicBrainz work ID is tagged.")
        case .wholeAlbum: L("A whole album played as one work.")
        case .untagged, nil: L("The tracks have no WORK tag. Klassik shows the album as one work.")
        }
    }
}
