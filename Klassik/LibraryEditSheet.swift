import SwiftUI

/// The Library edit sheet (the specimen edit sheet), on the shared sheet frame. It raises over the live tab, and
/// every change reaches the tab at once. Done closes it; there is no Save or Cancel.
struct LibraryEditSheet: View {
    @Environment(\.dismiss) private var dismiss
    let editor: LibraryEditor
    let rows: [LibraryRowSetup]
    /// The tab as it draws now: a row that it hides has nothing to show yet.
    let page: LibraryPage

    var body: some View {
        frame
            // The tab gives its list room for the part that the sheet covers, at every height of the sheet.
            // Sizes, not positions: the sheet and the tab need not share a coordinate space.
            .onGeometryChange(for: CGFloat.self) {
                $0.size.height + $0.safeAreaInsets.bottom
            } action: {
                editor.sheetHeight = $0
            }
    }

    @ViewBuilder
    private var frame: some View {
        let level = editor.shownLevel
        if case .choice(let id, .filter) = level, let row = row(id) {
            LibraryRowFilterSheet(editor: editor, row: row)
                .id(row.id)
        } else {
            SheetFrame(
                title: LocalizedStringKey(heading(of: level)), count: count(of: level), back: back(of: level),
                done: { dismiss() }, identifier: "edit", scrolls: !drawsList(level)
            ) {
                switch level {
                case .list:
                    EditList(editor: editor, rows: rows, page: page)
                case .add:
                    AddRow(editor: editor)
                case .row(let id):
                    if let row = rows.first(where: { $0.id == id }) { RowSettings(editor: editor, row: row) }
                case .choice(let id, let field):
                    if let row = rows.first(where: { $0.id == id }) { Choices(editor: editor, row: row, field: field) }
                }
            }
            .sheetFrame()
            // The tab behind the sheet stays live: a tap on a row selects it.
            .presentationBackgroundInteraction(.enabled)
        }
    }

    /// A level whose lines reorder draws a system list, which scrolls by itself.
    private func drawsList(_ level: LibraryEditor.Level) -> Bool {
        switch level {
        case .list: true
        case .row(let id): row(id)?.kind == .links
        case .add, .choice: false
        }
    }

    private func row(_ id: String) -> LibraryRowSetup? { rows.first { $0.id == id } }

    private func heading(of level: LibraryEditor.Level) -> String {
        switch level {
        case .list: L("Edit Library")
        case .add: L("Add row")
        case .row(let id): row(id).map { LibraryTitles.heading(of: $0) } ?? L("Edit Library")
        case .choice(_, let field): field.title
        }
    }

    private func count(of level: LibraryEditor.Level) -> String {
        switch level {
        case .list: L("\(rows.count) rows")
        case .row(let id): row(id).map { page.shows($0.id) ? "" : L("Nothing to show yet") } ?? ""
        case .add, .choice: ""
        }
    }

    private func back(of level: LibraryEditor.Level) -> (() -> Void)? {
        if level == .list { return nil }
        return { editor.back() }
    }
}

/// A grouped list of the sheet: lines on the row ground with rounded corners.
struct EditCard<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.backgroundRow, in: RoundedRectangle(cornerRadius: Radius.m))
            .clipShape(RoundedRectangle(cornerRadius: Radius.m))
            .padding(.top, Layout.editSectionTop)
    }
}

/// A hairline between two lines of a card, from the title.
struct LineSeparator: View {
    var body: some View {
        Divider().padding(.leading, Layout.editLineSeparatorInset)
    }
}

private struct Foot: View {
    let text: String

