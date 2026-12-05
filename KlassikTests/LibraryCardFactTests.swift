import SwiftUI
import Testing
import UIKit

@testable import Klassik

@MainActor
struct LibraryCardFactTests {
    private static let widths = [Layout.libraryFaceCard, Layout.libraryMixedCard, Layout.libraryCoverCard]
    private static let facts: [LibraryPage.Card.Fact] = [
        .text("Shostakovich"), .text("Dmitri Shostakovich"), .text("Performer"), .works(1234), .recordings(1234),
    ]

    private static func height(of view: some View, width: CGFloat, textSize: DynamicTypeSize) -> CGFloat {
        UIHostingController(rootView: view.environment(\.dynamicTypeSize, textSize))
            .sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude)).height
    }

    /// A second line under a card can only start inside a word that is wider than the card.
    @Test(arguments: DynamicTypeSize.allCases)
    func theFactUnderACardStaysOnOneLine(textSize: DynamicTypeSize) {
        for width in Self.widths {
            let line = Self.height(of: LibraryCardFact(fact: .text("A")), width: width, textSize: textSize)
            for fact in Self.facts {
                let height = Self.height(of: LibraryCardFact(fact: fact), width: width, textSize: textSize)
                #expect(abs(height - line) < 0.5, "\(fact) on \(width) pt")
            }
        }
    }

    /// Without this, a measurement that ignores the width would pass the test above.
    @Test func theMeasurementSeesAWrappedLine() {
        let width = Layout.libraryMixedCard
        let line = Self.height(of: Text(verbatim: "A"), width: width, textSize: .accessibility5)
        let wrapped = Self.height(of: Text(verbatim: "Dmitri Shostakovich"), width: width, textSize: .accessibility5)
        #expect(wrapped > line * 1.5)
    }
}
