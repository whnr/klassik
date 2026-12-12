import SwiftUI

/// Each page form draws the same lines; a caller supplies destinations for value lines.
/// `row` adds what a page puts on a list row beyond the line, such as Search's swipes on a work.
struct PageLines<Row: ViewModifier>: View {
    let lines: [PageLine]
    let form: ListPageForm
    var openValue: ((PageLine.Destination) -> Void)?
    /// The walk's name for a line, when a page names its lines itself.
    var identifier: ((PageLine) -> String)?
    let row: (PageLine) -> Row
    @Environment(\.dynamicTypeSize) private var textSize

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
            LazyVGrid(columns: columns, spacing: Layout.listGridRowGap) {
                ForEach(lines) { line in
                    link(line, menu: true) {
                        GridCell(line: line, isCover: covers) { width in
                            picture(line, width: width, coverCorner: Layout.listCoverCorner)
                        }
                    }
                }
            }
            .pageEdges()
            .listRowSeparator(.hidden)
        } else {
            ForEach(lines) { line in
                link(line) { label(line, compact: form == .compact) }
                    .personActions(line.destination.person)
                    .modifier(row(line))
                    .padding(.top, form == .grouped && line.id != lines.first?.id ? Layout.listGroupGap : 0)
                    .itemSeparator(
                        first: line.id == lines.first?.id, last: line.id == lines.last?.id || form == .grouped)
                if form == .grouped, !line.children.isEmpty {
                    ForEach(line.children) { child in
                        member(child)
                            .padding(.leading, Layout.listGroupIndent)
                            .itemSeparator(
                                first: child.id == line.children.first?.id, last: child.id == line.children.last?.id)
                    }
                }
            }
        }
    }

    /// A group member sits at the text column of its head; its own children are the secondary lines under it.
    private func member(_ child: PageLine) -> some View {
        VStack(alignment: .leading, spacing: Layout.rowLineGap) {
            link(child) {
                VStack(alignment: .leading, spacing: Layout.rowLineGap) {
                    name(child)
                    facts(child)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
            }
            ForEach(child.children) { line in
                link(line) {
                    MarkedTitle(title: line.name, isFavourite: line.isFavourite, style: .subheadline)
                        .typeStyle(.subheadline)
                        .foregroundStyle(Palette.textSecondary)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(.rect)
                }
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

    @ViewBuilder private func label(_ line: PageLine, compact: Bool) -> some View {
        HStack(spacing: Layout.rowGap) {
            if !compact && line.picture != .none { picture(line, width: Layout.listFace) }
            if compact {
                LabeledContent {
                    count(line)
                } label: {
                    name(line)
                }
                .labeledContentStyle(CompactValue())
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
            if form != .grid {
                Image(systemName: "chevron.right")
                    .typeStyle(.footnote)
                    .foregroundStyle(Palette.textTertiary)
                    .accessibilityHidden(true)
            }
        }
        .contentShape(.rect)
    }

    private func name(_ line: PageLine) -> some View {
        MarkedTitle(title: line.name, isFavourite: line.isFavourite)
            .typeStyle(.body)
            .foregroundStyle(Palette.textPrimary)
            .multilineTextAlignment(.leading)
    }

    @ViewBuilder private func count(_ line: PageLine) -> some View {
        if let count = line.count {
            Text(verbatim: count.text)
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
        case .person(let name, let performer):
            FaceImage(name: name, isPerformer: performer, initialsSize: width / Layout.listInitialsDivisor)
                .frame(width: width, height: width)
        case .cover(let song):
            CoverImage(song: song, points: width)
                .frame(width: width, height: width)
                .clipShape(RoundedRectangle(cornerRadius: coverCorner))
                .accessibilityHidden(true)
        case .none: EmptyView()
        }
    }

    /// With `menu`, a person line carries its own long-press menu, as a grid cell needs.
    @ViewBuilder private func link<Label: View>(
        _ line: PageLine, menu: Bool = false, @ViewBuilder label: () -> Label
    ) -> some View {
        if let page = line.destination.page {
            PersonPageLink(
                page: page, disclosure: false,
                accessibility: .init(
                    label: line.name, value: line.spokenValue(in: form),
                    identifier: identifier?(line) ?? line.destination.identifier),
                menu: menu ? line.destination.person : nil
            ) {
                label().foregroundStyle(Palette.textPrimary)
            }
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
            .accessibilityIdentifier(identifier?(line) ?? "page-line")
        }
    }
}

/// A compact line: a long name wraps in its own column and the count keeps the trailing column. The count wraps
/// under the name only when it does not fit beside a name of `Layout.listCompactNameShare` of the width.
struct CompactValue: LabeledContentStyle {
    func makeBody(configuration: Configuration) -> some View {
        Columns {
            configuration.label
            configuration.content
        }
    }

    private struct Columns: SwiftUI.Layout {
        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
            frames(width: proposal.width, subviews: subviews).size
        }

        func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
            for (subview, frame) in zip(subviews, frames(width: bounds.width, subviews: subviews).frames) {
                subview.place(
                    at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                    proposal: ProposedViewSize(frame.size))
            }
        }

        /// The frames of the name and the count, at the first text baseline when they share a line.
        private func frames(width: CGFloat?, subviews: Subviews) -> (size: CGSize, frames: [CGRect]) {
            guard let name = subviews.first else { return (.zero, []) }
            guard subviews.count > 1 else {
                let size = name.sizeThatFits(ProposedViewSize(width: width, height: nil))
                return (CGSize(width: width ?? size.width, height: size.height), [CGRect(origin: .zero, size: size)])
            }
            let count = subviews[1]
            let counted = count.sizeThatFits(.unspecified)
            let gap = Layout.rowGap
            let total = width ?? (name.sizeThatFits(.unspecified).width + gap + counted.width)
            if counted.width + gap <= total * (1 - Layout.listCompactNameShare) {
                let room = ProposedViewSize(width: total - counted.width - gap, height: nil)
                let named = name.sizeThatFits(room)
                let nameBaseline = name.dimensions(in: room)[.firstTextBaseline]
                let countBaseline = count.dimensions(in: .unspecified)[.firstTextBaseline]
                let baseline = max(nameBaseline, countBaseline)
                let nameFrame = CGRect(origin: CGPoint(x: 0, y: baseline - nameBaseline), size: named)
                let countFrame = CGRect(
                    origin: CGPoint(x: total - counted.width, y: baseline - countBaseline), size: counted)
                return (CGSize(width: total, height: max(nameFrame.maxY, countFrame.maxY)), [nameFrame, countFrame])
            }
            let named = name.sizeThatFits(ProposedViewSize(width: total, height: nil))
            let wrapped = count.sizeThatFits(ProposedViewSize(width: total, height: nil))
            let top = named.height + Layout.rowLineGap
            let countFrame = CGRect(origin: CGPoint(x: total - wrapped.width, y: top), size: wrapped)
            return (
                CGSize(width: total, height: countFrame.maxY),
                [CGRect(origin: .zero, size: named), countFrame]
            )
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
}

extension PageLines where Row == EmptyModifier {
    init(
        lines: [PageLine], form: ListPageForm, openValue: ((PageLine.Destination) -> Void)? = nil,
        identifier: ((PageLine) -> String)? = nil
    ) {
        self.init(lines: lines, form: form, openValue: openValue, identifier: identifier) { _ in EmptyModifier() }
    }
}

/// A picture with the name under it. A face centres its text; a cover reads from its leading edge.
private struct GridCell<Picture: View>: View {
    let line: PageLine
    let isCover: Bool
    @ViewBuilder let picture: (CGFloat) -> Picture
    /// The width that the column gives the cell.
    @State private var width: CGFloat?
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
        .onGeometryChange(for: CGFloat.self) {
            $0.size.width
        } action: {
            width = $0
        }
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
        case .genre, .role: nil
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
        default: "page-line"
        }
    }
}