    var body: some View {
        Text(verbatim: text)
            .typeStyle(.footnote)
            .foregroundStyle(Palette.textSecondary)
            .padding(.horizontal, Layout.editLineInset)
            .padding(.top, Layout.editSectionTop)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The check mark before a choice or a link. It keeps its place when the line is not checked.
/// The glyph has a fixed size. If it grew with the text, it would leave its column and touch the name.
private struct CheckMark: View {
    let isOn: Bool

    var body: some View {
        Image(systemName: "checkmark")
            .resizable()
            .scaledToFit()
            .fontWeight(.semibold)
            .foregroundStyle(Palette.tint)
            .frame(width: Layout.editCheckGlyph)
            .frame(width: Layout.editCheckWidth)
            .opacity(isOn ? 1 : 0)
            .accessibilityHidden(true)
    }
}

extension View {
    /// The look of a system list in the sheet, as `EditCard` draws the other levels.
    fileprivate func editListLook() -> some View {
        listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .listSectionSpacing(Layout.editSectionTop)
            .contentMargins(.top, Layout.editSectionTop, for: .scrollContent)
            .environment(\.defaultMinListRowHeight, Layout.editLineHeight)
    }

    fileprivate func editLineInsets() -> some View {
        listRowInsets(
            EdgeInsets(top: 0, leading: Layout.editLineInset, bottom: 0, trailing: Layout.editLineInset))
    }
}

// MARK: Level 1: the rows

/// The rows as a system list: a swipe to the left deletes a row, and a long press drags it to a new place.
/// klassik-standard-ios-controls: the system swipe and reorder stand in for the specimen's own Delete and handle.
private struct EditList: View {
    let editor: LibraryEditor
    let rows: [LibraryRowSetup]
    let page: LibraryPage

    var body: some View {
        List {
            Section {
                Button {
                    editor.level = .add
                } label: {
                    Text("Add row")
                        .typeStyle(.body)
                        .foregroundStyle(Palette.tint)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .accessibilityIdentifier("edit-add")
            }
            .editLineInsets()
            .listRowBackground(Rectangle().fill(Palette.backgroundRow))
            Section {
                ForEach(rows) { row in
                    EditLine(
                        row: row, isSelected: editor.selected == row.id, isEmpty: !page.shows(row.id),
                        select: { editor.select(row.id) }, move: { editor.move(row.id, by: $0) })
                }
                .onMove { editor.move(fromOffsets: $0, toOffset: $1) }
                .onDelete { offsets in
                    for id in offsets.map({ rows[$0].id }) { editor.delete(id) }
                }
                .editLineInsets()
            }
        }
        .editListLook()
    }
}

/// A line: title and subtitle. A tap opens the settings of its row.
private struct EditLine: View {
    @Environment(\.colorScheme) private var scheme
    let row: LibraryRowSetup
    let isSelected: Bool
    let isEmpty: Bool
    let select: () -> Void
    let move: (Int) -> Void

    var body: some View {
        let tint = scheme == .dark ? Layout.editSheetSelectedTintDark : Layout.editSheetSelectedTint
        Button(action: select) {
            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: LibraryPage.title(of: row))
                    .typeStyle(Layout.editLineTitle)
                    .foregroundStyle(Palette.textPrimary)
                Text(verbatim: isEmpty ? L("Nothing to show yet") : row.subtitle)
                    .typeStyle(Layout.editLineSubtitle)
                    .foregroundStyle(Palette.textSecondary)
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
        }
        .listRowBackground(
            // specimen.css: the selected line tints the ground of the sheet.
            Rectangle().fill(isSelected ? Palette.backgroundElevated : Palette.backgroundRow)
                .overlay(Rectangle().fill(Palette.tint.opacity(isSelected ? tint : 0)))
        )
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
        .accessibilityAction(named: Text("Move up")) { move(-1) }
        .accessibilityAction(named: Text("Move down")) { move(1) }
        .accessibilityIdentifier("edit-line")
    }
}

// MARK: Add row

private struct AddRow: View {
    let editor: LibraryEditor

    var body: some View {
        EditCard {
            ForEach(Array(LibraryRowSetup.addable.enumerated()), id: \.element) { position, kind in
                let allowed = editor.canAdd(kind)
                Button {
                    editor.add(kind)
                } label: {
                    HStack(spacing: Layout.editKindGap) {
                        KindPreview(shape: Self.shape(of: kind))
                        VStack(alignment: .leading, spacing: 0) {
                            Text(verbatim: LibraryPage.title(of: LibraryRowSetup(kind: kind)))
                                .typeStyle(.body)
                                .foregroundStyle(Palette.textPrimary)
                            Text(verbatim: allowed ? Self.line(of: kind) : L("Already on the tab"))
                                .typeStyle(.footnote)
                                .foregroundStyle(Palette.textSecondary)
                        }
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.leading, Layout.editLineInset)
                    .padding(.trailing, Layout.editLineTrailing)
                    .frame(minHeight: Layout.editLineHeight)
                    .contentShape(.rect)
                }
                .buttonStyle(FlatPress())
                .disabled(!allowed)
                .opacity(allowed ? 1 : Layout.editKindOff)
                .overlay(alignment: .top) { if position > 0 { LineSeparator() } }
                .accessibilityIdentifier("edit-kind-\(kind.rawValue)")
            }
        }
    }

    static func shape(of kind: LibraryRowKind) -> KindPreview.Shape {
        switch kind {
        case .pick: .pick
        case .composers, .performers: .faces
        case .favourites: .mixed
        case .links: .links
        default: .covers
        }
    }

    static func line(of kind: LibraryRowKind) -> String {
        switch kind {
        case .pick: L("One recording a day, as a sentence")
        case .composers: L("Faces, with their number of works")
        case .performers: L("Faces, with their number of recordings")
        case .works: L("Covers, with their composer")
        case .recordings: L("Covers, with their lead performer")
        case .albums, .iphone: L("Covers, newest first")
        case .favourites: L("Faces and covers, mixed")
        case .added: L("Covers of what you added last")
        case .heard: L("Covers of what you played last")
        // A saved search is not offered yet.
        case .saved: ""
        case .links: L("Tiles with counts, a way into each page")
        }
    }
}

/// The small preview of a row kind. It draws the shape of a row, never real content.
struct KindPreview: View {
    enum Shape { case pick, faces, covers, mixed, links }
    let shape: Shape

    var body: some View {
        Canvas { context, size in
            let ink = Palette.textSecondary
            let unit = size.height / 6
            func bar(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ opacity: Double) {
                context.fill(
                    Path(roundedRect: CGRect(x: x, y: y, width: width, height: unit * 0.5), cornerRadius: Radius.xs),
                    with: .style(ink.opacity(opacity)))
            }
            func dot(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat, _ opacity: Double) {
                context.fill(
                    Path(ellipseIn: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2)),
                    with: .style(ink.opacity(opacity)))
            }
            func box(_ x: CGFloat, _ y: CGFloat, _ side: CGFloat, _ opacity: Double) {
                context.fill(
                    Path(roundedRect: CGRect(x: x, y: y, width: side, height: side), cornerRadius: Radius.xs),
                    with: .style(ink.opacity(opacity)))
            }
            let step = size.width / 4
            switch shape {
            case .pick:
                bar(size.width / 6, unit * 1.6, size.width * 0.66, 1)
                bar(size.width / 6, unit * 2.8, size.width * 0.5, 0.6)
                bar(size.width / 6, unit * 4, size.width * 0.6, 0.4)
            case .faces:
                for index in 0..<4 {
                    let x = step * (CGFloat(index) + 0.5)
                    dot(x, unit * 2.5, unit, 0.7)
                    bar(x - unit, unit * 4.2, unit * 2, 0.4)
                }
            case .covers:
                for index in 0..<3 {
                    let x = size.width * 0.07 + size.width * 0.3 * CGFloat(index)
                    box(x, unit * 0.7, unit * 2.7, 0.7)
                    bar(x, unit * 4, unit * 2, 0.4)
                }
            case .mixed:
                dot(size.width * 0.18, unit * 2, unit * 1.2, 0.7)
                box(size.width * 0.38, unit * 0.8, unit * 2.3, 0.7)
                box(size.width * 0.68, unit * 0.8, unit * 2.3, 0.7)
                bar(size.width * 0.08, unit * 4, unit * 2, 0.4)
                bar(size.width * 0.38, unit * 4, unit * 2, 0.4)
            case .links:
                for index in 0..<3 {
                    let x = size.width * 0.07 + size.width * 0.3 * CGFloat(index)
                    context.fill(
                        Path(
                            roundedRect: CGRect(x: x, y: unit, width: unit * 2.7, height: unit * 3.4),
                            cornerRadius: Radius.xs),
                        with: .style(ink.opacity(0.18)))
                    bar(x + unit * 0.5, unit * 1.8, unit * 1.4, 0.7)
                    bar(x + unit * 0.5, unit * 3.1, unit * 1.7, 0.4)
                }
            }
        }
        .frame(width: Layout.editPreviewWidth, height: Layout.editPreviewHeight)
        .background(Palette.backgroundElevated, in: RoundedRectangle(cornerRadius: Layout.editPreviewCorner))
        .accessibilityHidden(true)
    }
}

// MARK: Level 2: the settings of one row

private struct RowSettings: View {
    let editor: LibraryEditor
    let row: LibraryRowSetup

