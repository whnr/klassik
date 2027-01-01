import Foundation

/// A field or collection entry of another shape contributes no value. The rest of the answer stays usable.
@propertyWrapper
struct Lenient<Value: Decodable>: Decodable {
    var wrappedValue: Value?

    init(wrappedValue: Value? = nil) { self.wrappedValue = wrappedValue }

    init(from decoder: any Decoder) throws {
        // Wikimedia can omit values or give them another shape, such as a list in place of a map.
        wrappedValue = try? Value(from: decoder)
    }
}

extension KeyedDecodingContainer {
    func decode<Value>(_ type: Lenient<Value>.Type, forKey key: Key) throws -> Lenient<Value> {
        try decodeIfPresent(type, forKey: key) ?? Lenient()
    }
}

/// Wikimedia wraps most values in an object with the key `value`.
struct Wrapped<Value: Decodable>: Decodable { var value: Value }

/// An answer of the Action API of Wikidata or Commons, as far as Klassik reads it.
struct ActionAnswer: Decodable {
    struct Query: Decodable {
        struct Hit: Decodable { var title: String }
        struct Page: Decodable {
            @Lenient var imageinfo: [Lenient<CommonsPicture>]?
            @Lenient var title: String?
            /// The lead of a Wikipedia article as plain text.
            @Lenient var extract: String?
        }
        /// Wikipedia answers under the real title of a page, and names the change.
        struct Rename: Decodable {
            var from: String
            var to: String
        }
        @Lenient var search: [Lenient<Hit>]?
        @Lenient var pages: [String: Lenient<Page>]?
        @Lenient var normalized: [Rename]?
        @Lenient var redirects: [Rename]?
    }
    @Lenient var query: Query?
    @Lenient var entities: [String: Lenient<WikidataItem>]?

    /// Nil for data of another shape: it holds nothing, as an answer without hits.
    init?(_ data: Data) {
        guard let answer = try? JSONDecoder().decode(Self.self, from: data) else { return nil }
        self = answer
    }

    var titles: [String] { (query?.search ?? []).compactMap { $0.wrappedValue?.title } }

    var picture: CommonsPicture? {
        query?.pages?.values.lazy.compactMap {
            $0.wrappedValue?.imageinfo?.lazy.compactMap(\.wrappedValue).first
        }.first
    }

    func item(_ qid: String) -> WikidataItem? {
        guard let item = entities?[qid]?.wrappedValue, !item.missing else { return nil }
        return item
    }

    static func isLagError(_ data: Data) -> Bool {
        struct ErrorAnswer: Decodable {
            struct Failure: Decodable { var code: String }
            var error: Failure
        }
        // An answer without this code is not a maxlag signal, regardless of its payload.
        return (try? JSONDecoder().decode(ErrorAnswer.self, from: data))?.error.code == "maxlag"
    }
}

struct WikidataItem: Decodable {
    struct Article: Decodable { @Lenient var title: String? }
    struct Claims: Decodable {
        @Lenient var born: [Lenient<Statement<Time>>]?
        @Lenient var died: [Lenient<Statement<Time>>]?
        @Lenient var activeFrom: [Lenient<Statement<Time>>]?
        @Lenient var picture: [Lenient<Statement<String>>]?
        @Lenient var musicBrainzWorks: [Lenient<Statement<String>>]?

        enum CodingKeys: String, CodingKey {
            case born = "P569"
            case died = "P570"
            case activeFrom = "P2031"
            case picture = "P18"
            case musicBrainzWorks = "P435"
        }
    }
    struct Statement<Value: Decodable>: Decodable {
        struct Snak: Decodable { @Lenient var datavalue: Wrapped<Value>? }
        @Lenient var rank: String?
        @Lenient var mainsnak: Snak?
    }
    struct Time: Decodable {
        var time: String
        @Lenient var precision: Int?
        /// Precision 9 is a year. A decade or a century (8, 7) would show a wrong year.
        var year: Int? { (precision ?? 9) < 9 ? nil : YearSpan.year(of: time) }
    }
    let missing: Bool
    @Lenient var labels: [String: Lenient<Wrapped<String>>]?
    @Lenient var descriptions: [String: Lenient<Wrapped<String>>]?
    @Lenient var claims: Claims?
    @Lenient var sitelinks: [String: Lenient<Article>]?

    enum CodingKeys: String, CodingKey {
        case missing, labels, descriptions, claims, sitelinks
    }

    init(from decoder: any Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        missing = fields.contains(.missing)
        _labels = try fields.decode(Lenient.self, forKey: .labels)
        _descriptions = try fields.decode(Lenient.self, forKey: .descriptions)
        _claims = try fields.decode(Lenient.self, forKey: .claims)
        _sitelinks = try fields.decode(Lenient.self, forKey: .sitelinks)
    }

    var pictureFile: String? { Self.best(claims?.picture) }

    func wikipediaTitle(_ language: AppLanguage = .source) -> String? {
        sitelinks?["\(language.rawValue)wiki"]?.wrappedValue?.title
    }

    /// The MusicBrainz work IDs that the item stands for. A work with several versions in MusicBrainz has several.
    var musicBrainzWorkIDs: [String] {
        (claims?.musicBrainzWorks ?? []).compactMap(\.wrappedValue).filter { $0.rank != "deprecated" }
            .compactMap { $0.mainsnak?.datavalue?.value.lowercased() }
    }

    /// The value of the preferred statement, else of the first that is not deprecated.
    static func best<Value>(_ statements: [Lenient<Statement<Value>>]?) -> Value? {
        let usable = statements?.compactMap(\.wrappedValue).filter { $0.rank != "deprecated" }
        let best = usable?.first { $0.rank == "preferred" } ?? usable?.first
        return best?.mainsnak?.datavalue?.value
    }
}

struct CommonsPicture: Decodable {
    @Lenient var thumburl: String?
    @Lenient var url: String?
    @Lenient var descriptionurl: String?
    @Lenient var width: Int?
    @Lenient var height: Int?
    /// Some fields hold numbers.
    @Lenient var extmetadata: [String: Lenient<Wrapped<String>>]?
}
