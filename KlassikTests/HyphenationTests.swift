import Testing
import UIKit

@testable import Klassik

struct HyphenationTests {
    private static let english = Locale(identifier: "en")
    private static let soft = "\u{00AD}"

    @Test func aShortLastNameThatFitsALineStaysWhole() {
        let name = Hyphenation.soften("Ludwig Beethoven", locale: Self.english) { $0.count <= 12 }
        #expect(name == "Ludwig Beethoven")
    }

    @Test func onlyAWordWiderThanALineBreaks() {
        let name = Hyphenation.soften("Dmitri Shostakovich", locale: Self.english) { $0.count <= 8 }
        #expect(name.hasPrefix("Dmitri "))
        #expect(name.contains(Self.soft))
        #expect(Self.plain(name) == "Dmitri Shostakovich")
    }

    @Test func aCompoundNameBreaksOnlyAtItsHyphenWhenBothPartsFit() {
        let name = Hyphenation.soften("Dietrich Fischer-Dieskau", locale: Self.english) { $0.count <= 8 }
        #expect(name == "Dietrich Fischer-Dieskau")
    }

    @Test func aPartOfACompoundNameWiderThanALineBreaks() {
        let name = Hyphenation.soften("Rimsky-Shostakovich", locale: Self.english) { $0.count <= 8 }
        #expect(name.hasPrefix("Rimsky-"))
        #expect(name.contains(Self.soft))
        #expect(Self.plain(name) == "Rimsky-Shostakovich")
    }

    @Test(arguments: [("de", "Staatskapelle"), ("en", "Philharmonic")])
    func aWideWordBreaksAtTheDictionaryPoints(language: String, word: String) {
        let name = Hyphenation.soften(word, locale: Locale(identifier: language)) { $0.count < word.count }
        let parts = name.components(separatedBy: Self.soft)
        // A break between any two letters would give more than twice as many parts.
        #expect((2...5).contains(parts.count), "\(parts)")
        #expect(parts.joined() == word)
    }

    @Test func aWideWordBreaksBetweenLettersWhenTheDictionaryPartsDoNotFit() {
        let name = Hyphenation.soften("Shostakovich", locale: Self.english) { $0.count <= 3 }
        #expect(
            name.components(separatedBy: Self.soft) == ["Sh", "o", "s", "t", "a", "k", "o", "v", "ich"])
    }

    @Test func aCardKeepsAShortNameWholeAtTheDefaultTextSize() {
        let name = Hyphenation.soften(
            "Clara Schumann", locale: Self.english, width: Layout.libraryFaceCard, font: Self.nameFont(.large))
        #expect(name == "Clara Schumann")
    }

    @Test func aLongWordFitsTheCardOrBreaksAtEveryTextSize() {
        let sizes: [UIContentSizeCategory] = [
            .extraSmall, .small, .medium, .large, .extraLarge, .extraExtraLarge, .extraExtraExtraLarge,
            .accessibilityMedium, .accessibilityLarge, .accessibilityExtraLarge, .accessibilityExtraExtraLarge,
            .accessibilityExtraExtraExtraLarge,
        ]
        let widths = [Layout.libraryFaceCard, Layout.libraryMixedCard, Layout.libraryCoverCard]
        for size in sizes {
            let font = Self.nameFont(size)
            let wordWidth = ("Shostakovich" as NSString).size(withAttributes: [.font: font]).width
            for width in widths {
                let name = Hyphenation.soften("Shostakovich", locale: Self.english, width: width, font: font)
                #expect(name.contains(Self.soft) == (wordWidth > width), "\(size.rawValue), \(width) pt")
            }
        }
        let largest = Hyphenation.soften(
            "Shostakovich", locale: Self.english, width: Layout.libraryCoverCard,
            font: Self.nameFont(.accessibilityExtraExtraExtraLarge))
        #expect(largest.contains(Self.soft))
    }

    private static func nameFont(_ size: UIContentSizeCategory) -> UIFont {
        let traits = UITraitCollection(preferredContentSizeCategory: size)
        let points = UIFontMetrics(forTextStyle: .subheadline)
            .scaledValue(for: Layout.libraryName.size, compatibleWith: traits)
        return .systemFont(ofSize: points)
    }

    private static func plain(_ text: String) -> String {
        text.replacingOccurrences(of: soft, with: "")
    }
}
