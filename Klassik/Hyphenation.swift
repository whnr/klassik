import UIKit

/// SwiftUI `Text` has no hyphenation switch. Soft hyphens mark permitted syllable breaks and appear only at line ends.
enum Hyphenation {
    private static let soft = "\u{00AD}"
    /// Tagged names can belong to another language. The bundle supplies the dictionaries without overriding the app language.
    private static let nameLocales = AppLanguage.available().map { Locale(identifier: $0.rawValue) }
    /// The system dictionary omits these transliterations. These offsets mark syllables, never arbitrary letters.
    private static let personBreaks = [
        "shostakovich": [4, 6, 8],
        "shostakovic": [4, 6, 8],
    ]
    /// A letter outside the alphabetic scripts that hyphenate. Text in such a script takes no hyphen. `Common` holds
    /// letters that these scripts share, such as the apostrophe letter of a transliteration.
    private static let otherLetter =
        #"[\p{L}--[\p{Latin}\p{Greek}\p{Cyrillic}\p{Armenian}\p{Georgian}\p{Common}]]"#

    /// The text for lines of this width in this font, with soft hyphens only in words that are wider than a line.
    static func soften(_ text: String, locale: Locale, width: CGFloat, font: UIFont) -> String {
        soften(text, locale: locale) { ($0 as NSString).size(withAttributes: [.font: font]).width <= width }
    }

    /// The text with soft hyphens in each word that does not fit a line. A word that fits stays whole: the line
    /// breaker fills a line with the first part of any word that has a break, also when the whole word fits the next
    /// line.
    /// `isName` lets the other bundled dictionaries break a word that the dictionary of `locale` cannot break.
    static func soften(_ text: String, locale: Locale, isName: Bool = true, fits: (String) -> Bool) -> String {
        text.split(separator: " ", omittingEmptySubsequences: false)
            .map { word in
                // A line can also end after a hyphen, so each part of a compound name needs to fit only by itself.
                let parts = word.split(separator: "-", omittingEmptySubsequences: false)
                return parts.enumerated()
                    .map { index, part in
                        let shown = index < parts.count - 1 ? "\(part)-" : String(part)
                        return fits(shown) ? String(part) : soften(word: String(part), locale: locale, isName: isName)
                    }
                    .joined(separator: "-")
            }
            .joined(separator: " ")
    }

    /// Only words wider than a line need syllable breaks. The system dictionary does not cover every person name.
    private static func soften(word: String, locale: Locale, isName: Bool) -> String {
        guard word.range(of: otherLetter, options: .regularExpression) == nil else { return word }
        guard isName else { return dictionaryParts(of: word, locale: locale).joined(separator: soft) }
        let locales = [locale] + nameLocales.filter { $0.language.languageCode != locale.language.languageCode }
        let parts = locales.lazy.map { dictionaryParts(of: word, locale: $0) }.first { $0.count > 1 } ?? [word]
        guard parts.count == 1, let breaks = personBreaks[word.lowercased()] else {
            return parts.joined(separator: soft)
        }
        var result = word
        for offset in breaks.reversed() {
            result.insert(contentsOf: soft, at: result.index(result.startIndex, offsetBy: offset))
        }
        return result
    }

    /// The word, cut at each place where the language allows a break.
    private static func dictionaryParts(of word: String, locale: Locale) -> [String] {
        guard CFStringIsHyphenationAvailableForLocale(locale as CFLocale) else { return [word] }
        let ns = word as NSString
        let whole = CFRangeMake(0, ns.length)
        var parts: [String] = []
        var end = ns.length
        while end > 0 {
            let found = CFStringGetHyphenationLocationBeforeIndex(ns, end, whole, 0, locale as CFLocale, nil)
            let start = found == kCFNotFound || found <= 0 ? 0 : found
            parts.insert(ns.substring(with: NSRange(location: start, length: end - start)), at: 0)
            end = start
        }
        return parts
    }
}
