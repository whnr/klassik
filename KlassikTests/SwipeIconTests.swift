import Testing
import UIKit

@testable import Klassik

/// iOS sizes each swipe pill to its widest content. Every icon takes one frame that is wider than every title, so
/// every pill on both edges has one width.
@MainActor
struct SwipeIconTests {
    static let traits = UITraitCollection(preferredContentSizeCategory: .large)

    @Test func theFrameHoldsEveryTitle() {
        let width = SwipeIcon.frameWidth(traits: Self.traits)
        let font = SwipeIcon.titleFont(traits: Self.traits)
        for title in SwipeIcon.titles {
            #expect((title as NSString).size(withAttributes: [.font: font]).width <= width, "\(title)")
        }
    }

    @Test func theFrameGrowsWithTheTextSize() {
        let large = SwipeIcon.frameWidth(traits: Self.traits)
        let larger = SwipeIcon.frameWidth(traits: UITraitCollection(preferredContentSizeCategory: .extraExtraLarge))
        #expect(larger > large)
    }

    @Test func theFrameStopsGrowingAtTheAccessibilitySizes() {
        let largest = SwipeIcon.frameWidth(traits: SwipeIcon.traits(.xxxLarge))
        #expect(SwipeIcon.frameWidth(traits: SwipeIcon.traits(.accessibility5)) == largest)
    }

    @Test func everyIconHasTheFrameWidth() {
        let width = SwipeIcon.frameWidth(traits: Self.traits)
        let icons = [
            SwipeIcon.symbol("text.line.first.and.arrowtriangle.forward", width: width),
            SwipeIcon.symbol("arrow.down", width: width),
            SwipeIcon.symbol("trash", width: width),
            SwipeIcon.fermata(width: width),
        ]
        for icon in icons {
            #expect(icon.size.width == width)
            #expect(icon.renderingMode == .alwaysTemplate)
        }
    }

    @Test func theIconKeepsTheHeightOfItsGlyph() {
        let width = SwipeIcon.frameWidth(traits: Self.traits)
        #expect(SwipeIcon.fermata(width: width).size.height == FermataShape.icon.size.height)
    }
}