    var body: some View {
        if row.kind == .links {
            LinkSettings(editor: editor, row: row)
        } else {
            EditCard {
                ForEach(Array(rowFields.enumerated()), id: \.element) { position, field in
                    line(field)
                        .overlay(alignment: .top) { if position > 0 { LineSeparator() } }
                }
            }
            Foot(text: note)
            // The page form has its own group, as in library-edit.js: it sets the page, not the row.
            if row.fields.contains(.page) {
                EditCard { line(.page) }
                Foot(text: L("The title opens its page in this form, with the sort and filter of the row."))
            }
        }
    }

    private var rowFields: [LibraryEditField] { row.fields.filter { $0 != .page } }

    private var note: String {
        if row.kind == .pick {
            return L("One complete recording or album a day. Nothing starts playback.")
        }
        return L("The title follows these settings: \(LibraryPage.title(of: row)).")
    }

    private var filterLabel: String {
        let terms = row.conditions.flatMap { $0 }
        guard let first = terms.first else { return L("None") }
        return terms.count == 1 ? first.searchTerm.label : L("\(terms.count) terms")
    }

    @ViewBuilder
    private func line(_ field: LibraryEditField) -> some View {
        let choices = row.choices(for: field)
        let only = field != .filter && choices.count < 2
        let label = HStack(spacing: Layout.editLineGap) {
            Text(verbatim: field.title)
                .typeStyle(.body)
                .foregroundStyle(Palette.textPrimary)
            Spacer(minLength: 0)
            Text(verbatim: field == .filter ? filterLabel : choices.first(where: \.isCurrent)?.title ?? "")
                .typeStyle(.body)
                .foregroundStyle(Palette.textSecondary)
                .multilineTextAlignment(.trailing)
            if !only {
                Image(systemName: "chevron.right")
                    .typeStyle(.footnote)
                    .fontWeight(.semibold)
                    .foregroundStyle(Palette.textTertiary)
                    .accessibilityHidden(true)
            }
        }
        .padding(.leading, Layout.editLineInset)
        .padding(.trailing, Layout.editLineInset)
        .frame(minHeight: Layout.editLineHeight)
        .contentShape(.rect)
        if only {
            label.accessibilityElement(children: .combine)
                .accessibilityIdentifier("edit-field-\(field.rawValue)")
        } else {
            Button {
                editor.level = .choice(row.id, field)
            } label: {
                label
            }
            .buttonStyle(FlatPress())
            .accessibilityIdentifier("edit-field-\(field.rawValue)")
        }
    }
}

/// The links of a link list, as a system list in edit mode: a tap checks or unchecks a link, and the system handle
/// reorders it.
private struct LinkSettings: View {
    let editor: LibraryEditor
    let row: LibraryRowSetup

