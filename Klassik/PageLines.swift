import SwiftUI

/// Each page form draws the same lines; a caller supplies destinations for value lines.
/// `row` adds what a page puts on a list row beyond the line, such as Search's swipes on a work. A group member and
/// each line under it take their own.
struct PageLines<Row: ViewModifier>: View {
    let lines: [PageLine]
    let form: ListPageForm
    var openValue: ((PageLine.Destination) -> Void)?
    /// The walk's name for a line, when a page names its lines itself.
    var identifier: ((PageLine) -> String)?
    /// The long-press menu of a group member and of each line under it. They share one list row, so each line is a
    /// menu of its own.
    var menu: (@MainActor (PageLine) -> LinkMenu?)?
    let row: (PageLine) -> Row
    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var textSize
    /// The width of a grid row. Every row shares it, so a row that scrolls in draws its words at once.
    @State private var gridWidth: CGFloat?

    private var covers: Bool {
        if let picture = lines.first?.picture, case .cover = picture { return true }
        return false
    }

    private var columns: [GridItem] {
        let count = PageGrid.columnCount(covers: covers, textSize: textSize)
        return Array(
            repeating: GridItem(.flexible(), spacing: Layout.listGridColumnGap, alignment: .top), count: count)
    }

    var body: some View {
        if form == .grid {
            // Each grid row is a list row, so the list builds and reuses only the rows near the screen. In one list
            // row, the grid would build every cell and measure them all again for each picture that arrives.
            let columns = columns
            let cellWidth = gridWidth.map {
                PageGrid.cellWidth(row: $0, columns: columns.count, gap: Layout.listGridColumnGap)
            }
            ForEach(PageGrid.rows(of: lines, columns: columns.count)) { gridRow in
                LazyVGrid(columns: columns, spacing: 0) {
                    ForEach(gridRow.items) { line in
                        link(line, menu: line.destination.person.map(LinkMenu.person)) {
                            GridCell(line: line, isCover: covers, width: cellWidth) { width in
                                picture(line, width: width, coverCorner: Layout.listCoverCorner)
                            }
                        }
                    }
                }
                .onGeometryChange(for: CGFloat.self) {
                    $0.size.width
                } action: {
                    gridWidth = $0
                }
                .pageEdges(top: gridRow.isFirst ? 0 : Layout.listGridRowGap)
                .listRowSeparator(.hidden)
            }
        } else {
            ForEach(Array(lines.enumerated()), id: \.element.id) { position, line in
                // The first subRole follows Performers without a hairline, so the group reads as one.
                let opensGroup =
                    lines.indices.contains(position + 1) && lines[position + 1].isIndented && !line.isIndented
                let inGroup = line.isIndented && position > 0 && !lines[position - 1].isIndented
                let isLast = position == lines.count - 1
                let members = form == .grouped ? line.children : []
                link(line) { label(line, compact: form == .compact) }
                    .personActions(line.destination.person)
                    .modifier(row(line))
                    .valueIndent(line.isIndented)
                    .itemSeparator(
                        first: position == 0 || inGroup, last: (isLast && members.isEmpty) || opensGroup
                    )
                    .hairlineStart(members.isEmpty ? 0 : Layout.listGroupLineStart)
                // Members are rows of the same list. The system draws a hairline as the edge of its upper row, so
                // each row above a member starts its hairline at the member names.
                ForEach(members) { child in
                    member(child)
                        .padding(.leading, Layout.listGroupIndent)
                        .itemSeparator(first: false, last: isLast && child.id == members.last?.id)
                        .hairlineStart(child.id == members.last?.id ? 0 : Layout.listGroupLineStart)
                }
            }
        }
    }

