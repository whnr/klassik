import Foundation
import Testing

@testable import Klassik

struct BestKnownTests {
    @Test func weightsEachMeasureAfterItsMedianAndSquareRoot() throws {
        let scores = BestKnown.scores([
            "languages": .init(sitelinks: 100, pageViews: 25),
            "middle": .init(sitelinks: 25, pageViews: 100),
            "readers": .init(sitelinks: 25, pageViews: 400),
        ])
        #expect(abs(try #require(scores["languages"]) - 1.4) < 0.000001)
        #expect(abs(try #require(scores["middle"]) - 1) < 0.000001)
        #expect(abs(try #require(scores["readers"]) - 1.4) < 0.000001)
    }

    @Test func missingMeasuresDoNotBecomeZeroScores() {
        let scores = BestKnown.scores([
            "missing": .init(sitelinks: nil, pageViews: nil),
            "languages": .init(sitelinks: 10, pageViews: nil),
            "readers": .init(sitelinks: nil, pageViews: 100),
            "zero": .init(sitelinks: 0, pageViews: 0),
        ])
        #expect(scores["missing"] == nil)
        #expect(scores["languages"] == nil)
        #expect(scores["readers"] == nil)
        #expect(scores["zero"] == 0)
        #expect(BestKnown.scores(["zero": .init(sitelinks: 0, pageViews: 0)])["zero"] == 0)
    }
}