    var body: some View {
        List {
            Section {
                ForEach(row.offeredLinks) { link in
                    LinkLine(link: link, isChecked: row.isChecked(link)) { editor.toggle(link, ofRow: row.id) }
                }
                .onMove { editor.moveLinks(fromOffsets: $0, toOffset: $1, ofRow: row.id) }
                .editLineInsets()
                .listRowBackground(Rectangle().fill(Palette.backgroundRow))
            } footer: {
                Text("Check a link to show it. Drag the handle to reorder.")
                    .typeStyle(.footnote)
                    .foregroundStyle(Palette.textSecondary)
            }
        }
        .editListLook()
        // The handles show without a touch and hold.
        .environment(\.editMode, .constant(.active))
    }
}

private struct LinkLine: View {
    let link: LibraryLink
    let isChecked: Bool
    let toggle: () -> Void
    @State private var nameWidth: CGFloat?
    /// The point size of the name, scaled as `typeStyle` scales it.
    @ScaledMetric(relativeTo: TypeStyle.body.textStyle) private var nameSize = TypeStyle.body.size
    @Environment(\.legibilityWeight) private var legibilityWeight

    /// The name with break points only in a word that is wider than the space before the handle.
    private var name: String {
        // The measuring font matches the drawn one, also with Bold Text.
        let font = UIFont.systemFont(ofSize: nameSize, weight: legibilityWeight == .bold ? .semibold : .regular)
        return Hyphenation.soften(
            link.title, locale: Localization.shared.locale, width: nameWidth ?? .infinity, font: font)
    }

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: Layout.editLineGap) {
                CheckMark(isOn: isChecked)
                Text(verbatim: name)
                    .typeStyle(.body)
                    .foregroundStyle(Palette.textPrimary)
                    .multilineTextAlignment(.leading)
                    .keepsEveryLine()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .onGeometryChange(for: CGFloat.self) {
                        $0.size.width
                    } action: {
                        nameWidth = $0
                    }
            }
            .frame(minHeight: Layout.editLineHeight)
            .contentShape(.rect)
        }
        // In edit mode the list takes the taps of a button with the automatic style.
        .buttonStyle(FlatPress())
        .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
        .accessibilityLabel(Text(verbatim: link.title))
        .accessibilityAddTraits(isChecked ? .isSelected : [])
        .accessibilityIdentifier("edit-link-\(link.rawValue)")
    }
}

