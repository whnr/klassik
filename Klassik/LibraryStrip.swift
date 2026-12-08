import SwiftUI

/// The cards of a Library strip and the tiles of a Library grid at each text size. Up to xxxLarge a card keeps one
/// width. From AX1 a strip takes the face columns of the list grid and shows part of the next card, so it still reads
/// as scrollable. Tiles take the same columns.
enum LibraryStrip {
    /// The whole cards across a strip, or nil while the cards keep their standard width.
    nonisolated static func across(textSize: DynamicTypeSize) -> Int? {
        textSize.isAccessibilitySize ? PageLines.columnCount(covers: false, textSize: textSize) : nil
    }

    /// The width of a card in a strip whose cards, inside the page insets, have `stripWidth`. The next card shows
    /// under the trailing page inset too, as in the specimen.
    nonisolated static func cardWidth(stripWidth: CGFloat, textSize: DynamicTypeSize) -> CGFloat {
        guard let across = across(textSize: textSize), stripWidth > 0 else { return Layout.libraryCard }
        let count = CGFloat(across)
        return (stripWidth - count * Layout.libraryStripGap) / (count + Layout.libraryPeek)
    }

    nonisolated static func tileColumns(textSize: DynamicTypeSize) -> Int {
        across(textSize: textSize) ?? Layout.libraryTileColumns
    }
}
