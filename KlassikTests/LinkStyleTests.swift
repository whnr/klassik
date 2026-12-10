import SwiftUI
import Testing
import UIKit

@testable import Klassik

struct LinkStyleTests {
    static let url = URL(string: "klassik-list:reset")!

    @Test func aLinkCarriesTheTintAndNoUnderline() {
        let text = LinkStyle(tint: .red, contrast: .standard).link(AttributedString("reset filters"), to: Self.url)
        #expect(text.runs.count == 1)
        #expect(text.runs.allSatisfy { $0.link == Self.url && $0.foregroundColor == .red })
        #expect(text.runs.allSatisfy { $0.underlineStyle == nil })
    }

    @Test func increaseContrastUnderlinesALink() {
        let text = LinkStyle(tint: .red, contrast: .increased).link(AttributedString("reset filters"), to: Self.url)
        #expect(text.runs.allSatisfy { $0.underlineStyle == .single && $0.foregroundColor == .red })
    }

    /// A link inside a SwiftUI `Link` takes its tap from that view, so the text carries no URL of its own.
    @Test func aLinkWithoutURLKeepsTheLook() {
        let text = LinkStyle(tint: .red, contrast: .increased).link(AttributedString("Article"), to: nil)
        #expect(text.runs.allSatisfy { $0.link == nil && $0.underlineStyle == .single })
    }

    @Test func uiKitTextGetsTheSameStyle() {
        let plain = LinkStyle.attributes(tint: .red, contrast: .standard)
        #expect(plain[.foregroundColor] as? UIColor == .red)
        #expect(plain[.underlineStyle] == nil)
        let strong = LinkStyle.attributes(tint: .red, contrast: .increased)
        #expect(strong[.underlineStyle] as? Int == NSUnderlineStyle.single.rawValue)
    }

    @Test func resetFiltersFollowsTheLinkStyle() {
        let style = LinkStyle(tint: .red, contrast: .standard)
        let summary = ListPageSummary.text("3 composers", canReset: true, style: style)
        #expect(String(summary.characters) == "3 composers; reset filters.")
        let reset = summary.runs.filter { $0.link != nil }
        #expect(reset.count == 1)
        #expect(reset.allSatisfy { $0.link == ListPageSummary.reset && $0.underlineStyle == nil })
        let strong = ListPageSummary.text("3 composers", canReset: true, style: .init(tint: .red, contrast: .increased))
        #expect(strong.runs.filter { $0.link != nil }.allSatisfy { $0.underlineStyle == .single })
        #expect(String(ListPageSummary.text("3 composers", canReset: false, style: style).characters) == "3 composers.")
    }

    @Test func sectionCountsLinkEachSectionInOrder() throws {
        let style = LinkStyle(tint: .red, contrast: .standard)
        let counts = [SectionCount(label: "9 Today", key: "today"), SectionCount(label: "18 All others", key: "all")]
        let sentence = "27 Composers" + SectionSentence.list(counts) + "; sorted by name"
        #expect(sentence == "27 Composers: 9 Today, 18 All others; sorted by name")
        let summary = ListPageSummary.text(sentence, counts: counts, canReset: false, style: style)
        #expect(String(summary.characters) == sentence + ".")
        let links = summary.runs.compactMap { run in run.link.map { (String(summary[run.range].characters), $0) } }
        #expect(links.map(\.0) == ["9 Today", "18 All others"])
        #expect(links.compactMap { SectionSentence.key(of: $0.1) } == ["today", "all"])
        #expect(SectionSentence.key(of: try #require(ListPageSummary.reset)) == nil)
    }

    @Test func aPageOfOneSectionNamesAndLinksNone() {
        let one = [SectionCount(label: "3 Works", key: "Works")]
        #expect(SectionSentence.list(one).isEmpty)
        let summary = SectionSentence.linked("3 results.", counts: one, style: .init(tint: .red, contrast: .standard))
        #expect(summary.runs.allSatisfy { $0.link == nil })
    }
}