/// Level 3: the values of one setting. A tap sets the value and goes back to the row.
private struct Choices: View {
    let editor: LibraryEditor
    let row: LibraryRowSetup
    let field: LibraryEditField

    var body: some View {
        EditCard {
            ForEach(Array(row.choices(for: field).enumerated()), id: \.element.id) { position, choice in
                Button {
                    editor.choose(choice.id, for: field, ofRow: row.id)
                    editor.level = .row(row.id)
                } label: {
                    HStack(spacing: Layout.editLineGap) {
                        CheckMark(isOn: choice.isCurrent)
                        Text(verbatim: choice.title)
                            .typeStyle(.body)
                            .foregroundStyle(Palette.textPrimary)
                        Spacer(minLength: 0)
                    }
                    .padding(.leading, Layout.editLineInset)
                    .padding(.trailing, Layout.editLineInset)
                    .frame(minHeight: Layout.editLineHeight)
                    .contentShape(.rect)
                }
                .buttonStyle(FlatPress())
                .overlay(alignment: .top) { if position > 0 { LineSeparator() } }
                .accessibilityAddTraits(choice.isCurrent ? .isSelected : [])
                .accessibilityIdentifier("edit-choice-\(choice.id)")
            }
        }
    }
}

/// The Search filter level replaces the editor's frame, so Back returns to the row in the same sheet.
private struct LibraryRowFilterSheet: View {
    @Environment(AppModel.self) private var model
    let editor: LibraryEditor
    let row: LibraryRowSetup
    @State private var joining: Int?

    var body: some View {
        let favourites = model.recordingOrder.favourites
        FilterSheet(
            conditions: Binding(get: { row.searchConditions }, set: { editor.filter($0, ofRow: row.id) }),
            joining: $joining,
            pool: LibraryPage.filterPool(
                row, index: model.library.index, favourites: favourites, filters: model.library.searchFilters,
                onThisIPhone: model.onThisIPhone),
            results: LibraryPage.matchingCount(
                row, index: model.library.index, favourites: favourites, filters: model.library.searchFilters,
                onThisIPhone: model.onThisIPhone),
            done: {}, title: "Filter", back: { editor.back() }, editsLibrary: true,
            switches: row.filterSwitches)
    }
}
