import SwiftUI

/// Each page form draws the same lines; a caller supplies destinations for value lines.
struct PageLines: View {
    let lines: [PageLine]
    let form: ListPageForm
    var openValue: ((PageLine.Destination) -> Void)?
    @Environment(\.dynamicTypeSize) private var textSize

    private var covers: Bool {
        if let picture = lines.first?.picture, case .cover = picture { return true }
        return false
    }

    private var columns: [GridItem] {
        if covers {
            return [
                GridItem(.flexible(), spacing: Layout.albumColumnGap, alignment: .top),
                GridItem(.flexible(), alignment: .top),
            ]
        }
        let count =
            switch textSize {
            case .accessibility3, .accessibility4, .accessibility5: Layout.listFaceLargestColumns
            case .accessibility1, .accessibility2: Layout.listFaceAccessibleColumns
            default: Layout.listFaceColumns
            }
        return Array(repeating: GridItem(.flexible(), spacing: Layout.listGridColumnGap, alignment: .top), count: count)
    }

    var body: some View {
        if form == .grid {
            LazyVGrid(
                columns: columns, spacing: covers ? Layout.albumRowGap : Layout.listGridRowGap
            ) {
                ForEach(lines) { line in
                    link(line) {
                        VStack(spacing: Layout.listCellGap) {
                            GeometryReader { proxy in
                                picture(line, width: proxy.size.width)
                            }
                            .aspectRatio(1, contentMode: .fit)
                            MarkedTitle(title: line.name, isFavourite: line.isFavourite, style: .subheadline)
                                .typeStyle(.subheadline)
                                .multilineTextAlignment(covers ? .leading : .center)
                            if covers && !line.factsText.isEmpty {
                                Text(verbatim: line.factsText)
                                    .typeStyle(.subheadline)
                                    .foregroundStyle(Palette.textSecondary)
                            }
                        }
                    }
                }
            }
            .pageEdges()
            .listRowSeparator(.hidden)
        } else {
            ForEach(lines) { line in
                link(line) { label(line, compact: form == .compact) }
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
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: Layout.rowGap) {
                        name(line)
                        Spacer(minLength: 0)
                        count(line)
                    }
                    VStack(alignment: .leading, spacing: Layout.rowLineGap) {
                        name(line)
                        count(line).frame(maxWidth: .infinity, alignment: .trailing)
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: Layout.rowLineGap) {
                    name(line)
                    facts(line)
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

    @ViewBuilder private func picture(_ line: PageLine, width: CGFloat) -> some View {
        switch line.picture {
        case .person(let name, let performer):
            FaceImage(name: name, isPerformer: performer, initialsSize: width / Layout.listInitialsDivisor)
                .frame(width: width, height: width)
        case .cover(let song):
            CoverImage(song: song, points: width)
                .frame(width: width, height: width)
                .clipShape(RoundedRectangle(cornerRadius: Layout.coverCorner))
                .accessibilityHidden(true)
        case .none: EmptyView()
        }
    }

    @ViewBuilder private func link<Label: View>(_ line: PageLine, @ViewBuilder label: () -> Label) -> some View {
        if let page = line.destination.page {
            PersonPageLink(
                page: page, disclosure: false,
                accessibility: .init(
                    label: line.name, value: accessibilityValue(line),
                    identifier: line.destination.isComposer ? "composer" : "page-line")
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
            .accessibilityValue(accessibilityValue(line))
            .accessibilityIdentifier("page-line")
        }
    }

    private func accessibilityValue(_ line: PageLine) -> String {
        let state = line.isFavourite ? L("Favourite") : L("Not a favourite")
        let facts = form == .grid ? "" : form == .compact ? line.count?.text ?? "" : line.factsText
        return [state, facts].filter { !$0.isEmpty }.joined(separator: ", ")
    }
}

extension PageLine.Destination {
    var page: Page? {
        switch self {
        case .composer(let name): .composer(name)
        case .performer(let name): .performer(name)
        case .album(let id): .album(id)
        case .recording(let work, let recording): .recording(work: work, recording: recording)
        case .genre, .role: nil
        }
    }

    var isComposer: Bool {
        if case .composer = self { return true }
        return false
    }
}
