import CoreGraphics
import Testing

@testable import Klassik

/// The playback row beside the native tab bar, on a phone with and without a home indicator.
struct TabRowTests {
    @Test func withoutASafeAreaTheRowKeepsASmallGapToTheEdge() {
        #expect(TabRow.gap(safeArea: 0) == Space.s.points)
    }

    @Test func aHomeIndicatorSafeAreaIsTheGap() {
        #expect(TabRow.gap(safeArea: 34) == 34)
    }

    /// The content keeps the row and a small gap above it free. The safe area already holds the gap below.
    @Test(arguments: [(CGFloat(0), CGFloat(78)), (CGFloat(34), CGFloat(70))])
    func theClearanceHoldsTheRowAndTheGapAboveTheSafeArea(safeArea: CGFloat, clearance: CGFloat) {
        #expect(TabRow.clearance(safeArea: safeArea) == clearance)
        let row = TabRow.gap(safeArea: safeArea) + TabRow.height + Space.s.points
        #expect(TabRow.clearance(safeArea: safeArea) + safeArea == row)
    }
}
