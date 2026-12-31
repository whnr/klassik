import Testing

@testable import Klassik

@MainActor struct ComposerSetTests {
    private let nocturnes = ComposerWorks.SetID(section: "Works", name: "Nocturnes")

    @Test func aSetOpensAndCloses() {
        let sets = OpenSets()
        #expect(!sets[nocturnes])
        sets[nocturnes] = true
        #expect(sets[nocturnes])
        sets[nocturnes] = false
        #expect(!sets[nocturnes])
    }

    /// One GROUPING can stand under two headings of the page.
    @Test func aSetOpensOnlyUnderItsOwnHeading() {
        let sets = OpenSets()
        sets[nocturnes] = true
        #expect(!sets[ComposerWorks.SetID(section: "Partial works", name: "Nocturnes")])
    }
}