    /// A group member sits at the text column of its head; its own children are the secondary lines under it.
    private func member(_ child: PageLine) -> some View {
        VStack(alignment: .leading, spacing: Layout.rowLineGap) {
            link(child, menu: menu?(child)) {
                VStack(alignment: .leading, spacing: Layout.rowLineGap) {
                    name(child)
                    facts(child)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
            }
            .modifier(row(child))
            ForEach(child.children) { line in
                link(line, menu: menu?(line)) {
                    MarkedTitle(title: line.name, isFavourite: line.isFavourite, style: .subheadline)
                        .typeStyle(.subheadline)
                        .foregroundStyle(Palette.textSecondary)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(.rect)
                }
                .modifier(row(line))
            }
        }
    }

    @ViewBuilder private func facts(_ line: PageLine) -> some View {
        if !line.factsText.isEmpty {
            Text(verbatim: line.factsText)
                .typeStyle(.subheadline)
                .foregroundStyle(Palette.textSecondary)
        }
    }

    private func label(_ line: PageLine, compact: Bool) -> some View {
        Group {
            if line.destination == .closedAlbum {
                content(line, compact: compact)
            } else {
                DisclosureRow { content(line, compact: compact) }
            }
        }
        .contentShape(.rect)
    }

    private func content(_ line: PageLine, compact: Bool) -> some View {
        HStack(spacing: Layout.rowGap) {
            if !compact && line.picture != .none { picture(line, width: Layout.listFace) }
            if compact {
                LabeledContent {
                    count(line)
                } label: {
                    name(line)
                }
                .labeledContentStyle(
                    TrailingValue(alignment: line.destination.person == nil ? .firstTextBaseline : .center))
            } else {
                VStack(alignment: .leading, spacing: Layout.rowLineGap) {
                    name(line)
                    facts(line)
                    if let note = line.note {
                        Text(verbatim: note)
                            .typeStyle(.subheadline)
                            .foregroundStyle(Palette.textSecondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func name(_ line: PageLine) -> some View {
        MarkedTitle(title: line.name, isFavourite: line.isFavourite)
            .typeStyle(.body)
            .foregroundStyle(Palette.textPrimary)
            .multilineTextAlignment(.leading)
    }

    @ViewBuilder private func count(_ line: PageLine) -> some View {
        if let count = line.shownCount {
            Text(verbatim: count)
                .typeStyle(.body)
                .foregroundStyle(Palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// A grid cover rounds more than the small cover of a line.
    @ViewBuilder private func picture(
        _ line: PageLine, width: CGFloat, coverCorner: CGFloat = Layout.coverCorner
    ) -> some View {
        switch line.picture {
        case .person(let person):
            FaceImage(person: person, initialsSize: width / Layout.listInitialsDivisor)
                .frame(width: width, height: width)
        case .cover(let song):
            CoverImage(song: song, points: width)
                .frame(width: width, height: width)
                .clipShape(RoundedRectangle(cornerRadius: coverCorner))
                .accessibilityHidden(true)
        case .none: EmptyView()
        }
    }

    /// With `menu`, a line carries its own long-press menu, as a grid cell needs.
    @ViewBuilder private func link<Label: View>(
        _ line: PageLine, menu: LinkMenu? = nil, @ViewBuilder label: () -> Label
    ) -> some View {
        if let page = line.destination.page {
            let isDimmed = model.rowDimming.dims(page)
            PersonPageLink(
                page: page, disclosure: false,
                accessibility: .init(
                    label: line.name, value: line.spokenValue(in: form, isDimmed: isDimmed),
                    identifier: identifier?(line) ?? line.destination.identifier),
                menu: menu
            ) {
                label().foregroundStyle(Palette.textPrimary).rowInkDimmed(isDimmed)
            }
        } else if line.destination == .closedAlbum {
            label()
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(line.name)
                .accessibilityValue(line.spokenValue(in: form))
                .accessibilityIdentifier(identifier?(line) ?? line.destination.identifier)
        } else {
            Button {
                openValue?(line.destination)
            } label: {
                label().foregroundStyle(Palette.textPrimary)
            }
            .buttonStyle(.plain)
            .disabled(openValue == nil)
            .accessibilityLabel(line.name)
            .accessibilityValue(line.spokenValue(in: form))
            .accessibilityIdentifier(identifier?(line) ?? line.destination.identifier)
        }
    }
}

/// The text size category sets the columns, not the width.
enum PageGrid {
    nonisolated static func columnCount(covers: Bool, textSize: DynamicTypeSize) -> Int {
        switch textSize {
        case .accessibility3, .accessibility4, .accessibility5:
            covers ? Layout.listCoverLargestColumns : Layout.listFaceLargestColumns
        case .accessibility1, .accessibility2:
            covers ? Layout.listCoverColumns : Layout.listFaceAccessibleColumns
        default:
            covers ? Layout.listCoverColumns : Layout.listFaceColumns
        }
    }

    /// The cells of one grid row. The row takes the ID of its first cell.
    struct Row<Item: Identifiable>: Identifiable where Item.ID == String {
        var items: [Item]
        var isFirst: Bool
        var id: String { items[0].id }
    }

    nonisolated static func rows<Item: Identifiable>(of items: [Item], columns: Int) -> [Row<Item>]
    where Item.ID == String {
        let columns = max(1, columns)
        return stride(from: 0, to: items.count, by: columns).map { start in
            Row(items: Array(items[start..<min(start + columns, items.count)]), isFirst: start == 0)
        }
    }

    /// The width of one of the equal flexible columns of a row.
    nonisolated static func cellWidth(row: CGFloat, columns: Int, gap: CGFloat) -> CGFloat {
        let columns = max(1, columns)
        return max(0, (row - gap * CGFloat(columns - 1)) / CGFloat(columns))
    }
}

extension View {
    /// A subRole stands indented, and its hairline starts at its text, as list.css .row.value.sub::before does. The
    /// row inset moves the hairline with the text; padding would leave it at the page edge.
    @ViewBuilder fileprivate func valueIndent(_ isIndented: Bool) -> some View {
        if isIndented {
            let edges = Layout.edges(
                side: .standard, timeline: false, top: Layout.rowPadding, bottom: Layout.rowPadding)
            listRowInsets(
                EdgeInsets(
                    top: edges.top, leading: edges.leading + Layout.listValueIndent, bottom: edges.bottom,
                    trailing: edges.trailing))
        } else {
            self
        }
    }
}

extension PageLines where Row == EmptyModifier {
    init(
        lines: [PageLine], form: ListPageForm, openValue: ((PageLine.Destination) -> Void)? = nil,
        identifier: ((PageLine) -> String)? = nil
    ) {
        self.init(lines: lines, form: form, openValue: openValue, identifier: identifier, menu: nil) { _ in
            EmptyModifier()
        }
    }
}

/// A picture with the name under it. A face centres its text; a cover reads from its leading edge.
private struct GridCell<Picture: View>: View {
    let line: PageLine
    let isCover: Bool
    /// The width that the column gives the cell. Nil until the grid has measured its first row.
    let width: CGFloat?
    @ViewBuilder let picture: (CGFloat) -> Picture
    /// The point size of the text, scaled as `typeStyle` scales it.
    @ScaledMetric(relativeTo: TypeStyle.subheadline.textStyle) private var textSize = TypeStyle.subheadline.size
    @Environment(\.legibilityWeight) private var legibilityWeight

    var body: some View {
        VStack(alignment: isCover ? .leading : .center, spacing: isCover ? 0 : Layout.listCellGap) {
            GeometryReader { proxy in
                picture(proxy.size.width)
            }
            .aspectRatio(1, contentMode: .fit)
            MarkedTitle(title: softened(line.name), isFavourite: line.isFavourite, style: .subheadline)
                .typeStyle(.subheadline)
                .padding(.top, isCover ? Layout.listCoverTitleGap : 0)
            if isCover && !line.factsText.isEmpty {
                Text(verbatim: line.factsText)
                    .typeStyle(.footnote)
                    .foregroundStyle(Palette.textSecondary)
            }
        }
        .multilineTextAlignment(isCover ? .leading : .center)
        .frame(maxWidth: .infinity, alignment: isCover ? .leading : .center)
    }

    /// The text with break points only in the words that are wider than the cell.
    private func softened(_ text: String) -> String {
        // The measuring font matches the drawn one, also with Bold Text.
        let font = UIFont.systemFont(ofSize: textSize, weight: legibilityWeight == .bold ? .semibold : .regular)
        return Hyphenation.soften(text, locale: Localization.shared.locale, width: width ?? .infinity, font: font)
    }
}

extension PageLine.Destination {
    var page: Page? {
        switch self {
        case .composer(let name): .composer(name)
        case .performer(let name): .performer(name)
        case .work(let id): .work(id)
        case .album(let id): .album(id)
        case .recording(let work, let recording): .recording(work: work, recording: recording)
        case .role(let page): page
        case .genre, .closedAlbum: nil
        }
    }

    /// The name of the composer or performer that the line stands for.
    var person: String? {
        switch self {
        case .composer(let name), .performer(let name): name
        default: nil
        }
    }

    /// The walk finds people, album and recording lines by their kind.
    var identifier: String {
        switch self {
        case .composer: "composer"
        case .performer: "performer"
        case .work: "work"
        case .album: "album"
        case .recording: "recording"
        case .role: "role"
        case .genre: "genre"
        case .closedAlbum: "closed-album"
        }
    }
}
