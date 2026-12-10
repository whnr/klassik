import Foundation

/// One section named in the sentence of a sectioned page, as `K.sectionLinks` of the specimen draws it. `key` names the
/// section for the tap that opens it.
struct SectionCount: Equatable {
    var label: String
    var key: String
}

enum SectionSentence {
    private static let scheme = "klassik-section"

    /// The counts after a total: ": 9 Today, 18 All others". A page with one section names none.
    static func list(_ counts: [SectionCount]) -> String {
        counts.count > 1 ? ": " + counts.map(\.label).joined(separator: ", ") : ""
    }

    /// The section that a tap on a count in `sentence` opens.
    static func key(of url: URL) -> String? {
        url.scheme == scheme ? url.absoluteString.dropFirst(scheme.count + 1).removingPercentEncoding : nil
    }

    /// `sentence` with each count of a page of two sections or more as a link, in order.
    static func linked(_ sentence: String, counts: [SectionCount], style: LinkStyle) -> AttributedString {
        var text = AttributedString(sentence)
        guard counts.count > 1 else { return text }
        var cursor = sentence.startIndex
        for count in counts {
            guard let found = sentence.range(of: count.label, range: cursor..<sentence.endIndex) else { break }
            cursor = found.upperBound
            let encoded = count.key.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? count.key
            let link = style.link(AttributedString(count.label), to: URL(string: "\(scheme):\(encoded)"))
            // Replacing a range keeps the characters, so the next range maps again by its string indices.
            if let lower = AttributedString.Index(found.lowerBound, within: text),
                let upper = AttributedString.Index(found.upperBound, within: text)
            {
                text.replaceSubrange(lower..<upper, with: link)
            }
        }
        return text
    }
}
