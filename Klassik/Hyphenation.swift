import UIKit

/// SwiftUI `Text` has no hyphenation switch. A soft hyphen marks where the system dictionary allows a break; the
/// line breaker uses it only at a line end.
enum Hyphenation {
    private static let soft = "\u{00AD}"

    /// The text for lines of this width in this font, with soft hyphens only in words that are wider than a line.
    static func soften(_ text: String, locale: Locale, width: CGFloat, font: UIFont) -> String {
        soften(text, locale: locale) { ($0 as NSString).size(withAttributes: [.font: font]).width <= width }
    }

    /// The text with a soft hyphen at each place where the language allows a break, in each word that does not fit a
    /// line. A word that fits stays whole: the line breaker fills a line with the first part of any word that has a
    /// break, also when the whole word fits the next line.
    static func soften(_ text: String, locale: Locale, fits: (String) -> Bool) -> String {
        guard CFStringIsHyphenationAvailableForLocale(locale as CFLocale) else { return text }
        return text.split(separator: " ", omittingEmptySubsequences: false)
            .map { word in
                // A line can also end after a hyphen, so each part of a compound name needs to fit only by itself.
                let parts = word.split(separator: "-", omittingEmptySubsequences: false)
                return parts.enumerated()
                    .map { index, part in
                        let shown = index < parts.count - 1 ? "\(part)-" : String(part)
                        return fits(shown) ? String(part) : soften(word: String(part), locale: locale)
                    }
                    .joined(separator: "-")
            }
            .joined(separator: " ")
    }

    private static func soften(word: String, locale: Locale) -> String {
        let ns = word as NSString
        let whole = CFRangeMake(0, ns.length)
        var breaks: [Int] = []
        var index = ns.length
        while index > 0 {
            let at = CFStringGetHyphenationLocationBeforeIndex(ns, index, whole, 0, locale as CFLocale, nil)
            if at == kCFNotFound || at <= 0 { break }
            breaks.append(at)
            index = at
        }
        var result = word
        for at in breaks {
            result.insert(contentsOf: soft, at: String.Index(utf16Offset: at, in: result))
        }
        return result
    }
}
