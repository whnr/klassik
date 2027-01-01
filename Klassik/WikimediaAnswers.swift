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
            /// The Wikidata item of the page, and a mark on a disambiguation page.
            @Lenient var pageprops: [String: Lenient<String>]?
        }
        @Lenient var search: [Lenient<Hit>]?
        @Lenient var pages: [String: Lenient<Page>]?
    }
    @Lenient var query: Query?
    @Lenient var entities: [String: Lenient<WikidataItem>]?
    /// Where the next part of a long answer starts.
    @Lenient private var rest: [String: Lenient<String>]?

    enum CodingKeys: String, CodingKey {
        case query, entities
        case rest = "continue"
    }

    /// False when the answer names a next part.
    var isWhole: Bool { rest == nil }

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
        @Lenient var kinds: [Lenient<Statement<Entity>>]?

        enum CodingKeys: String, CodingKey {
            case born = "P569"
            case died = "P570"
            case activeFrom = "P2031"
            case picture = "P18"
            case musicBrainzWorks = "P435"
            case kinds = "P31"
        }
    }
    struct Entity: Decodable { var id: String }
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
        Self.values(claims?.musicBrainzWorks).map { $0.lowercased() }
    }

    /// Whether the item is a musical work, as its kinds say. Items of films, albums, games, poems and novels hold a
    /// MusicBrainz work ID too, and their articles are not about the music.
    var isMusicalWork: Bool {
        let kinds = Set(Self.values(claims?.kinds).map(\.id))
        return !kinds.isDisjoint(with: Self.musicalKinds) && kinds.isDisjoint(with: Self.otherKinds)
    }

    /// The kinds of classical works on the 60,000 Wikidata items with a MusicBrainz work ID. A work of a rarer kind
    /// shows no article, which is better than a wrong one. A single, a recording and a movement are no work.
    private static let musicalKinds: Set<String> = [
        // Composition, composed work, musical work, instrumental composition, orchestral work, choir work.
        "Q105543609", "Q207628", "Q2188189", "Q24887304", "Q20496023", "Q23687321",
        // Group of works, such as the Brandenburg Concertos, series, song cycle, opera cycle.
        "Q115473170", "Q24992028", "Q893466", "Q17851193",
        // Dramatico-musical work, opera, Italian opera, ballad opera, masque (two items), ballet, choreographic work.
        "Q58483083", "Q1344", "Q785522", "Q119272", "Q2207959", "Q1907293", "Q15079786", "Q58483088",
        // Lyrico-musical work, song, lullaby, national anthem, anthem.
        "Q114586269", "Q7366", "Q193605", "Q23691", "Q541947",
        // Mass, missa brevis, organ mass, passion (two items), motet, antiphon, chorale.
        "Q217295", "Q1352567", "Q3307010", "Q781815", "Q2066623", "Q188285", "Q582093", "Q724473",
        // Hymn, Christian hymn, Christmas hymn, Lutheran hymn, hymn tune, Christmas carol.
        "Q484692", "Q856713", "Q21848887", "Q42525933", "Q5956785", "Q503354",
        // Clarinet, trombone and harp concerto, sinfonia concertante, string quartet, oboe quartet.
        "Q2302678", "Q2390570", "Q1897295", "Q1136846", "Q11487510", "Q7075242",
        // Nocturne, bagatelle, impromptu, character piece, scherzo, march, canon, variations, programme music.
        "Q194172", "Q788460", "Q852027", "Q1063010", "Q209534", "Q211025", "Q53831", "Q214981", "Q209741",
    ]

    /// An item can mix a work with something else, and its article is then about either: film, television film,
    /// animated film, television series, video game, album, disambiguation page.
    private static let otherKinds: Set<String> = [
        "Q11424", "Q506240", "Q202866", "Q5398426", "Q7889", "Q482994", "Q4167410",
    ]

    /// The value of each statement that is not deprecated.
    private static func values<Value>(_ statements: [Lenient<Statement<Value>>]?) -> [Value] {
        (statements ?? []).compactMap(\.wrappedValue).filter { $0.rank != "deprecated" }
            .compactMap { $0.mainsnak?.datavalue?.value }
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
