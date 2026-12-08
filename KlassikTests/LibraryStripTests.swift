import CoreGraphics
import SwiftUI
import Testing

@testable import Klassik

struct LibraryStripTests {
    private static let standard: [DynamicTypeSize] = [
        .xSmall, .small, .medium, .large, .xLarge, .xxLarge, .xxxLarge,
    ]
    private static let accessible: [DynamicTypeSize] = [
        .accessibility1, .accessibility2, .accessibility3, .accessibility4, .accessibility5,
    ]
    /// A strip inside the page insets of a 393 pt wide phone.
    private static let strip: CGFloat = 361

    @Test func fromAX1AStripTakesTheFaceColumnsOfTheListGrid() {
        #expect(Self.standard.map { LibraryStrip.across(textSize: $0) } == Array(repeating: nil, count: 7))
        #expect(Self.accessible.map { LibraryStrip.across(textSize: $0) } == [2, 2, 1, 1, 1])
        for size in Self.accessible {
            #expect(LibraryStrip.across(textSize: size) == PageLines.columnCount(covers: false, textSize: size))
        }
    }

    @Test func upToXXXLargeEveryCardKeepsOneWidth() {
        for size in Self.standard {
            #expect(LibraryStrip.cardWidth(stripWidth: Self.strip, textSize: size) == 100)
            #expect(LibraryStrip.cardWidth(stripWidth: 600, textSize: size) == 100)
        }
    }

    @Test func fromAX1AStripShowsItsColumnsAndPartOfTheNextCard() {
        let two = LibraryStrip.cardWidth(stripWidth: Self.strip, textSize: .accessibility1)
        #expect(abs(two - (361 - 2 * 12) / 2.6) < 0.001)
        let one = LibraryStrip.cardWidth(stripWidth: Self.strip, textSize: .accessibility5)
        #expect(abs(one - (361 - 12) / 1.6) < 0.001)
        for size in Self.accessible {
            let across = CGFloat(LibraryStrip.across(textSize: size) ?? 0)
            let width = LibraryStrip.cardWidth(stripWidth: Self.strip, textSize: size)
            // The whole cards and their gaps, then 0.6 of the next card, fill the strip.
            let filled = across * (width + Layout.libraryStripGap) + 0.6 * width
            #expect(abs(filled - Self.strip) < 0.001, "\(size)")
        }
    }

    /// Before the strip is measured, a card keeps the standard width rather than a width of zero or less.
    @Test func anUnmeasuredStripKeepsTheStandardCard() {
        #expect(LibraryStrip.cardWidth(stripWidth: 0, textSize: .accessibility3) == 100)
    }

    @Test func tilesStandAsManyAcrossAsTheStripColumns() {
        #expect(Self.standard.map { LibraryStrip.tileColumns(textSize: $0) } == Array(repeating: 3, count: 7))
        #expect(Self.accessible.map { LibraryStrip.tileColumns(textSize: $0) } == [2, 2, 1, 1, 1])
    }
}
