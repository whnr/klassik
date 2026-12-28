import SwiftUI

/// The page of a recording or album, and the content of the player overlay: the header holds what every
/// track shares, and a row holds what differs. Only the overlay is the player. It alone shows the playing
/// row with its playback bar, and the next queue item at its end.
struct RecordingView: View {
    @Environment(AppModel.self) private var model
    @Environment(AppNavigator.self) private var navigator
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let work: WorkIndex.Work
    let recording: WorkIndex.Recording
    /// Set on the album page, which lists the tracks of the album.
    var album: WorkIndex.Album?
    var isOverlay = false
    /// The drag that the heading of the player takes to close it. Set on the overlay only.
    var closeDrag: PlayerCloseDrag?
    /// The rows that the listener opened, by track position.
    @State private var opened: Set<Int> = []
    @State private var spell = QuietSpell()
    /// The note that the listener writes in the playing row. It stays while the listener scrubs.
    @State private var draft: NoteDraft?
    /// The notes that the listener deleted on this page, until their Undo runs out.
    @State private var removed = RemovedNotes()
    /// Where the notes of each row live, by track position.
    @State private var places: [NotePlace?] = []
    /// True while a drag that began with the rows at the top runs. Only such a drag closes the player.
    @State private var dragFromTop = false

    private var isPlayingThis: Bool { model.playback.recording?.id == recording.id }

    private var cannotPlay: Bool { model.offline.isOffline && !model.onThisIPhone.hasAny(recording) }

    /// The whole album, if it holds more than this recording.
    private var wholeAlbum: QueueItem? {
        guard !recording.isAlbum, let key = recording.songs.first?.albumKey,
            let whole = model.library.album(key), whole.tracks.count > recording.songs.count
        else { return nil }
        return whole.item
    }

