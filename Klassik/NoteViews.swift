import SwiftUI

/// The one toast of the app: a contrasting pill that offers Undo after a note is deleted. It sits centred in the
/// content area beside the timeline, above the tab bar, and its message and action share one font size.
/// css: specimen.css .toast | .toast .box
struct UndoBanner: View {
    /// How long Undo is offered after the last delete. The UI walk holds it with `-holdUndo`: a slow runner needs
    /// longer than the toast stays to tap two Undos.
    static var stay: Duration {
        #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-holdUndo") { return .seconds(60) }
        #endif
        return .seconds(6)
    }

    let undo: () -> Void
    @ScaledMetric(space: .m) private var gap: CGFloat
    @ScaledMetric(space: .l) private var side: CGFloat

    var body: some View {
        HStack(spacing: gap) {
            Text("Note deleted")
            Button("Undo", action: undo)
                .fontWeight(.semibold)
                .buttonStyle(.borderless)
                .foregroundStyle(Palette.backgroundPage)
                .accessibilityIdentifier("undo-note")
        }
        .typeStyle(.subheadline)
        .foregroundStyle(Palette.backgroundPage)
        .padding(.vertical, gap)
        .padding(.horizontal, side)
        .background(Palette.textPrimary, in: .capsule)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("note-deleted")
        .frame(maxWidth: .infinity)
        .pagePadding()
        .padding(.bottom, gap)
    }
}

/// One note, earliest first, as a row of its own, so that a swipe reaches it. The time is a prefix in the tint: a
/// tap on it moves there and plays. A tap on the text edits the note in place. A swipe deletes it; Undo follows.
struct NoteRow: View {
    let note: ListeningNote
    let row: Int
    /// True in the playing row: only there can the listener set a time from the playing time.
    let canMark: Bool
    @Binding var draft: NoteDraft?
    let elapsed: () -> Double
    let save: (NoteDraft) -> Bool
    let touching: (Bool) -> Void
    let jump: (Bool) -> Void
    let delete: () -> Void
    @ScaledMetric(space: .s) private var gap: CGFloat

    var body: some View {
        if let current = draft, current.row == row, current.editing == note.id {
            // A container keeps the identifiers of its controls inside the row's identifier.
            NoteDraftForm(draft: $draft, canMark: canMark, elapsed: elapsed, save: save)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("note-editor")
        } else {
            HStack(alignment: .firstTextBaseline, spacing: gap) {
                Button(ListeningNotes.time(of: note)) { jump(true) }
                    .monospacedDigit()
                    .linkStyle()
                    .accessibilityLabel("Play from \(ListeningNotes.time(of: note))")
                    .accessibilityIdentifier("note-time")
                Button {
                    draft = NoteDraft.opening(note, row: row, over: draft)
                } label: {
                    Text(note.text)
                        .ink()
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(.rect)
                }
                .accessibilityHint("Edits the note")
                .accessibilityIdentifier("note-text")
            }
            .buttonStyle(.borderless)
            .typeStyle(Layout.noteText)
            .frame(minHeight: Layout.noteLineHeight, alignment: .top)
            // A horizontal swipe is no scroll, so the scroll phase misses it. A SwiftUI drag on the row would compete
            // with the swipe, so the touch is watched from UIKit.
            .background(RowTouch(changed: touching))
            .onDisappear { touching(false) }
            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                Button("Delete", systemImage: "trash", role: .destructive, action: delete)
            }
        }
    }
}

/// Reports a finger on the list row that holds it. The watcher only observes: row buttons and the swipe keep their touches.
private struct RowTouch: UIViewRepresentable {
    let changed: (Bool) -> Void

    func makeUIView(context: Context) -> Probe { Probe() }
    func updateUIView(_ view: Probe, context: Context) { view.changed = changed }

    final class Probe: UIView {
        var changed: (Bool) -> Void = { _ in }
        private var watch: UILongPressGestureRecognizer?
        private let both = Together()

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if let watch { watch.view?.removeGestureRecognizer(watch) }
            watch = nil
            var up = superview
            while let view = up, !(view is UICollectionViewCell) { up = view.superview }
            guard window != nil, let cell = up else { return }
            let press = UILongPressGestureRecognizer(target: self, action: #selector(pressed))
            press.minimumPressDuration = 0
            press.allowableMovement = .greatestFiniteMagnitude
            press.cancelsTouchesInView = false
            press.delegate = both
            cell.addGestureRecognizer(press)
            watch = press
        }

