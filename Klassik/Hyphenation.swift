import UIKit

/// SwiftUI `Text` has no hyphenation switch. A soft hyphen marks where the system dictionary allows a break; the
/// line breaker uses it only at a line end.
enum Hyphenation {
    private static let soft = "\u{00AD}"

    /// The text for lines of this width in this font, with soft hyphens only in words that are wider than a line.
    static func soften(_ text: String, locale: Locale, width: CGFloat, font: UIFont) -> String {
        soften(text, locale: locale) { ($0 as NSString).size(withAttributes: [.font: font]).width <= width }
    }

    /// The text with soft hyphens in each word that does not fit a line. A word that fits stays whole: the line
    /// breaker fills a line with the first part of any word that has a break, also when the whole word fits the next
    /// line.
    static func soften(_ text: String, locale: Locale, fits: (String) -> Bool) -> String {
        text.split(separator: " ", omittingEmptySubsequences: false)
            .map { word in
                // A line can also end after a hyphen, so each part of a compound name needs to fit only by itself.
                let parts = word.split(separator: "-", omittingEmptySubsequences: false)
                return parts.enumerated()
                    .map { index, part in
                        let shown = index < parts.count - 1 ? "\(part)-" : String(part)
                        return fits(shown) ? String(part) : soften(word: String(part), locale: locale, fits: fits)
                    }
                    .joined(separator: "-")
            }
            .joined(separator: " ")
    }

    /// A word that is wider than a line, with the breaks of the dictionary. The dictionary has no break in some
    /// names, or leaves a part wider than the line. Such a word may break between any two letters, with at least two
    /// letters before the break and three after it.
    private static func soften(word: String, locale: Locale, fits: (String) -> Bool) -> String {
        let parts = dictionaryParts(of: word, locale: locale)
        if parts.dropLast().allSatisfy({ fits("\($0)-") }), parts.last.map(fits) == true {
            return parts.joined(separator: soft)
        }
        let last = word.count - 3
        return word.enumerated()
            .map { offset, letter in offset >= 2 && offset <= last ? "\(soft)\(letter)" : String(letter) }
            .joined()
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
