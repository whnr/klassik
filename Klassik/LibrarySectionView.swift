import SwiftUI

/// One row of the tab: a title, then a strip, tiles or the link list. Onboarding shows its first composers with it.
struct LibrarySectionView: View {
    @Environment(AppNavigator.self) private var navigator
    let section: LibraryPage.Section
    var isSelected = false
    /// Set while the edit sheet is up: a tap selects the row, and no card or title opens a page.
    var select: (() -> Void)?
    @Environment(\.dynamicTypeSize) private var textSize
    /// The width of the row, from screen edge to screen edge.
    @State private var rowWidth: CGFloat = 0

    private var edges: EdgeInsets { Layout.edges(side: .standard, timeline: false) }

    /// The width of a strip card. The strip width leaves out the page insets, so the next card shows up to the
    /// screen edge.
    private var cardWidth: CGFloat {
        LibraryStrip.cardWidth(stripWidth: rowWidth - edges.leading - edges.trailing, textSize: textSize)
    }

    var body: some View {
        content
            .accessibilityHidden(select != nil)
            .background {
                if isSelected { Rectangle().fill(Palette.tint.opacity(Layout.editSelectedTint)) }
            }
            .overlay {
                if let select {
                    Color.clear
                        .contentShape(.rect)
                        .onTapGesture(perform: select)
                        .accessibilityElement()
                        .accessibilityLabel(section.title ?? (section.pick == nil ? L("Link list") : L("Daily pick")))
                        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : [.isButton])
                        .accessibilityIdentifier("library-row-\(section.kindName)")
                }
            }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let title = section.title {
                head(title)
            }
            if let pick = section.pick {
                DailyPickView(pick: pick)
            } else if !section.links.isEmpty {
                links
                    .padding(.top, Layout.libraryLinksTop)
            } else if let hint = section.hint {
                Text(hint)
                    .typeStyle(.subheadline)
                    .foregroundStyle(Palette.textSecondary)
                    .padding(.leading, edges.leading)
                    .padding(.trailing, edges.trailing)
                    .accessibilityIdentifier("library-iphone-hint")
            } else if section.isTiles {
                LazyVGrid(
                    columns: Array(
                        repeating: GridItem(.flexible(), spacing: Layout.libraryTileColumnGap, alignment: .top),
                        count: LibraryStrip.tileColumns(textSize: textSize)),
                    alignment: .leading, spacing: Layout.libraryTileRowGap
                ) {
                    ForEach(section.cards) { LibraryCardView(card: $0, look: section.look, width: nil) }
                }
                .padding(.leading, edges.leading)
                .padding(.trailing, edges.trailing)
                .padding(.bottom, Layout.libraryStripBottom)
            } else {
                // Every caption contributes to the strip height, including cards outside the viewport.
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: Layout.libraryStripGap) {
                        ForEach(section.cards) {
                            LibraryCardView(card: $0, look: section.look, width: cardWidth)
                        }
                    }
                    .padding(.leading, edges.leading)
                    .padding(.trailing, edges.trailing)
                    .padding(.bottom, Layout.libraryStripBottom)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) {
            $0.size.width
        } action: {
            rowWidth = $0
        }
    }

    @ViewBuilder
    private func head(_ title: String) -> some View {
        let label = HStack {
            Text(verbatim: title)
                .typeStyle(Layout.sectionHeading)
                .foregroundStyle(Palette.textPrimary)
                .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            if section.titlePage != nil {
                Image(systemName: "chevron.right")
                    .typeStyle(.footnote)
                    .fontWeight(.semibold)
                    .foregroundStyle(Palette.textTertiary)
                    .accessibilityHidden(true)
            }
        }
        .padding(.top, Layout.libraryHeadTop)
        .padding(.bottom, Layout.libraryHeadBottom)
        .padding(.leading, edges.leading)
        .padding(.trailing, edges.trailing)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(.rect)
        if let page = section.titlePage {
            Button {
                navigator.open(page, in: navigator.selection)
            } label: {
                label
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("library-\(section.kindName)")
        } else {
            label.accessibilityAddTraits(.isHeader)
        }
    }

    private var links: some View {
        LazyVGrid(
            columns: Array(
                repeating: GridItem(.flexible(), spacing: Layout.libraryLinksGap, alignment: .top), count: 3),
            spacing: Layout.libraryLinksGap
        ) {
            ForEach(section.links) { link in
                let tile = VStack(alignment: .leading, spacing: 0) {
                    Text(link.count.localized())
                        .typeStyle(Layout.libraryLinkCount)
                        .foregroundStyle(Palette.textPrimary)
                    Text(verbatim: link.title)
                        .typeStyle(.footnote)
                        .foregroundStyle(Palette.textSecondary)
                }
                .padding(Layout.libraryLinkPadding)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Palette.fillQuiet, in: RoundedRectangle(cornerRadius: Layout.libraryLinkCorner))
                .contentShape(.rect)
                Button {
                    navigator.open(link.page, in: navigator.selection)
                } label: {
                    tile
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("library-link-\(link.id)")
            }
        }
        .padding(.leading, edges.leading)
        .padding(.trailing, edges.trailing)
    }
}