    var body: some View {
        let player = model.playback
        let page = PlayerPage(recording: recording)
        let dimmed = model.rowDimming.dimmedTracks(of: recording)
        let labels = recording.rowLabels(on: album, numbering: player.movementNumbering)
        ScrollViewReader { proxy in
            PageList {
                Section {
                    hero(page)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                    if isPlayingThis, let error = player.error {
                        Label(error, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(Palette.textPrimary)
                            .listRowSeparator(.hidden)
                    }
                }

                if let album, album.showsWorkHeadings {
                    ForEach(album.blocks) { block in
                        let range = block.start..<block.start + block.tracks.count
                        let widest = MovementTitle.widestNumber(of: labels[range])
                        Section {
                            heading(of: block)
                                .pageSectionHeader(true)
                            ForEach(Array(block.tracks.enumerated()), id: \.element.id) { offset, song in
                                movementRow(
                                    song, at: block.start + offset, page: page,
                                    label: labels[block.start + offset], widestNumber: widest,
                                    isDimmed: dimmed.contains(song.id),
                                    first: offset == 0, last: offset == block.tracks.count - 1
                                )
                            }
                        }
                    }
                } else {
                    // The rows follow the header with no heading.
                    let widest = MovementTitle.widestNumber(of: labels)
                    Section {
                        ForEach(Array(recording.songs.enumerated()), id: \.element.id) { index, song in
                            movementRow(
                                song, at: index, page: page, label: labels[index], widestNumber: widest,
                                isDimmed: dimmed.contains(song.id),
                                first: index == 0, last: index == recording.songs.count - 1)
                        }
                    }
                }

                if isOverlay { tail }
            }
            // A finger on the page, or a scroll that it started, holds the rows. The spell begins when the page is still.
            // A scroll by the app itself is not a touch. The list has no tap gesture of its own, so row controls keep their
            // taps. Each control touches the spell itself.
            .onScrollPhaseChange { old, phase, context in
                spell.touching(phase == .tracking || phase == .interacting || phase == .decelerating)
                // A drag that starts at the top and pulls past it closes the player, as a system sheet closes. A
                // drag that scrolls up to the top only bounces. The rubber band halves the drag, so 60 points of
                // pull ask for about 120 points of finger travel, the travel that closes the player at its handle.
                let pull = -(context.geometry.contentOffset.y + context.geometry.contentInsets.top)
                if phase == .interacting, old != .interacting { dragFromTop = pull >= -1 }
                if isOverlay, dragFromTop, old == .interacting, phase != .interacting, pull > 60 {
                    // The player leaves downwards. Apple does not document which way the velocity counts as positive.
                    closeDrag?.close(abs(context.velocity?.dy ?? 0))
                }
            }
            .onChange(of: model.isScrubbing) { _, scrubbing in spell.hold(scrubbing) }
            .onChange(of: draft != nil) { _, writing in spell.writing(writing) }
            // An open tip stands at a row, so the rows stay still until it closes.
            .onChange(of: model.tips.open != nil) { _, isOpen in spell.hold(isOpen) }
            // A deleted note offers Undo for a few seconds.
            .task(id: removed.deletes) {
                guard removed.latest != nil else { return }
                try? await Task.sleep(for: UndoBanner.stay)
                if !Task.isCancelled { removed.clear() }
            }
            .safeAreaInset(edge: .bottom) {
                ZStack {
                    if removed.latest != nil {
                        UndoBanner {
                            guard let gone = removed.takeLatest() else { return }
                            model.notes.restore(gone.note, at: gone.place)
                        }
                        .transition(.opacity)
                    }
                }
                .motion(.inPlace, value: removed.latest != nil)
            }
            // Each second, after a quiet spell, the player brings the playing row back.
            .task(id: isOverlay && isPlayingThis) {
                guard isOverlay, isPlayingThis else { return }
                // Opening the player counts as a touch, so its header shows for one spell.
                spell.touch()
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(1))
                    guard let movement = player.movement, recording.songs.indices.contains(movement),
                        spell.follow()
                    else { continue }
                    Motion.scroll(reduceMotion: reduceMotion) {
                        proxy.scrollTo(recording.songs[movement].id, anchor: UnitPoint(x: 0.5, y: 0.2))
                    }
                }
            }
            // The bar moves from row to row in one motion, so the rows do not jump when a movement starts.
            .animation(
                Motion.inPlace.animation(reduceMotion: reduceMotion), value: isPlayingThis ? player.movement : nil)
        }
        // A name in the header or in a row opens its page in the place below, also from the overlay.
        .environment(
            \.openURL,
            OpenURLAction { url in
                guard let target = PageLink.page(url) else { return .systemAction }
                follow(target)
                return .handled
            }
        )
        // The hero draws the title, so the list draws no heading. The bar keeps the name for Back and VoiceOver.
        .environment(\.pageHeading, "")
        .navigationTitle(isOverlay ? "" : work.title)
        .navigationBarTitleDisplayMode(.inline)
        // The specimen page has no settings rows. The queue, the download, the tags and the notes file are in the page
        // menu.
        .toolbar {
            if !isOverlay {
                ToolbarItem(placement: .topBarTrailing) {
                    PageMenuButton(
                        target: PageMenuTarget(
                            kind: recording.isAlbum ? .album : .recording,
                            item: QueueItem(work: work, recording: recording), album: album),
                        notes: true)
                }
            }
        }
        .onAppear { model.sweep.prefer(performers: recording.performerNames) }
        .task(id: placesKey) { places = NotePlace.places(in: recording, index: model.library.index) }
    }

    /// Changes when a sync or a new classical filter can move a track to another recording.
    private var placesKey: String {
        "\(recording.id)|\(model.library.classical.count)|\(model.library.syncedAt?.timeIntervalSince1970 ?? 0)"
    }

    /// The favourite of the page: the album on an album page, else the recording (ADR 0013).
    private var favourite: FavouriteHeading? {
        let order = model.recordingOrder
        guard let target = recording.isAlbum ? recording.albumTarget : order.target(of: recording, in: work)
        else { return nil }
        return FavouriteHeading(
            isSet: order.isFavourite(target), action: { order.toggleAtOnce(target) },
            identifier: recording.isAlbum ? "favourite-album" : "favourite-recording")
    }

    @ViewBuilder private var heroTitle: some View {
        if let favourite {
            FavouriteTitle(
                title: work.title, isSet: favourite.isSet, action: favourite.action, textIdentifier: "player-title"
            )
            .accessibilityIdentifier(favourite.identifier)
        } else {
            Text(work.title).typeStyle(Layout.pageTitle).ink()
                .accessibilityIdentifier("player-title")
        }
    }

    /// The end of the player: the next queue item, or where the queue ends.
    @ViewBuilder private var tail: some View {
        let player = model.playback
        switch PlayerTail(isPlaying: isPlayingThis, upNext: player.upNext.map(\.id)) {
        case .next:
            if let next = player.upNext.first {
                Section {
                    SectionHeading("Next")
                    Button {
                        player.nextItem()
                    } label: {
                        NextItemRow(item: next)
                            .rowDimmed(model.offline.isOffline && !model.onThisIPhone.hasAny(next.recording))
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("up-next")
                    .pageRow()
                }
            }
        case .endsHere:
            Section {
                SectionHeading("Next")
                Text("The queue ends here.")
                    .typeStyle(.body)
                    .foregroundStyle(Palette.textSecondary)
                    .frame(maxWidth: .infinity, minHeight: Measure.hitTarget, alignment: .leading)
                    .pageRow()
                    .accessibilityIdentifier("up-next-end")
            }
        case .nothing:
            EmptyView()
        }
    }

    /// The player is the overlay only. The page of the playing item shows no playing row.
    private var showsPlayer: Bool { isOverlay && isPlayingThis }

    /// The cover, the title, then what every track shares in centred lines, the facts and the Play buttons. Names with a page are links.
    @ViewBuilder private func hero(_ page: PlayerPage) -> some View {
        let content = heroContent(page)
        if let drag = closeDrag {
            // The zone covers the cover, the title, the subtitle and the names. The links in it keep their taps: the
            // pan begins only after a downward move.
            content.contentShape(.rect).gesture(drag.heroGesture)
        } else {
            content
        }
    }

    private func heroContent(_ page: PlayerPage) -> some View {
        VStack(spacing: Layout.heroGap) {
            heading()
            if let composer = page.composer {
                RoleLines(
                    lines: [Roles.Line(kind: .unlabelled, label: "", names: [composer])], alignment: .center,
                    style: .subheadline,
                    link: { _, name in model.library.index.composer(named: name) == nil ? nil : .composer(name) }
                )
                .ink()
                .accessibilityIdentifier("hero-composer")
            }
            RoleLines(lines: page.header, alignment: .center, style: .subheadline, link: headerLink)
                .ink()
                .accessibilityIdentifier("hero-roles")
            if !page.facts.isEmpty {
                Text(page.facts)
                    .typeStyle(.subheadline)
                    .foregroundStyle(Palette.textSecondary)
                    .padding(.top, Layout.heroFactsTop)
                    .accessibilityIdentifier("hero-facts")
            }
            actions
        }
        .multilineTextAlignment(.center)
        .keepsEveryLine()
        .frame(maxWidth: .infinity)
    }

    /// The cover and the title.
    @ViewBuilder private func heading() -> some View {
        CoverImage(
            song: isPlayingThis ? model.playback.coverSong : recording.songs.first,
            points: Layout.bigCover, playback: isPlayingThis, opensWhole: true
        )
        .frame(width: Layout.bigCover, height: Layout.bigCover)
        .clipShape(.rect(cornerRadius: Layout.bigCoverCorner))
        .accessibilityLabel("Cover")
        .accessibilityIdentifier("hero-cover")
        .padding(.bottom, Layout.bigCoverBottom)
        heroTitle
            .accessibilityAddTraits(.isHeader)
    }

    /// The album line opens the album; a performer with a page opens it.
    private func headerLink(_ line: Roles.Line, _ name: String) -> Page? {
        if line.kind == .other, line.label == "album" {
            guard let key = recording.songs.first?.albumKey, model.library.album(key) != nil else { return nil }
            return .album(key)
        }
        return model.library.index.performer(named: name) == nil ? nil : .performer(name)
    }

    /// A name in a row opens its page as in the header.
    private func rowLink(_ line: Roles.Line, _ name: String) -> Page? {
        if line.kind == .other, line.label == PlayerPage.composerLabel {
            return model.library.index.composer(named: name) == nil ? nil : .composer(name)
        }
        return model.library.index.performer(named: name) == nil ? nil : .performer(name)
    }

    /// A link of the overlay opens in the place below and closes the player. The player never owns a page stack.
    private func follow(_ target: Page) {
        let place = navigator.selection
        if isOverlay { navigator.closePlayer() }
        Task {
            // A person page waits for its local picture, as every person link does.
            await model.preparePortrait(for: target)
            navigator.open(target, in: place)
        }
    }

    /// Play and Play Album while the item does not play. While it plays, the page offers the player.
    /// The overlay shows neither.
    @ViewBuilder private var actions: some View {
        let player = model.playback
        if !isPlayingThis {
            // Play is the accent capsule; Play Album is muted beside it.
            HStack(spacing: Layout.buttonRowGap) {
                Button {
                    play(from: 0)
                } label: {
                    CapsuleLabel(title: "Play", systemImage: "play.fill", filled: true)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("play-recording")
                .disabled(cannotPlay)
                .accessibilityHint(cannotPlay ? RowDimming.spoken : "")
                if let wholeAlbum {
                    // The playing album pauses and resumes, so the button says that.
                    let playsAlbum = player.recording?.id == wholeAlbum.recording.id
                    let title = playsAlbum ? (player.isPaused ? L("Resume Album") : L("Pause Album")) : L("Play Album")
                    Button {
                        spell.touch()
                        player.play(wholeAlbum)
                    } label: {
                        CapsuleLabel(
                            title: title,
                            systemImage: playsAlbum && !player.isPaused ? "pause.fill" : "play.fill",
                            filled: false)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("play-album")
                    .disabled(
                        !playsAlbum && model.offline.isOffline && !model.onThisIPhone.hasAny(wholeAlbum.recording))
                }
            }
            .padding(.top, Layout.buttonRowTop)
            if cannotPlay {
                OfflinePlaybackReason(style: Layout.heroOfflineReason)
                    .padding(.top, Layout.offlineReasonTop)
            }
        } else if !isOverlay {
            Button {
                navigator.openPlayer()
            } label: {
                CapsuleLabel(title: "Show the player", systemImage: nil, filled: true)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("show-player")
            .modifier(ShareOfWidth(share: Layout.showPlayerShare))
            .padding(.top, Layout.showPlayerTop)
        }
    }

    /// A player link belongs to the place below the overlay. The player never owns a page stack.
    @ViewBuilder private func pageLink<Label: View>(to page: Page, @ViewBuilder label: () -> Label) -> some View {
        if isOverlay {
            Button {
                navigator.open(page, in: navigator.selection)
                navigator.closePlayer()
            } label: {
                // A plain button takes touches on drawn content only; the whole row must take them.
                label().contentShape(.rect)
            }
            .buttonStyle(.plain)
        } else {
            NavigationLink(value: page) { label() }
        }
    }

    /// The work of a block opens its recording page, so the listener reaches the work from the disc.
    @ViewBuilder private func heading(of block: WorkIndex.Album.Block) -> some View {
        if let part = block.part {
            if let page = Page(albumPart: part, in: model.library) {
                pageLink(to: page) {
                    HStack {
                        SectionHeading(part.title)
                        Spacer()
                        if isOverlay {
                            Image(systemName: "chevron.right")
                                .foregroundStyle(Palette.textSecondary)
                                .accessibilityIdentifier("album-work-disclosure")
                        }
                    }
                }
                .accessibilityIdentifier("album-work")
            } else {
                SectionHeading(part.title)
            }
        }
    }

    /// One movement: its row, then the notes that the row shows as rows of their own, so that a swipe reaches each
    /// note, then, in the playing row, the control that adds a note.
    @ViewBuilder
    private func movementRow(
        _ song: Song, at index: Int, page: PlayerPage, label: MovementLabel, widestNumber: String?, isDimmed: Bool,
        first: Bool, last: Bool
    ) -> some View {
        let place = places.indices.contains(index) ? places[index] : nil
        let notes = place.map { model.notes.notes(at: $0) } ?? []
        let isPlaying = showsPlayer && model.playback.movement == index
        let isCurrent = isPlayingThis && !isOverlay && model.playback.movement == index
        let shown = isPlaying || opened.contains(index) ? notes : []
        let adds = isPlaying && place != nil
        MovementRow(
            song: song, movement: label, widestNumber: widestNumber,
            names: page.differing.indices.contains(index) ? page.differing[index] : [],
            link: rowLink,
            notes: notes,
            draft: draft?.row == index ? draft : nil,
            isPlaying: isPlaying,
            isCurrent: isCurrent,
            isOpen: opened.contains(index),
            isDimmed: isDimmed,
            toggle: {
                spell.touch()
                withAnimation(Motion.open.animation(reduceMotion: reduceMotion)) {
                    if opened.contains(index) { opened.remove(index) } else { opened.insert(index) }
                }
            },
            play: { play(from: index) },
            touch: { spell.touch() },
            jump: { note, plays in jump(to: note, row: index, plays: plays) }
        )
        .playingRow(isCurrent)
        .id(song.id)
        .itemSeparator(first: first, last: last || !shown.isEmpty || adds)
        if let place {
            ForEach(shown) { note in
                let closes = note.id == shown.last?.id && !adds
                NoteRow(
                    note: note, row: index, canMark: isPlaying,
                    draft: $draft,
                    elapsed: elapsed,
                    save: { model.notes.save($0, at: place) },
                    touching: { spell.touchingNote($0) },
                    jump: { plays in jump(to: note, row: index, plays: plays) },
                    delete: {
                        spell.touch()
                        if model.notes.remove(note, at: place) { removed.add(note, at: place) }
                    }
                )
                // Two notes stand one note gap apart; the last one ends the movement with the row inset.
                .pageEdges(top: Layout.noteRowPadding, bottom: closes ? Layout.rowPadding : Layout.noteRowPadding)
                .playingRow(isCurrent)
                .itemSeparator(first: true, last: note.id != shown.last?.id || adds || last)
            }
            if adds {
                NoteEditor(
                    draft: $draft,
                    row: index, place: place, elapsed: elapsed, rule: !last
                )
                .pageEdges(top: Layout.noteRowPadding, bottom: Layout.rowPadding)
                .playingRow(isCurrent)
                .itemSeparator(first: true, last: true)
            }
        }
    }

    /// The playing time of the playing movement.
    private func elapsed() -> Double { model.playback.progress?.elapsed ?? model.playback.position }

    private func play(from index: Int) {
        spell.touch()
        opened.removeAll()
        model.playback.play(QueueItem(work: work, recording: recording), from: index)
    }

    /// A tap on a note mark moves to its time; a tap on the time in a note row also plays. A note of a page that
    /// does not play starts that page there.
    private func jump(to note: ListeningNote, row: Int, plays: Bool) {
        spell.touch()
        let player = model.playback
        if isPlayingThis && !plays {
            player.seek(movement: row, to: note.at)
        } else {
            player.play(QueueItem(work: work, recording: recording), from: row, at: note.at)
        }
    }
}

/// Proposes a share of the offered width to its one subview and centres it (specimen `width: 60%`).
private struct ShareOfWidth: ViewModifier {
    let share: CGFloat

    func body(content: Content) -> some View {
        Share(share: share) { content }
    }

    private struct Share: SwiftUI.Layout {
        let share: CGFloat

        func sizeThatFits(proposal: ProposedViewSize, subviews: LayoutSubviews, cache: inout ()) -> CGSize {
            guard let view = subviews.first else { return .zero }
            let width = proposal.width.map { $0 * share }
            let size = view.sizeThatFits(ProposedViewSize(width: width, height: nil))
            return CGSize(width: proposal.width ?? size.width, height: size.height)
        }

        func placeSubviews(
            in bounds: CGRect, proposal: ProposedViewSize, subviews: LayoutSubviews, cache: inout ()
        ) {
            subviews.first?.place(
                at: CGPoint(x: bounds.midX, y: bounds.minY), anchor: .top,
                proposal: ProposedViewSize(width: bounds.width * share, height: nil))
        }
    }
}

/// The row of the next queue item at the end of the player. It shows the cover, title and album.
/// A tap on the row skips to the item at once; the row itself only shows what comes.
private struct NextItemRow: View {
    let item: QueueItem

    var body: some View {
        HStack(spacing: Space.m.points) {
            CoverImage(song: item.recording.songs.first, points: Measure.coverRow)
                .frame(width: Measure.coverRow, height: Measure.coverRow)
                .clipShape(.rect(cornerRadius: Radius.s))
            VStack(alignment: .leading, spacing: Space.inGroup.points) {
                Text(item.work.title)
                    .typeStyle(.body)
                    .foregroundStyle(Palette.textPrimary)
                if !item.recording.album.isEmpty {
                    Text(item.recording.album)
                        .typeStyle(.subheadline)
                        .foregroundStyle(Palette.textSecondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minHeight: Measure.hitTarget)
        .keepsEveryLine()
        .accessibilityElement(children: .combine)
    }
}
