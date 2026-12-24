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

    @Test func oneMissingMeasureCountsAsZeroAndKeepsTheKnownPart() throws {
        let scores = BestKnown.scores([
            "both": .init(sitelinks: 10, pageViews: 100),
            "languages": .init(sitelinks: 10, pageViews: nil),
            "readers": .init(sitelinks: nil, pageViews: 100),
        ])
        // The missing measure stays out of the median, so the known part keeps its full weight.
        #expect(abs(try #require(scores["both"]) - 1) < 0.000001)
        #expect(abs(try #require(scores["languages"]) - 0.6) < 0.000001)
        #expect(abs(try #require(scores["readers"]) - 0.4) < 0.000001)
    }

    @Test func aPersonWithoutAnyMeasureHasNoScore() {
        let scores = BestKnown.scores([
            "missing": .init(sitelinks: nil, pageViews: nil),
            "invalid": .init(sitelinks: -1, pageViews: nil),
            "zero": .init(sitelinks: 0, pageViews: 0),
        ])
        #expect(scores["missing"] == nil)
        #expect(scores["invalid"] == nil)
        #expect(scores["zero"] == 0)
    }
}
