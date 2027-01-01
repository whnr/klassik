import Testing

@testable import KlassikLab

struct LabSetsTests {
    @Test func aRowNeverPassesItsHeight() {
        #expect([-0.1, 0, 0.4, 1, 1.1].map { LabReveal(progress: $0, inOneStep: false).share } == [0, 0, 0.4, 1, 1])
    }

    @Test func reduceMotionGivesTheWholeSpaceDuringTheFade() {
        #expect([0, 0.01, 1].map { LabReveal(progress: $0, inOneStep: true).share } == [0, 1, 1])
    }

    @Test func thePageHasThreeSets() {
        #expect(LabSetRow.all.filter(\.isSet).map(\.works.count) == [5, 20, 104])
    }
}
