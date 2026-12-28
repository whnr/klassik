import SwiftUI

/// One movement or track. A row that does not play has a faint play button at its trailing edge. It opens only when
/// it holds names that differ from the header or listening notes, and then shows the disclosure chevron. The playing
/// row stays open, holds the only playback bar and takes a new note.
struct MovementRow: View {
    @Environment(AppModel.self) private var model
    let song: Song
    let movement: MovementLabel
    /// The widest movement number of the work, which sets the width of the number column.
    let widestNumber: String?
    /// The names that differ from the header.
    let names: [Roles.Line]
    /// The page of a name, if it has one.
    let link: (Roles.Line, String) -> Page?
    let notes: [ListeningNote]
    /// The note that the listener writes in this row, shown as a draft mark on the bar.
    let draft: NoteDraft?
    let isPlaying: Bool
    /// The movement that plays while the page shows the recording: it keeps its row and its button pauses it.
    let isCurrent: Bool
    let isOpen: Bool
    /// Offline, the recording of the movement is not on this iPhone.
    let isDimmed: Bool
    let toggle: () -> Void
    let play: () -> Void
    let touch: () -> Void
    /// Moves to a note; true also plays.
    let jump: (ListeningNote, Bool) -> Void
    @ScaledMetric(space: .m) private var gap: CGFloat

    private var hasNames: Bool { names.contains { !$0.names.isEmpty } }
    private var opens: Bool { hasNames || !notes.isEmpty }
    private var spokenTitle: String { isDimmed ? "\(movement.inline), \(RowDimming.spoken)" : movement.inline }

    var body: some View {
        if isPlaying {
            playing
        } else {
            VStack(alignment: .leading, spacing: gap) {
                HStack {
                    head.rowInkDimmed(isDimmed)
                    playButton
                }
                if opens && isOpen {
                    if hasNames {
                        RoleLines(lines: names, style: .subheadline, link: link)
                            .ink()
                            .rowInkDimmed(isDimmed)
                    }
                }
            }
        }
    }

    /// The title and the duration. A row with nothing to show is plain text, so a tap does nothing.
    @ViewBuilder private var head: some View {
        if opens {
            Button(action: toggle) { label }
                .buttonStyle(.still)
                .accessibilityHint(hint)
        } else {
            label
        }
    }

    private var hint: String {
        switch (isOpen, hasNames, notes.isEmpty) {
        case (true, true, true): return L("Hides the names")
        case (true, true, false): return L("Hides the names and notes")
        case (true, false, _): return L("Hides the notes")
        case (false, true, true): return L("Shows the names")
        case (false, true, false): return L("Shows the names and notes")
        case (false, false, _): return L("Shows the notes")
        }
    }

    private var label: some View {
        HStack {
            MovementTitle(label: movement, widestNumber: widestNumber, style: .body, spoken: spokenTitle)
            if let duration = song.duration {
                Text(Duration.seconds(duration).localizedTime(.minuteSecond))
                    .foregroundStyle(Palette.textSecondary)
            }
            if opens {
                Image(systemName: "chevron.right")
                    .typeStyle(.footnote)
                    .fontWeight(.semibold)
                    .foregroundStyle(Palette.tint)
                    .rotationEffect(.degrees(isOpen ? 90 : 0))
                    .accessibilityHidden(true)
            }
        }
        .contentShape(.rect)
    }

    private var playButton: some View {
        let player = model.playback
        let pauses = isCurrent && !player.isPaused
        return Button {
            if isCurrent { player.togglePause() } else { play() }
        } label: {
            Image(systemName: pauses ? "pause.fill" : "play.fill")
                .typeStyle(.caption1)
                .foregroundStyle(isCurrent ? Palette.tint : Palette.textSecondary)
                .frame(width: Layout.roundButton, height: Layout.roundButton)
                .background(Palette.fillQuiet, in: .circle)
                // The circle, not its hit frame, ends on the page edge, as the specimen `.round` does.
                .frame(width: Measure.hitTarget, height: Measure.hitTarget, alignment: .trailing)
                .contentShape(.rect)
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(isCurrent ? (player.isPaused ? "Resume" : "Pause") : "Play from here")
        .accessibilityIdentifier(isCurrent ? "movement-slot" : "play-movement")
        .disabled(isDimmed && !isCurrent)
        .accessibilityHint(isDimmed ? RowDimming.spoken : "")
    }

    /// The playing row: its title, the names that differ, the playback bar with the note marks and the controls.
    /// Its notes and the control that adds a note follow as rows of their own.
    private var playing: some View {
        let player = model.playback
        return VStack(alignment: .leading, spacing: gap) {
            // The bold title marks the playing row. VoiceOver hears it too.
            MovementTitle(
                label: movement, widestNumber: widestNumber, style: .headline, spoken: L("Now playing, \(spokenTitle)")
            )
            .rowInkDimmed(isDimmed)
            RoleLines(lines: names, style: .subheadline, link: link)
                .ink()
            PlaybackProgress(player: player, notes: notes, draft: draft, jump: { jump($0, false) })
            PlayerControls(player: player, touch: touch)
        }
        .accessibilityIdentifier("movement")
    }
}

/// The title of a movement row. A long title wraps into plain left-aligned lines and never ends in an ellipsis, also
/// while the row opens or starts to play.
///
/// The movement number stands in a column of its own before the name, so a long name wraps under the name. Only the
/// name makes room for the column. Everything else in the row keeps its full width.
struct MovementTitle: View {
    let label: MovementLabel
    /// The widest movement number of the work. Nil when no row of the work has a number: then no column shows.
    let widestNumber: String?
    let style: TypeStyle
    /// The number and the name are one element, so VoiceOver reads them together and its focus covers both.
    let spoken: String

    var body: some View {
        if let widestNumber {
            HStack(alignment: .firstTextBaseline, spacing: Layout.movementNumberGap) {
                Text(verbatim: widestNumber)
                    .hidden()
                    .overlay(alignment: .trailingFirstTextBaseline) { Text(verbatim: label.number ?? "") }
                    .monospacedDigit()
                    // One weight for every row, so the column keeps its width when a movement starts to play.
                    .typeStyle(.body)
                    .foregroundStyle(Palette.textSecondary)
                    .fixedSize()
                name
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(spoken)
            .accessibilityAddTraits(.isStaticText)
        } else {
            // A container around a single text shows that text twice in the accessibility tree.
            name.accessibilityLabel(spoken)
        }
    }

    private var name: some View {
        Text(label.name)
            .typeStyle(style)
            .ink()
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The number that takes the most room. "VIII" is wider than "XII", so the count of letters does not tell.
    static func widestNumber(of labels: some Sequence<MovementLabel>) -> String? {
        let font = UIFont.monospacedDigitSystemFont(ofSize: TypeStyle.body.size, weight: .regular)
        let widths = Set(labels.compactMap(\.number)).map { number in
            (number: number, width: (number as NSString).size(withAttributes: [.font: font]).width)
        }
        return widths.max { $0.width < $1.width }?.number
    }
}

/// A button that does not dim its label while a finger is down. A row that opens must not flash its duration.
struct StillButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
    }
}

extension ButtonStyle where Self == StillButtonStyle {
    static var still: StillButtonStyle { StillButtonStyle() }
}
