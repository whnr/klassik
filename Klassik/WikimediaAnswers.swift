import Foundation

/// A part of an answer that is nil when it has another shape, so that the rest stays good. Wikimedia can write an
/// empty map as an empty list.
struct Lenient<Value: Decodable>: Decodable {
    let value: Value?

    init(from decoder: any Decoder) throws { value = try? Value(from: decoder) }
}

/// Wikimedia wraps most values in an object with the key `value`.
struct Wrapped<Value: Decodable>: Decodable { var value: Value }

/// An answer of the Action API of Wikidata or Commons, as far as Klassik reads it.
struct ActionAnswer: Decodable {
    struct Failure: Decodable { var code: String }
    struct Query: Decodable {
        struct Hit: Decodable { var title: String }
        struct Page: Decodable { var imageinfo: [CommonsPicture]? }
        var search: [Hit]?
        var pages: [String: Page]?
    }
    var error: Failure?
    var query: Query?
    var entities: [String: WikidataItem]?

    /// Nil for data of another shape: it holds nothing, as an answer without hits.
    init?(_ data: Data) {
        guard let answer = try? JSONDecoder().decode(Self.self, from: data) else { return nil }
        self = answer
    }

    func item(_ qid: String) -> WikidataItem? { entities?[qid].flatMap { $0.missing == nil ? $0 : nil } }
}

struct WikidataItem: Decodable {
    struct Article: Decodable { var title: String }
    struct Claims: Decodable {
        var born: [Statement<Time>]?
        var died: [Statement<Time>]?
        var activeFrom: [Statement<Time>]?
        var picture: [Statement<String>]?

        enum CodingKeys: String, CodingKey {
            case born = "P569"
            case died = "P570"
            case activeFrom = "P2031"
            case picture = "P18"
        }
    }
    struct Statement<Value: Decodable>: Decodable {
        struct Snak: Decodable { var datavalue: Lenient<Wrapped<Value>>? }
        var rank: String?
        var mainsnak: Snak?
    }
    struct Time: Decodable {
        var time: String
        var precision: Int?
        /// Precision 9 is a year. A decade or a century (8, 7) would show a wrong year.
        var year: Int? { (precision ?? 9) < 9 ? nil : YearSpan.year(of: time) }
    }
    var missing: Lenient<String>?
    var labels: Lenient<[String: Wrapped<String>]>?
    var descriptions: Lenient<[String: Wrapped<String>]>?
    var claims: Lenient<Claims>?
    var sitelinks: Lenient<[String: Article]>?

    var pictureFile: String? { Self.best(claims?.value?.picture) }

    func wikipediaTitle(_ language: AppLanguage = .source) -> String? {
        sitelinks?.value?["\(language.rawValue)wiki"]?.title
    }

    /// The value of the preferred statement, else of the first that is not deprecated.
    static func best<Value>(_ statements: [Statement<Value>]?) -> Value? {
        let usable = statements?.filter { $0.rank != "deprecated" }
        let best = usable?.first { $0.rank == "preferred" } ?? usable?.first
        return best?.mainsnak?.datavalue?.value?.value
    }
}

struct CommonsPicture: Decodable {
    var thumburl: URL?
    var url: URL?
    var descriptionurl: URL?
    var width: Int?
    var height: Int?
    /// Some fields hold numbers.
    var extmetadata: Lenient<[String: Lenient<Wrapped<String>>]>?
}
