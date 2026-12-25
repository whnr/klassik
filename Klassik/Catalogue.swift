import Foundation

/// A catalogue number in a work title, such as "BWV 1007", "Op. 10 No. 1" or "KK IVa/16".
/// Klassik searches MusicBrainz by composer and this number when a work has no MusicBrainz ID.
struct CatalogueNumber: Equatable, Sendable {
    /// The prefix as MusicBrainz spells it in titles, such as "op." or "BWV".
    var prefix: String
    var number: String

    /// "op. 10 no. 1": the form that MusicBrainz titles use, so it can be a phrase in a search.
    var text: String { "\(prefix) \(number)" }

    /// Thematic catalogues come first: they name one work, an opus can hold several.
    private static let catalogues = [
        ("BWV", "BWV"), ("RV", "RV"), ("HWV", "HWV"), ("TWV", "TWV"), ("Hob\\.?", "Hob."), ("KV|K\\.?", "K."),
        ("D\\.?", "D."), ("KK", "KK"), ("S\\.", "S."), ("BB", "BB"), ("Sz\\.?", "Sz."), ("Wq\\.?", "Wq."),
        ("WoO", "WoO"),
    ].map { Reader(pattern: $0.0, prefix: $0.1) }
    private static let opusReader = Reader(pattern: "[Oo]p(?:us|\\.)?", prefix: "op.")
    private static let seriesExpression = try! NSRegularExpression(
        pattern: "(?<![Oo]p(?:us|\\.)?\\s{0,2}[0-9]{1,3}[a-z]?[,:]?\\s{0,2})\\b[Nn][or]\\.?\\s*([0-9]+)")

    /// The first catalogue number in the title, in the order of `catalogues`, then the opus.
    static func find(in title: String) -> CatalogueNumber? {
        for catalogue in catalogues {
            if let number = catalogue.find(in: title) { return number }
        }
        return opus(in: title)
    }

    /// The opus in the title, also when a thematic catalogue names the work too.
    static func opus(in title: String) -> CatalogueNumber? { opusReader.find(in: title) }

    /// 5 in "Symphony No. 5, Op. 67". The number in an opus, as in "Op. 8 No. 1", is part of the opus.
    static func seriesNumber(in title: String) -> Int? {
        seriesExpression.firstMatch(in: title, range: NSRange(title.startIndex..., in: title))
            .flatMap { Range($0.range(at: 1), in: title) }.flatMap { Int(title[$0]) }
    }

    /// Finds the numbers of one catalogue. It keeps the expression, because a page reads the titles of many works.
    private struct Reader: Sendable {
        let prefix: String
        let expression: NSRegularExpression

        init(pattern: String, prefix: String) {
            self.prefix = prefix
            // A number starts with a digit or a Roman numeral, so "D major" and "Opera" do not match.
            expression = try! NSRegularExpression(
                pattern: "(?<![\\p{L}])(?:\(pattern))\\s*([0-9]+[a-z]?|[IVXL]+[a-z]?(?=[:/ ]))((?:[:/][0-9IVXa-z]+)*)"
                    + "(?:[,:]?\\s*[Nn][or]\\.?\\s*([0-9]+))?")
        }

        func find(in title: String) -> CatalogueNumber? {
            guard let match = expression.firstMatch(in: title, range: NSRange(title.startIndex..., in: title))
            else { return nil }
            func group(_ index: Int) -> String? {
                Range(match.range(at: index), in: title).map { String(title[$0]) }.flatMap { $0.isEmpty ? nil : $0 }
            }
            var number = (group(1) ?? "") + (group(2) ?? "")
            if let item = group(3) { number += " no. \(item)" }
            return CatalogueNumber(prefix: prefix, number: number)
        }
    }

    /// True if a MusicBrainz title names this number. MusicBrainz writes "op. 10 no. 1" and "KKIVa/16" alike.
    func matches(_ title: String) -> Bool {
        let wanted = Self.squeeze(text)
        let found = Self.squeeze(title)
        guard let range = found.range(of: wanted) else { return false }
        // "op. 1" must not match "op. 10".
        guard let next = found[range.upperBound...].first else { return true }
        return !next.isNumber
    }

    /// Lower case without accents, spaces, dots, commas and colons. MusicBrainz writes "op. 59: No. 1".
    private static func squeeze(_ text: String) -> String {
        text.lowercased().folding(options: .diacriticInsensitive, locale: nil)
            .filter { !" .,:\u{2009}\u{00a0}".contains($0) }
    }
}
