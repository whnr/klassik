import SwiftUI

/// The title and composer lead the playback capsule and the tabs Recordings and About, as work.html draws them.
struct WorkView: View {
    enum Tab: Hashable {
        case recordings, about
    }

    @Environment(AppModel.self) private var model
    let work: WorkIndex.Work
    @State private var tab = Tab.recordings
    @State private var tabsBottom: CGFloat?

    @AppStorage(Setting.separatesPartialWorks.rawValue) private var separatesPartial = true

    private var lists: (recordings: [RecordingOrder.Row], partial: [RecordingOrder.Row]) {
        model.recordingOrder.lists(of: work, separatingPartial: separatesPartial)
    }

    private var reference: WorkIndex.Recording? {
        model.recordingOrder.reference(
            of: work, separatingPartial: separatesPartial,
            onThisIPhone: model.offline.isOffline ? model.onThisIPhone : nil)
    }

    var body: some View {
        PageList {
            FavouriteTitle(
                title: work.title, isSet: model.recordingOrder.isFavourite(work),
                action: { model.recordingOrder.toggleAtOnce(.work(work.id)) }
            )
            .typeStyle(Layout.pageTitle)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("favourite-work")
            .listRowSeparator(.hidden)
            .pageEdges(top: Layout.headTop, bottom: Layout.metaTop)
            WorkHeader(work: work)
                .listRowSeparator(.hidden)
                .pageEdges(bottom: Layout.headBottom)
            if let recording = reference {
                let player = model.playback
                // While any recording of the work plays, the pill pauses it. Else it plays the top of the list.
                let playsThisWork = player.item?.work.id == work.id
                let action = PlayAction(isCurrent: playsThisWork, isPaused: player.isPaused)
                HStack(spacing: Layout.buttonRowGap) {
                    Button {
                        if playsThisWork {
                            player.togglePause()
                        } else {
                            player.play(queue: [QueueItem(work: work, recording: recording)])
                        }
                    } label: {
                        CapsuleLabel(
                            title: action.word("Play top recording"), systemImage: action.systemImage, filled: true)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("play-work")
                    .disabled(!playsThisWork && model.rowDimming.dims(.work(work.id)))
                    .accessibilityHint(model.rowDimming.dims(.work(work.id)) ? RowDimming.spoken : "")
                }
                .listRowSeparator(.hidden)
                .pageEdges(top: Layout.buttonRowTop)
                if model.rowDimming.dims(.work(work.id)) {
                    OfflinePlaybackReason()
                        .listRowSeparator(.hidden)
                        .pageEdges(top: Layout.offlineReasonTop)
                }
            }

            PageTabs(
                tabs: [Tab.recordings, .about], title: { $0 == .recordings ? L("Recordings") : L("About") },
                selection: $tab
            )
            .onGeometryChange(for: CGFloat.self) {
                $0.frame(in: .global).maxY
            } action: {
                tabsBottom = $0
            }
            .onDisappear { tabsBottom = nil }
            .pageEdges(top: Layout.segmentedTop)
            .listRowSeparator(.hidden)
            .accessibilityIdentifier("work-tabs")

            switch tab {
            case .recordings: recordingsTab
            case .about: WorkAbout(about: model.articles.about(work))
            }
        }
        .navigationTitle(work.title)
        .navigationBarTitleDisplayMode(.inline)
        .environment(\.pageHeading, "")
        .toolbar {
            // The menu queues the recording that Play plays: the top of the list.
            if let recording = reference {
                ToolbarItem(placement: .topBarTrailing) {
                    PageMenuButton(
                        target: PageMenuTarget(kind: .work, item: QueueItem(work: work, recording: recording)))
                }
            }
        }
        .onAppear {
            let lists = lists
            model.articles.prefer(work)
            model.sweep.prefer(performers: (lists.recordings + lists.partial).flatMap(\.recording.performerNames))
        }
    }

    @ViewBuilder private var recordingsTab: some View {
        let lists = lists
        let tipRow = (lists.recordings + lists.partial).first?.id
        if !lists.recordings.isEmpty || lists.partial.isEmpty {
            recordingsSection(
                "Recordings", rows: lists.recordings, footnote: lists.partial.isEmpty, tipRow: tipRow)
        }
        if !lists.partial.isEmpty {
            recordingsSection("Partial recordings", rows: lists.partial, footnote: true, tipRow: tipRow)
        }
    }

    private func plays(_ recording: WorkIndex.Recording) -> Bool {
        guard let item = model.playback.item else { return false }
        return item.work.id == work.id && item.recording.id == recording.id
    }

    /// The footnote closes the last list only, so it appears once. The tip stands at the first row of the page.
    @ViewBuilder private func recordingsSection(
        _ title: String, rows: [RecordingOrder.Row], footnote: Bool, tipRow: RecordingOrder.Row.ID?
    ) -> some View {
        let dimming = model.rowDimming
        Section {
            CountedHeading(title, count: rows.count)
            ForEach(rows) { row in
                let recording = row.recording
                let isPlaying = plays(recording)
                let page = Page.recording(work: work.id, recording: recording.id)
                NavigationLink(value: page) {
                    RecordingRow(
                        recording: recording, isFavourite: row.isFavourite, reason: row.reason,
                        isPlaying: isPlaying
                    )
                    .rowDimmed(dimming.dims(page))
                }
                .tip(row.id == tipRow ? .recording : nil, aboveLimit: tabsBottom)
                // The row draws its own trailing control on the top edge (specimen `.row.top`).
                .navigationLinkIndicatorVisibility(.hidden)
                // Tint identifies the playing recording while the listener browses.
                .playingRow(isPlaying)
                .itemActions(.recording(recording, of: work, order: model.recordingOrder))
                .accessibilityIdentifier("recording")
                .itemSeparator(first: row.id == rows.first?.id, last: row.id == rows.last?.id)
            }
            if footnote {
                Text("Favourite recordings come first. Then the newest.")
                    .typeStyle(Layout.footnote)
                    .foregroundStyle(Palette.textSecondary)
                    .listRowSeparator(.hidden)
                    .pageEdges(top: Layout.workFootTop + Layout.footTop)
            }
        }
    }
}

/// Under the title: the composer as a link, when the work was composed, and what the tracks add to the title.
private struct WorkHeader: View {
    @Environment(AppModel.self) private var model
    let work: WorkIndex.Work
    @ScaledMetric(space: .inGroup) private var gap: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: gap) {
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                PersonPageLink(page: .composer(work.composer), disclosure: false) {
                    Text(work.composer)
                }
                .buttonStyle(.plain)
                .linkStyle()
                .accessibilityIdentifier("work-composer")
                if work.isTagged {
                    composed
                }
            }
            .typeStyle(.subheadline)
            if !work.context.isEmpty {
                Text(work.context)
                    .typeStyle(.subheadline)
                    .foregroundStyle(Palette.textSecondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// When the work was composed, as plain text.
    private var composed: some View {
        let enrichment = model.enrichment
        let text =
            if let composed = enrichment.composed(work) {
                composed.span.text
            } else {
                enrichment.isRunning ? "…" : L("unknown")
            }
        return Text(", composed\u{00A0}\(text)")
            .foregroundStyle(Palette.textSecondary)
            .accessibilityIdentifier("composed")
    }
}

/// A recording on the work page: the principal names first, then the ensembles and other names, then the facts in
/// prose. No role labels, and no truncation: a long name wraps.
private struct RecordingRow: View {
    let recording: WorkIndex.Recording
    let isFavourite: Bool
    let reason: String?
    let isPlaying: Bool
    @Environment(AppModel.self) private var model
    @ScaledMetric(relativeTo: .body) private var cover = Layout.rowCover
    @ScaledMetric(space: .inGroup) private var gap: CGFloat
    @ScaledMetric(relativeTo: .body) private var fermataGap = Layout.fermataGap * TypeStyle.body.size

    /// The conductor and soloists tell recordings apart. Without them the ensembles lead.
    private var lead: [String] {
        let people = recording.principalNames.filter { $0.kind != .ensemble }
        return (people.isEmpty ? recording.principalNames : people).flatMap(\.names)
    }

    private var rest: [String] {
        let people = recording.principalNames.filter { $0.kind != .ensemble }
        let ensembles = people.isEmpty ? [] : recording.principalNames.filter { $0.kind == .ensemble }
        return (ensembles + recording.otherNames).flatMap(\.names)
    }

    var body: some View {
        HStack(alignment: .top, spacing: Layout.rowGap) {
            CoverImage(song: recording.songs.first, points: cover)
                .frame(width: cover, height: cover)
                .clipShape(.rect(cornerRadius: Layout.coverCorner))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: gap) {
                title
                if !rest.isEmpty {
                    Text(Roles.Line.list(rest))
                        .typeStyle(.subheadline)
                        .ink()
                }
                Text(recording.facts())
                    .typeStyle(.subheadline)
                    .foregroundStyle(Palette.textSecondary)
                if let reason {
                    Text(reason).typeStyle(.footnote).foregroundStyle(Palette.textSecondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            // Every row keeps the room of the round button, so the playing row tints in place and its text does not
            // rewrap.
            Group {
                if isPlaying {
                    slot
                } else {
                    DisclosureArrow()
                        .accessibilityHidden(true)
                }
            }
            .frame(width: Layout.roundButton, alignment: .trailing)
        }
    }

    private var title: some View {
        HStack(alignment: .firstTextBaseline, spacing: fermataGap) {
            Text(lead.isEmpty ? recording.album : Roles.Line.list(lead))
                .ink()
                .fixedSize(horizontal: false, vertical: true)
            if isFavourite {
                FermataMark(isSet: true)
            }
        }
    }

    /// The round button of the playing row pauses and resumes it, so the listener need not leave the page.
    private var slot: some View {
        let player = model.playback
        let action = PlayAction(isCurrent: true, isPaused: player.isPaused)
        return Button {
            player.togglePause()
        } label: {
            RoundPlayLabel(action: action)
                .contentShape(.rect.inset(by: (Layout.roundButton - Measure.hitTarget) / 2))
                // The button must not make the row taller than its text (specimen `.row .round`).
                .padding(.vertical, Layout.roundInRow)
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(LocalizedStringKey(action.word()))
        .accessibilityIdentifier("recording-slot")
    }
}
