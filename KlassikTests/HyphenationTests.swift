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
        let name = Hyphenation.soften("Royal Philharmonic", locale: Self.english) { $0.count <= 8 }
        #expect(name.hasPrefix("Royal "))
        #expect(name.contains(Self.soft))
        #expect(Self.plain(name) == "Royal Philharmonic")
    }

    @Test func aCompoundNameBreaksOnlyAtItsHyphenWhenBothPartsFit() {
        let name = Hyphenation.soften("Dietrich Fischer-Dieskau", locale: Self.english) { $0.count <= 8 }
        #expect(name == "Dietrich Fischer-Dieskau")
    }

    @Test func aPartOfACompoundNameWiderThanALineBreaks() {
        let name = Hyphenation.soften("Neo-Philharmonic", locale: Self.english) { $0.count <= 8 }
        #expect(name.hasPrefix("Neo-"))
        #expect(name.contains(Self.soft))
        #expect(Self.plain(name) == "Neo-Philharmonic")
    }

    @Test(arguments: [("de", "Staatskapelle"), ("en", "Philharmonic")])
    func aWideWordBreaksAtTheDictionaryPoints(language: String, word: String) {
        let name = Hyphenation.soften(word, locale: Locale(identifier: language)) { $0.count < word.count }
        let parts = name.components(separatedBy: Self.soft)
        // A break between any two letters would give more than twice as many parts.
        #expect((2...5).contains(parts.count), "\(parts)")
        #expect(parts.joined() == word)
    }

    @Test func aWideWordWithoutADictionaryBreakGetsNoHyphen() {
        let name = Hyphenation.soften("Shostakovich", locale: Self.english) { $0.count <= 3 }
        #expect(name == "Shostakovich")
    }

    @Test func aPartWiderThanALineKeepsEveryDictionaryBreak() {
        let word = "Gewandhausorchester"
        let german = Locale(identifier: "de")
        let wide = Hyphenation.soften(word, locale: german) { $0.count < word.count }
        let narrow = Hyphenation.soften(word, locale: german) { $0.count <= 3 }
        #expect(wide.components(separatedBy: Self.soft).contains { $0.count > 3 }, "no part is too wide")
        #expect(wide.contains(Self.soft))
        #expect(narrow == wide)
    }

    @Test(arguments: ["ベートーヴェン交響曲全集", "贝多芬交响曲全集", "베토벤교향곡전집", "Beethoven交響曲全集"])
    func aWordWithAScriptThatDoesNotHyphenateStaysUnchanged(word: String) {
        let name = Hyphenation.soften(word, locale: Self.english) { _ in false }
        #expect(name == word)
    }

    @Test func aCardKeepsAShortNameWholeAtTheDefaultTextSize() {
        let name = Hyphenation.soften(
            "Clara Schumann", locale: Self.english, width: Layout.libraryFaceCard, font: Self.nameFont(.large))
        #expect(name == "Clara Schumann")
    }

    /// Up to the largest standard size, each dictionary part of these words is narrower than a card.
    @Test(arguments: [("de", "Staatskapelle"), ("en", "Philharmonic")])
    func everyPieceOfABrokenWordFitsTheCard(language: String, word: String) {
        let sizes: [UIContentSizeCategory] = [
            .extraSmall, .small, .medium, .large, .extraLarge, .extraExtraLarge, .extraExtraExtraLarge,
        ]
        let widths = [Layout.libraryFaceCard, Layout.libraryMixedCard, Layout.libraryCoverCard]
        // The regular weight and the weight of Bold Text.
        let weights: [UIFont.Weight] = [.regular, .semibold]
        for size in sizes {
            for width in widths {
                for weight in weights {
                    let font = Self.nameFont(size, weight: weight)
                    let name = Hyphenation.soften(word, locale: Locale(identifier: language), width: width, font: font)
                    let parts = name.components(separatedBy: Self.soft)
                    for (index, part) in parts.enumerated() {
                        let piece = index < parts.count - 1 ? "\(part)-" : part
                        let pieceWidth = (piece as NSString).size(withAttributes: [.font: font]).width
                        #expect(pieceWidth <= width, "\(piece), \(size.rawValue), \(width) pt")
                    }
                }
            }
        }
    }

    private static func nameFont(_ size: UIContentSizeCategory, weight: UIFont.Weight = .regular) -> UIFont {
        let traits = UITraitCollection(preferredContentSizeCategory: size)
        let points = UIFontMetrics(forTextStyle: .subheadline)
            .scaledValue(for: Layout.libraryName.size, compatibleWith: traits)
        return .systemFont(ofSize: points, weight: weight)
    }

    private static func plain(_ text: String) -> String {
        text.replacingOccurrences(of: soft, with: "")
    }
}
