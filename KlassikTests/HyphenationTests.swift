import CoreText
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

    @Test(arguments: ["Shostakovich", "Shostakovic", "SHOSTAKOVICH"])
    func anUncoveredPersonNameBreaksAtSyllables(word: String) {
        let name = Hyphenation.soften(word, locale: Self.english) { $0.count <= 8 }
        #expect(name.contains(Self.soft))
        #expect(Self.plain(name) == word)
        let breaks = name.components(separatedBy: Self.soft).dropLast()
        var offset = 0
        for part in breaks {
            offset += part.count
            #expect([4, 6, 8].contains(offset))
        }
        #expect(Hyphenation.soften(word, locale: Self.english) { _ in true } == word)
    }

    @Test func aPersonNameCanUseAnotherBundledDictionary() {
        let name = Hyphenation.soften("Felix Mendelssohn", locale: Self.english) { $0.count <= 8 }
        #expect(name.hasPrefix("Felix "))
        #expect(name.contains(Self.soft))
        #expect(Self.plain(name) == "Felix Mendelssohn")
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
            "Clara Schumann", locale: Self.english, width: Layout.libraryCard, font: Self.nameFont(.large))
        #expect(name == "Clara Schumann")
    }

    /// Up to the largest standard size, each dictionary part of these words is narrower than a card.
    @Test(arguments: [
        ("de", "Staatskapelle"), ("en", "Philharmonic"), ("en", "Shostakovich"), ("en", "Mendelssohn"),
    ])
    func everyPieceOfABrokenWordFitsTheCard(language: String, word: String) {
        let sizes: [UIContentSizeCategory] = [
            .extraSmall, .small, .medium, .large, .extraLarge, .extraExtraLarge, .extraExtraExtraLarge,
        ]
        let widths = [Layout.libraryCard]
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

    @Test(arguments: ["Dimitri Shostakovich", "Felix Mendelssohn"])
    func aPersonNameHasNoBareLetterBreakInACard(person: String) {
        for width in [Layout.libraryCard] {
            let font = Self.nameFont(.large)
            let name = Hyphenation.soften(person, locale: Self.english, width: width, font: font)
            let text = name as NSString
            let typesetter = CTTypesetterCreateWithAttributedString(
                NSAttributedString(string: name, attributes: [.font: font]))
            var start = 0
            while start < text.length {
                let count = CTTypesetterSuggestLineBreak(typesetter, start, Double(width))
                #expect(count > 0)
                guard count > 0 else { break }
                let end = start + count
                if end < text.length {
                    let last = text.substring(with: NSRange(location: end - 1, length: 1))
                    #expect(last == " " || last == "-" || last == Self.soft, "Bare break in \(name) at \(end)")
                }
                start = end
            }
        }
    }

    /// The pick sentence hyphenates its tagged names as a card does, at any dictionary point, so that a long title
    /// fills the line beside the cover.
    @Test func aDailyPickNameMayBreakAtEveryDictionaryPoint() {
        let title = LibraryPage.Piece.name("Gewandhausorchester", .album("a"))
        let shown = PickTextView.shown(title, locale: Locale(identifier: "de"))
        #expect(shown.contains(Self.soft))
        #expect(Self.plain(shown) == "Gewandhausorchester")
        let text = LibraryPage.Piece.text("Today from your library: ")
        #expect(Self.plain(PickTextView.shown(text, locale: Self.english)) == "Today from your library: ")
    }

    /// At a large text size a name is wider than a line of the pick sentence. TextKit then breaks it only at the soft
    /// hyphens, never at a point of its own dictionary, such as "Mendel-ssohn".
    @MainActor @Test func aDailyPickSentenceBreaksANameOnlyAtASyllable() {
        let pieces: [LibraryPage.Piece] = [
            .text("Today from your library:\u{00A0}"), .name("Symphony No. 3", .album("a")), .text(" by "),
            .name("Felix Mendelssohn", .composer("Felix Mendelssohn")), .text("."),
        ]
        let shown = PickTextView.shown(pieces[3], locale: Self.english)
        let syllables = shown.components(separatedBy: " ").last!.components(separatedBy: Self.soft)
        #expect(syllables.count > 1)
        #expect(!syllables.dropLast().reduce(into: [Int]()) { $0.append(($0.last ?? 0) + $1.count) }.contains(6))
        let size = UIFontMetrics(forTextStyle: .title2).scaledValue(for: Layout.dailyPickText.size)
        let font = UIFont.systemFont(ofSize: size)
        func width(_ text: String) -> CGFloat { (text as NSString).size(withAttributes: [.font: font]).width }
        // A line that holds each syllable of the name, but not the whole name.
        let line = ceil(syllables.map { width($0 + "-") }.max()!) + 1
        #expect(line < width("Mendelssohn"))
        let view = PickTextView()
        view.apply(pieces, cover: .zero, typeSize: .large)
        _ = view.height(fitting: line)
        let text = view.textStorage.string as NSString
        let manager = view.layoutManager
        var ends: [Int] = []
        manager.enumerateLineFragments(forGlyphRange: manager.glyphRange(for: view.textContainer)) {
            _, _, _, glyphs, _ in
            ends.append(NSMaxRange(manager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)))
        }
        let name = text.range(of: syllables.joined(separator: Self.soft))
        let inside = ends.filter { $0 > name.location && $0 < NSMaxRange(name) }
        #expect(!inside.isEmpty, "\(ends) in \(text)")
        for end in inside {
            let last = text.substring(with: NSRange(location: end - 1, length: 1))
            #expect(last == Self.soft, "Break at \(end) in \(text)")
        }
    }

    /// The walk runs the app in the device locale, such as en_US, and its dictionary can differ from that of "en".
    @Test(arguments: ["app", "en", "en_US", "en_GB", "de_DE"])
    func aPickNameBreaksMendelssohnOnlyAtASyllable(identifier: String) {
        let locale = identifier == "app" ? Localization.shared.locale : Locale(identifier: identifier)
        let shown = PickTextView.shown(.name("Felix Mendelssohn", .composer("c")), locale: locale)
        let parts = shown.components(separatedBy: " ").last!.components(separatedBy: Self.soft)
        let offsets = parts.dropLast().reduce(into: [Int]()) { $0.append(($0.last ?? 0) + $1.count) }
        let raw = Hyphenation.soften("Mendelssohn", locale: locale, isName: false) { _ in false }
        #expect(
            !offsets.contains(6),
            "\(locale.identifier): \(parts), own dictionary \(raw.components(separatedBy: Self.soft))")
    }

    /// The sentence of the walk fixture at every line width of a phone: a line inside the name ends only at a soft
    /// hyphen, and never after "Mendel".
    @MainActor @Test func theWalkPickSentenceBreaksMendelssohnOnlyAtASyllable() {
        let pieces: [LibraryPage.Piece] = [
            .text("Today from your library:\u{00A0}"), .name("Violin Concerto in E minor, Op. 64", .album("a")),
            .text(" by "), .name("Felix Mendelssohn", .composer("c")), .text(", with "),
            .name("Anna Probe", .performer("p")), .text("."),
        ]
        let view = PickTextView()
        view.apply(pieces, cover: .zero, typeSize: .large)
        // The test host lays out without the system default hyphenation, so only the style can prove it is off.
        view.textStorage.enumerateAttribute(.paragraphStyle, in: NSRange(location: 0, length: view.textStorage.length))
        { value, _, _ in
            let style = value as? NSParagraphStyle
            #expect(style?.hyphenationFactor == 0)
            #expect(style?.usesDefaultHyphenation == false)
        }
        let text = view.textStorage.string as NSString
        // Soft hyphens split the name in the text, so the plain text locates it.
        let plain = Self.plain(text as String) as NSString
        let start = plain.range(of: "Mendelssohn").location
        guard start != NSNotFound else {
            Issue.record("No Mendelssohn in \(plain)")
            return
        }
        // The index in the text of the character at `offset` in the plain text.
        func position(_ offset: Int) -> Int {
            var index = 0
            var seen = 0
            while seen < offset || text.character(at: index) == 0x00AD {
                if text.character(at: index) != 0x00AD { seen += 1 }
                index += 1
            }
            return index
        }
        let name = NSRange(location: position(start), length: 0)
        let manager = view.layoutManager
        // The index of the letter after "Mendel".
        let mendel = position(start + 6)
        // The app hyphenates where the test host does not, so the delegate must refuse the break after "Mendel".
        #expect(manager.delegate is SoftHyphenBreaks)
        #expect(!SoftHyphenBreaks.allows(text as String, before: mendel))
        let soft = text.range(of: Self.soft, range: NSRange(location: name.location, length: 13))
        if soft.location != NSNotFound { #expect(SoftHyphenBreaks.allows(text as String, before: NSMaxRange(soft))) }
        for line in stride(from: CGFloat(80), through: 400, by: 2) {
            _ = view.height(fitting: line)
            manager.enumerateLineFragments(forGlyphRange: manager.glyphRange(for: view.textContainer)) {
                _, _, _, glyphs, _ in
                let end = NSMaxRange(manager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil))
                guard end > name.location, end < name.location + 13 else { return }
                let last = text.substring(with: NSRange(location: end - 1, length: 1))
                let head = text.substring(with: NSRange(location: name.location, length: end - name.location))
                #expect(last == Self.soft, "\(line) pt: \(head) | \(Localization.shared.locale.identifier)")
                #expect(Self.plain(head) != "Mendel", "\(line) pt | \(Localization.shared.locale.identifier)")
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
