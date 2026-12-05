import SwiftUI
import Testing
import UIKit

@testable import Klassik

@MainActor
struct LibraryCardFactTests {
    private static let widths = [Layout.libraryFaceCard, Layout.libraryMixedCard, Layout.libraryCoverCard]
    private static let facts: [LibraryPage.Card.Fact] = [
        .text("Shostakovich"), .text("Dmitri Shostakovich"),
    ]

    private static func height(of view: some View, width: CGFloat, textSize: DynamicTypeSize) -> CGFloat {
        UIHostingController(rootView: view.environment(\.dynamicTypeSize, textSize))
            .sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude)).height
    }

    @Test func catalogFactsUseTheirFullHeight() {
        let facts: [(LibraryPage.Card.Fact, String)] = [
            (.works(1234), L("%lld works", count: 1234)),
            (.recordings(1234), L("%lld recordings", count: 1234)),
            (.label(L("Recording")), L("Recording")),
            (.label(L("Various artists")), L("Various artists")),
        ]
        for width in Self.widths {
            for (fact, text) in facts {
                let full = Self.height(
                    of: Text(verbatim: text).typeStyle(Layout.libraryFact), width: width, textSize: .accessibility5)
                let height = Self.height(of: LibraryCardFact(fact: fact), width: width, textSize: .accessibility5)
                #expect(abs(height - full) < 0.5, "\(fact) on \(width) pt")
            }
        }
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