/// A card: a face or a cover, the full name in up to three lines, then its fact.
private struct LibraryCardView: View {
    @Environment(AppModel.self) private var model
    @Environment(AppNavigator.self) private var navigator
    let card: LibraryPage.Card
    let look: LibraryPage.Look
    /// Nil in a grid of tiles, where the column sets the width.
    let width: CGFloat?
    /// The width that the column gives a tile.
    @State private var tileWidth: CGFloat?
    /// The point size of the name, scaled as `typeStyle` scales it.
    @ScaledMetric(relativeTo: Layout.libraryName.textStyle) private var nameSize = Layout.libraryName.size
    @Environment(\.legibilityWeight) private var legibilityWeight

    /// The name with break points only in the words that are wider than the card.
    private var name: String {
        // The measuring font matches the drawn one, also with Bold Text.
        let font = UIFont.systemFont(ofSize: nameSize, weight: legibilityWeight == .bold ? .semibold : .regular)
        return Hyphenation.soften(
            card.name, locale: Localization.shared.locale, width: width ?? tileWidth ?? .infinity, font: font)
    }

    /// The width of the picture: the strip sets it, or the column of a tile.
    private var pictureWidth: CGFloat { width ?? tileWidth ?? Layout.libraryCard }

    /// Initials scale with the face, never with the text size.
    private var initialsSize: CGFloat { pictureWidth * Layout.libraryInitials }

    private var isFace: Bool {
        switch card.picture {
        case .composer, .performer: true
        case .cover: false
        }
    }

    var body: some View {
        let content = self.content(isDimmed: model.rowDimming.dims(card.page))
        switch card.page {
        case .composer, .performer:
            PersonPageLink(page: card.page, disclosure: false) { content }
                .frame(width: width)
        default:
            Button {
                navigator.open(card.page, in: navigator.selection)
            } label: {
                content.contentShape(.rect)
            }
            .buttonStyle(.plain)
            .frame(width: width)
        }
    }

    private func content(isDimmed: Bool) -> some View {
        VStack(alignment: isFace && look == .faces ? .center : .leading, spacing: 0) {
            picture
                .aspectRatio(1, contentMode: .fit)
                .frame(width: width, height: width)
            VStack(alignment: isFace && look == .faces ? .center : .leading, spacing: 0) {
                Text(verbatim: name)
                    .typeStyle(Layout.libraryName)
                    .foregroundStyle(Palette.textPrimary)
                    .lineLimit(Layout.libraryNameLines)
                    .fixedSize(horizontal: false, vertical: true)
                LibraryCardFact(fact: card.fact)
            }
            .multilineTextAlignment(isFace && look == .faces ? .center : .leading)
            .padding(.top, Layout.libraryCaptionTop)
        }
        .frame(maxWidth: .infinity, alignment: .top)
        .fixedSize(horizontal: false, vertical: true)
        .onGeometryChange(for: CGFloat.self) {
            $0.size.width
        } action: {
            tileWidth = $0
        }
        .rowDimmed(isDimmed)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("library-card")
    }

    @ViewBuilder
    private var picture: some View {
        switch card.picture {
        case .composer(let name): FaceImage(person: .composer(name), initialsSize: initialsSize)
        case .performer(let name): FaceImage(person: .performer(name), initialsSize: initialsSize)
        case .cover(let song):
            CoverImage(song: song, points: pictureWidth)
                .clipShape(RoundedRectangle(cornerRadius: Layout.albumCorner))
        }
    }
}

/// Only tagged names stay on one line. Catalog facts need room for translations and large text sizes.
struct LibraryCardFact: View {
    let fact: LibraryPage.Card.Fact

    var body: some View {
        text
            .typeStyle(Layout.libraryFact)
            .foregroundStyle(Palette.textSecondary)
    }

    @ViewBuilder private var text: some View {
        switch fact {
        case .text(let text): Text(verbatim: text).lineLimit(1)
        case .label(let text): Text(verbatim: text)
        case .works(let count): Text(verbatim: L("\(count) works"))
        case .recordings(let count): Text(verbatim: L("\(count) recordings"))
        }
    }
}
