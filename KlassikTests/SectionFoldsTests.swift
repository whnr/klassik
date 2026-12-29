import Testing

@testable import Klassik

struct SectionFoldsTests {
    @Test func startsOpen() {
        #expect(!SectionFolds().isFolded("Works"))
    }

    @Test func aTapFoldsAndASecondTapOpens() {
        var folds = SectionFolds()
        folds.toggle("Works")
        #expect(folds.isFolded("Works"))
        folds.toggle("Works")
        #expect(!folds.isFolded("Works"))
    }

    @Test func aCountOpensItsSectionAndKeepsAnOpenOne() {
        var folds = SectionFolds()
        folds.toggle("Works")
        folds.open("Works")
        #expect(!folds.isFolded("Works"))
        folds.open("Works")
        #expect(!folds.isFolded("Works"))
    }

    /// A tap on a count passes the open sections above the heading. A folded one has no rows.
    @Test func aCountPassesTheOpenRowsAboveItsHeading() {
        let sections = [
            SectionRows(key: "Composers", count: 1), SectionRows(key: "Works", count: 3000),
            SectionRows(key: "Albums", count: 2), SectionRows(key: "Performers", count: 1),
        ]
        var folds = SectionFolds()
        #expect(folds.rows(above: "Composers", in: sections) == 0)
        #expect(folds.rows(above: "Works", in: sections) == 1)
        #expect(folds.rows(above: "Performers", in: sections) == 3003)
        folds.toggle("Works")
        #expect(folds.rows(above: "Performers", in: sections) == 3)
    }

    @Test func sectionsFoldApart() {
        var folds = SectionFolds()
        folds.toggle("Albums")
        #expect(folds.isFolded("Albums"))
        #expect(!folds.isFolded("Works"))
    }
}