        @objc private func pressed(_ press: UILongPressGestureRecognizer) {
            switch press.state {
            case .began: changed(true)
            case .ended, .cancelled: changed(false)
            default: break
            }
        }
    }

    final class Together: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
        ) -> Bool { true }
    }
}

/// "Add a note here", then the new note in the row: never a modal. The note stays open until Save or Return,
/// so the listener can scrub the bar or the timeline to find the end.
struct NoteEditor: View {
    @Binding var draft: NoteDraft?
    let row: Int
    let place: NotePlace
    /// The playing time of the row.
    let elapsed: () -> Double
    /// The row ends with a hairline above the next movement.
    let rule: Bool
    @Environment(AppModel.self) private var model

    var body: some View {
        // A container keeps the identifiers of its controls inside the row's identifier.
        VStack(alignment: .leading, spacing: 0) {
            editor
                .frame(maxWidth: .infinity, alignment: .leading)
            if rule {
                Divider().overlay(Palette.separator).padding(.top, Layout.rowPadding)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("note-editor")
    }

    @ViewBuilder private var editor: some View {
        if let current = draft, current.row == row, current.editing == nil {
            NoteDraftForm(
                draft: $draft, canMark: true, elapsed: elapsed, save: { model.notes.save($0, at: place) })
        } else {
            Button("Add a note here") { draft = NoteDraft(row: row, at: elapsed()) }
                .typeStyle(Layout.noteText)
                .frame(minHeight: Layout.noteLineHeight, alignment: .top)
                .linkStyle()
                .buttonStyle(.borderless)
                // One note is open at a time, in any row: Save or Cancel it first.
                .disabled(draft != nil)
                .accessibilityIdentifier("add-note")
                .tip(.addNote, when: draft == nil)
        }
    }
}

/// The open note: its time, its text and its buttons. "Start here" and "End here" take the playing time, so they
/// show only in the playing row; the listener scrubs to find the second. New and edited notes share this layout.
private struct NoteDraftForm: View {
    @Environment(AppModel.self) private var model
    @Binding var draft: NoteDraft?
    let canMark: Bool
    let elapsed: () -> Double
    /// Keeps the draft. False when the device file refused it, and the draft stays open.
    let save: (NoteDraft) -> Bool
    @FocusState private var isWriting: Bool
    @ScaledMetric(space: .xs) private var lineGap: CGFloat
    @ScaledMetric(space: .s) private var gap: CGFloat

    var body: some View {
        if let current = draft {
            VStack(alignment: .leading, spacing: lineGap) {
                // Top alignment: an empty field reports a first baseline a line off, so a baseline alignment would
                // move the time when the first character comes. Both have the same font, so the tops share a baseline.
                HStack(alignment: .top, spacing: gap) {
                    Text(ListeningNotes.time(at: current.at, end: current.end))
                        .typeStyle(Layout.noteText)
                        .monospacedDigit()
                        .foregroundStyle(Palette.tint)
                        .accessibilityIdentifier("note-draft-time")
                    // The field has the font and the place of the note text and grows with its lines. Return saves.
                    TextField("Write the note", text: text, axis: .vertical)
                        .typeStyle(Layout.noteText)
                        .foregroundStyle(Palette.textPrimary)
                        .tint(Palette.tint)
                        .focused($isWriting)
                        .background(NoteKeyboard())
                        .submitLabel(.done)
                        .onSubmit(commit)
                        .overlay(alignment: .bottom) {
                            // The underline takes no room, so opening a note moves nothing.
                            Rectangle()
                                .fill(Palette.tint)
                                .frame(height: Layout.noteUnderline)
                                .offset(y: Layout.noteUnderline)
                        }
                        .accessibilityIdentifier("note-field")
                }
                .frame(minHeight: Layout.noteLineHeight, alignment: .top)
                // One row for new and edited notes: the marks lead, Cancel and Save trail. All four share one size
                // and one baseline. The labels never wrap.
                HStack(alignment: .firstTextBaseline, spacing: gap) {
                    actions(current)
                }
                .typeStyle(Layout.noteText)
                .buttonStyle(.borderless)
                .linkStyle()
                if let error = model.notes.error {
                    Text(error)
                        .typeStyle(.footnote)
                        .foregroundStyle(Palette.textSecondary)
                }
            }
        }
    }

    @ViewBuilder private func actions(_ current: NoteDraft) -> some View {
        if canMark {
            Button("Start here") { draft?.start(at: elapsed()) }
                .fixedSize()
                .accessibilityIdentifier("start-note")
            Button("End here") { draft?.end(at: elapsed()) }
                .fixedSize()
                .accessibilityIdentifier("end-note")
        }
        Spacer(minLength: 0)
        Button("Cancel") { draft = nil }
            .fixedSize()
            .accessibilityIdentifier("cancel-note")
        Button("Save", action: commit)
            .fontWeight(Layout.noteSaveWeight.weight)
            .fixedSize()
            .accessibilityIdentifier("save-note")
    }

    private var text: Binding<String> {
        Binding(
            get: { draft?.text ?? "" },
            set: { new in
                guard draft?.typed(new) == true else { return }
                commit()
            })
    }

    /// A failed write keeps the draft, so the text is not lost.
    private func commit() {
        guard let current = draft, save(current) else { return }
        draft = nil
    }
}

/// The keyboard of the open note. It opens with the note, with no tap on the field, and the row of the note, its
/// buttons included, stays on top of it while the field grows. A focus that SwiftUI sets while the list row turns into
/// the form does not reach the field, and a SwiftUI scroll to the row ends behind the keyboard, so both use UIKit.
private struct NoteKeyboard: UIViewRepresentable {
    func makeUIView(context: Context) -> Probe { Probe() }
    func updateUIView(_ view: Probe, context: Context) {}

    final class Probe: UIView {
        /// How often the field asks for the keyboard, and the pause between two asks. The pause also lets the row
        /// take its new height before it moves.
        private static let tries = 10
        private static let pause = Duration.milliseconds(100)
        private var asked = 0
        /// The top of the keyboard in window coordinates, while a keyboard shows.
        private var keyboardTop: CGFloat?
        private var height: CGFloat = 0

        override func didMoveToWindow() {
            super.didMoveToWindow()
            isUserInteractionEnabled = false
            NotificationCenter.default.removeObserver(self)
            guard window != nil else { return }
            // The keyboard grows after it shows, for its suggestion bar, so every change of its frame counts.
            NotificationCenter.default.addObserver(
                self, selector: #selector(keyboardChanged(_:)), name: UIResponder.keyboardDidChangeFrameNotification,
                object: nil)
            asked = 0
            ask()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            // The field grows with its lines.
            guard bounds.height != height else { return }
            height = bounds.height
            later { $0.reveal() }
        }

        @objc private func keyboardChanged(_ notification: Notification) {
            guard let window, let screen = window.windowScene?.screen,
                let frame = notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect
            else { return }
            let top = window.convert(frame, from: screen.coordinateSpace).minY
            keyboardTop = top < window.bounds.maxY ? top : nil
            reveal()
        }

        private func ask() {
            guard window != nil, asked < Self.tries else { return }
            asked += 1
            if let field = cell.flatMap(Self.field(in:)), field.isFirstResponder || field.becomeFirstResponder() {
                return
            }
            later { $0.ask() }
        }

        /// Moves the list by as much as the keyboard covers of the row, and no more.
        private func reveal() {
            guard let top = keyboardTop, let window, let cell, Self.field(in: cell)?.isFirstResponder == true,
                let list = Self.scrollView(above: cell)
            else { return }
            let covered = cell.convert(cell.bounds, to: window).maxY - top
            guard covered > 0 else { return }
            let end = list.contentSize.height + list.adjustedContentInset.bottom - list.bounds.height
            let y = min(list.contentOffset.y + covered, end)
            guard y > list.contentOffset.y else { return }
            list.setContentOffset(CGPoint(x: list.contentOffset.x, y: y), animated: true)
        }

        private func later(_ step: @escaping @MainActor (Probe) -> Void) {
            Task { [weak self] in
                try? await Task.sleep(for: Self.pause)
                if let self { step(self) }
            }
        }

        /// The list row that holds the field.
        private var cell: UIView? {
            var up = superview
            while let view = up, !(view is UICollectionViewCell) { up = view.superview }
            return up
        }

        private static func scrollView(above view: UIView) -> UIScrollView? {
            var up = view.superview
            while let next = up, !(next is UIScrollView) { up = next.superview }
            return up as? UIScrollView
        }

        /// The one text input of the row.
        private static func field(in view: UIView) -> UIView? {
            if view is UITextField || view is UITextView { return view }
            return view.subviews.lazy.compactMap(field(in:)).first
        }
    }
}
