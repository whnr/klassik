import Foundation

/// What one source says about one picture, text or fact, for the About tab.
struct PersonCredit: Codable, Equatable, Hashable, Sendable {
    enum Kind: String, Codable, Sendable {
        case picture, text, facts

        var title: String {
            switch self {
            case .picture: L("Picture")
            case .text: L("Text")
            case .facts: L("Facts")
            }
        }
    }

    var kind: Kind
    /// Author and licence, or the name of the source.
    var text: String
    var url: URL?

    /// The words before the link of an About credit line. With a link, the link names Commons for a picture.
    func lead(linked: Bool) -> String {
        "\(kind.title): \(source(linked: linked))."
    }

    /// The author and licence. With a link, the link names Commons for a picture, so the text does not.
    func source(linked: Bool) -> String {
        let commons = ", Wikimedia Commons"
        return linked && kind == .picture && text.hasSuffix(commons) ? String(text.dropLast(commons.count)) : text
    }

    /// The label of the link, as person.html words it.
    func linkLabel(_ url: URL) -> String {
        switch kind {
        case .picture: "Wikimedia Commons"
        case .text: L("Article")
        case .facts: url.lastPathComponent
        }
    }
}

/// A portrait on Wikimedia Commons.
struct PersonPortrait: Codable, Equatable, Sendable {
    /// A Commons thumbnail 1280 pixels wide, or the original when it is narrower.
    var url: URL
    /// The file page on Commons.
    var page: URL?
    /// The original file and its size in pixels. Facts stored before the app read them have none.
    var original: URL?
    var width: Int?
    var height: Int?

    /// Width over height, when Commons gave the size.
    var aspect: CGFloat? {
        guard let width, let height, width > 0, height > 0 else { return nil }
        return CGFloat(width) / CGFloat(height)
    }
}

/// A Wikidata item that a search found.
struct PersonMatch: Codable, Equatable, Hashable, Identifiable, Sendable {
    var qid: String
    var name: String
    var description: String?
    var id: String { qid }
}

/// The facts of one person, from Wikidata, Wikipedia and Commons.
struct PersonFacts: Codable, Equatable, Identifiable, Sendable {
    var qid: String
    var name: String
    /// The Wikidata description as Wikidata wrote it. It can hold years.
    var description: String?
    var born: Int?
    var died: Int?
    /// The start of the work period (P2031).
    var activeFrom: Int?
    /// The lead of the Wikipedia article.
    var bio: String?
    var portrait: PersonPortrait?
    /// True when the item names a picture and the Commons request for it failed. Nil when Commons answered.
    var pictureUnread: Bool?
    /// The Commons file of an unread picture, so that a retry asks Commons only.
    var pictureFile: String?
    var credits: [PersonCredit] = []
    /// The text languages (`TextLanguages.key`) that the description and the biography were fetched for. Nil: facts
    /// that were fetched when the app asked for the source language only.
    var textKey: String?
    /// The languages of the description and of the biography that the facts hold. Nil: the source language.
    var descriptionLanguage: String?
    var bioLanguage: String?
    var sitelinkCount: Int?
    var pageViews: Int?
    /// True when the item has an English article and the page-view request failed. Nil when Wikimedia answered.
    var pageViewsUnread: Bool?
    var id: String { qid }

    /// Added to `textKey` when a Wikipedia request failed. The key then never matches, so the texts load again.
    static let unansweredMark = "?"

    /// True when the description and the biography were fetched for other text languages than `languages`.
    func needsTexts(for languages: TextLanguages) -> Bool {
        (textKey ?? AppLanguage.source.rawValue) != languages.key
    }

    /// Fetched texts reload when the language changes (the app language in Settings, or the fallback language), and
    /// that load must never empty a page: a text stays until a new one replaces it. A text also stays when it is in
    /// a wanted language and the new answer has none (the fallback language that the old text is in), or when the
    /// Wikipedia request failed, which is no answer.
    mutating func keepTexts(of old: PersonFacts, wanted: [AppLanguage]) {
        let codes = wanted.map(\.rawValue)
        func wantedHere(_ language: String?) -> Bool { codes.contains(language ?? AppLanguage.source.rawValue) }
        let failed = textKey?.hasSuffix(Self.unansweredMark) == true
        if bio == nil, let text = old.bio, failed || wantedHere(old.bioLanguage) {
            bio = text
            bioLanguage = old.bioLanguage
            credits += old.credits.filter { $0.kind == .text }
        }
        if description == nil, old.description != nil, wantedHere(old.descriptionLanguage) {
            description = old.description
            descriptionLanguage = old.descriptionLanguage
        }
    }

    /// "1685–1750", "born 1950", or nil when Wikidata knows no year.
    var years: String? {
        switch (born, died) {
        case (let born?, let died?): "\(born)–\(died)"
        case (let born?, nil): L("born \(String(born))")
        case (nil, let died?): L("died \(String(died))")
        case (nil, nil): nil
        }
    }

    /// The Wikidata description without years, then the years, joined by a comma.
    /// Wikidata repeats the years in some descriptions only, so they come out of the text first.
    var descriptionLine: String? {
        let text = description.map(Self.withoutYears) ?? ""
        let line = [text, years].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
        return line.isEmpty ? nil : line
    }

    /// Takes a bracket with a four-digit year, and a trailing span of years, out of a description.
    static func withoutYears(_ text: String) -> String {
        var result = text
        let patterns = [
            #"\s*[\(\[][^\(\)\[\]]*\b\d{4}\b[^\(\)\[\]]*[\)\]]"#,
            #"[\s,;]*\b(?:c\.|ca\.|born|b\.|died|d\.)?\s*\d{3,4}\s*[–—-]\s*(?:c\.|ca\.)?\s*\d{0,4}\s*$"#,
        ]
        for pattern in patterns {
            guard let expression = try? Regex(pattern) else { continue }
            result = result.replacing(expression, with: "")
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ",;")))
    }
}

/// Paces the person requests to Wikimedia sites by Wikimedia's rules (ADR 0042). It spaces requests to 200 a
/// minute, the limit for a client with a compliant User-Agent. After a throttle it holds every request back.
actor WikimediaPacer {
    static let shared = WikimediaPacer()
    /// 60 seconds over 200 requests.
    static let interval = Duration.milliseconds(300)
    /// Wikimedia asks for at least 5 seconds after a lag error, and after a throttle without Retry-After.
    static let minimumWait = 5.0
    /// A request that would wait longer fails at once, and the caller backs off on its own scale. The hold
    /// stays: no request goes before it ends.
    static let longestWait = 60.0
    /// The longest hold a Retry-After can set. The header comes from the network, and `Duration.seconds`
    /// traps on a value that is not finite or too large.
    static let longestHold = 3600.0

    private let interval: Duration
    private let sleep: @Sendable (Duration) async -> Void
    private let now: @Sendable () -> ContinuousClock.Instant
    private var next: ContinuousClock.Instant
    private var throttles = 0

    init(
        interval: Duration = WikimediaPacer.interval,
        sleep: @escaping @Sendable (Duration) async -> Void = { try? await Task.sleep(for: $0) },
        now: @escaping @Sendable () -> ContinuousClock.Instant = { .now }
    ) {
        self.interval = interval
        self.sleep = sleep
        self.now = now
        self.next = now()
    }

    /// Waits for the request's turn. Returns false, and takes no turn, when a throttle holds requests back
    /// for longer than `longestWait`.
    func wait() async -> Bool {
        let start = max(next, now())
        let delay = start - now()
        guard delay <= .seconds(Self.longestWait) else { return false }
        next = start + interval
        if delay > .zero { await sleep(delay) }
        return true
    }

    /// The seconds until a throttle lets the next request go, or 0.
    var hold: Double {
        let (seconds, attoseconds) = (next - now()).components
        return max(0, Double(seconds) + Double(attoseconds) / 1e18)
    }

    /// Records a throttle and holds every request back for its wait. Returns the wait in seconds, or nil when
    /// the wait is longer than `longestWait` and the request must fail.
    /// The wait is Retry-After, at least 5 seconds, and doubles for each throttle in a row.
    /// A Retry-After that is not a number or is negative counts as absent. One above `longestHold` is cut to it.
    func throttled(retryAfter: Double?) -> Double? {
        throttles += 1
        let header = retryAfter.flatMap { $0.isNaN ? nil : min(max($0, 0), Self.longestHold) } ?? 0
        let wait = max(header, Self.minimumWait * Double(1 << min(throttles - 1, 10)))
        next = max(next, now() + .seconds(wait))
        guard wait <= Self.longestWait else {
            throttles = 0
            return nil
        }
        return wait
    }

    func succeeded() {
        throttles = 0
    }
}

/// Reads person facts from Wikidata, Wikipedia and Wikimedia Commons, one person at a time. A test stubs the
/// fetch closure. A missing part gives nil. A failed request throws.
struct PersonFactsService: Sendable {
    static let wikidata = URL(string: "https://www.wikidata.org/w/api.php")!
    static let commons = URL(string: "https://commons.wikimedia.org/w/api.php")!
    /// The summary service of the Wikipedia edition in a language.
    static func wikipedia(_ language: AppLanguage) -> URL {
        URL(string: "https://\(language.rawValue).wikipedia.org/api/rest_v1/page/summary/")!
    }
    /// Wikidata items of occupation "composer".
    static let composerOccupation = "Q36834"

    /// Hosts that a link or a picture from Wikimedia JSON may point to. The JSON is untrusted: a URL outside
    /// this list is dropped, so that no request leaves the app for a host that a page editor chose.
    /// Commons answers a scaled picture (`iiurlwidth`) with a URL on thumb.wikimedia.org, not upload.
    static var trustedHosts: Set<String> {
        Set(AppLanguage.available().map { "\($0.rawValue).wikipedia.org" }).union([
            "upload.wikimedia.org", "thumb.wikimedia.org", "commons.wikimedia.org", "www.wikidata.org",
        ])
    }
    /// The seconds that one request may take.
    static let timeout: TimeInterval = 15

    /// The replica lag in seconds above which the Action API refuses a request, as Wikimedia recommends.
    static let maxlag = "5"

    var fetch = Web.network
    var pacer = WikimediaPacer.shared
    var now: @Sendable () -> Date = { .now }
    /// The languages of descriptions and biographies, read at each request so that a change applies at once.
    var textLanguages: @Sendable () -> TextLanguages = { Localization.shared.textLanguages }

    /// The URL when it is https and its host is on the list, else nil.
    static func trusted(_ url: URL?) -> URL? {
        guard let url, url.scheme?.lowercased() == "https", let host = url.host?.lowercased(),
            trustedHosts.contains(host)
        else { return nil }
        return url
    }

    /// Composers by name. The search takes the occupation as a filter, so that "Strauss" finds composers only.
    func composers(named name: String) async throws -> [PersonMatch] {
        guard let phrase = Self.phrase(name) else { return [] }
        return try await matches(search: "\"\(phrase)\" haswbstatement:P106=\(Self.composerOccupation)")
    }

    /// Manual choices must include namesakes outside the automatically selected occupation.
    func people(named name: String) async throws -> [PersonMatch] {
        guard let phrase = Self.phrase(name) else { return [] }
        return try await matches(search: "\"\(phrase)\"")
    }

    /// The Wikidata item of a performer. The search runs first for items that hold a MusicBrainz artist ID
    /// (P434), then without that filter. The first search takes its first hit. The second takes a hit
    /// only when its name is the tag's name, because an unfiltered hit can be anything. Nil: no item.
    func performer(named name: String) async throws -> PersonMatch? {
        guard let phrase = Self.phrase(name) else { return nil }
        if let found = try await matches(search: "\"\(phrase)\" haswbstatement:P434").first { return found }
        let wanted = PersonFactsStore.fold(phrase)
        return try await matches(search: "\"\(phrase)\"").first { PersonFactsStore.fold($0.name) == wanted }
    }

    /// A tag as one search phrase, so that search syntax in a tag stays text.
    private static func phrase(_ name: String) -> String? {
        let text = name.filter { $0 != "\"" && $0 != "\\" }.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    /// The person of a MusicBrainz artist ID, found by P434. This does not read an ID from the tags.
    func person(musicBrainzArtist id: String) async throws -> PersonMatch? {
        guard UUID(uuidString: id) != nil else { return nil }
        return try await matches(search: "haswbstatement:P434=\(id.lowercased())").first
    }

    /// The facts, the bio and the portrait of one item.
    func facts(qid: String) async throws -> PersonFacts? {
        guard Self.isQID(qid) else { return nil }
        let texts = textLanguages()
        let answer = try await items([qid], props: "labels|descriptions|claims|sitelinks", texts)
        guard let item = answer?.item(qid) else { return nil }
        var facts = Self.parse(item, qid: qid, languages: texts.wanted)
        facts.sitelinkCount = item.sitelinks?.value?.count ?? 0
        if let title = item.wikipediaTitle() {
            do {
                facts.pageViews = try await pageViews(title: title)
            } catch Web.Failure.http(let status) where (400..<500).contains(status) && status != 429 {
                // A client error, such as 404 for an article without views, answers the same on every try.
            } catch {
                facts.pageViewsUnread = true
            }
        }
        facts.textKey = texts.key
        facts.credits.append(
            PersonCredit(kind: .facts, text: "Wikidata, CC0", url: URL(string: "https://www.wikidata.org/wiki/\(qid)")))
        // The article of the app language wins; the fallback language gives its article when there is none.
        // A request that failed is no answer: the text is kept as incomplete, and a later pass asks again.
        var answered = true
        for language in texts.wanted {
            guard let title = item.wikipediaTitle(language) else { continue }
            // The text and the picture are extras: a failure there leaves the facts.
            do {
                if let summary = try await bio(title: title, language: language) {
                    facts.bio = summary.text
                    facts.bioLanguage = language.rawValue
                    facts.credits.append(
                        PersonCredit(kind: .text, text: "Wikipedia, CC BY-SA 4.0", url: summary.page))
                    break
                }
            } catch {
                answered = false
            }
        }
        if !answered { facts.textKey = texts.key + PersonFacts.unansweredMark }
        if let file = item.pictureFile {
            do {
                if let found = try await portrait(file: file) {
                    facts.portrait = found.portrait
                    facts.credits.append(found.credit)
                }
            } catch {
                // A failed request is no answer: the facts stay, and the background pass asks Commons again.
                facts.pictureUnread = true
                facts.pictureFile = file
            }
        }
        return facts
    }

    /// A complete UTC month avoids comparing partial months between background passes.
    private func pageViews(title: String) async throws -> Int? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        guard let current = calendar.dateInterval(of: .month, for: now())?.start,
            let start = calendar.date(byAdding: .month, value: -1, to: current),
            let end = calendar.date(byAdding: .day, value: -1, to: current),
            let segment = title.replacingOccurrences(of: " ", with: "_")
                .addingPercentEncoding(withAllowedCharacters: Self.segmentCharacters)
        else { return nil }
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "yyyyMMdd'00'"
        let base = "https://wikimedia.org/api/rest_v1/metrics/pageviews/per-article/en.wikipedia.org/all-access/user/"
        guard
            let url = URL(
                string: base + segment + "/monthly/" + formatter.string(from: start) + "/" + formatter.string(from: end)
            )
        else { return nil }
        struct Answer: Decodable {
            struct Item: Decodable { var views: Int }
            var items: [Item]
        }
        let answer = try await JSONDecoder().decode(Answer.self, from: send(url).body())
        guard answer.items.count == 1, let views = answer.items.first?.views, views >= 0 else { return nil }
        return views
    }

    // MARK: Search

    private func matches(search: String) async throws -> [PersonMatch] {
        let texts = textLanguages()
        let found = try await get(
            Self.wikidata, ["action": "query", "list": "search", "srsearch": search, "srlimit": "10"])
        let titles = (found?.query?.search ?? []).map(\.title).filter(Self.isQID)
        guard !titles.isEmpty else { return [] }
        let labels = try await items(titles, props: "labels|descriptions", texts)
        return titles.compactMap { qid in
            labels?.item(qid).map { Self.parse($0, qid: qid, languages: texts.wanted) }
        }.map { PersonMatch(qid: $0.qid, name: $0.name, description: $0.description) }
    }

    private func items(_ qids: [String], props: String, _ texts: TextLanguages) async throws -> ActionAnswer? {
        try await get(
            Self.wikidata,
            [
                "action": "wbgetentities", "ids": qids.joined(separator: "|"), "props": props,
                "languages": Self.labelLanguages(texts),
            ])
    }

    private func bio(title: String, language: AppLanguage) async throws -> (text: String, page: URL?)? {
        // A title is one path segment: a slash in it is text.
        let segment = title.replacingOccurrences(of: " ", with: "_")
            .addingPercentEncoding(withAllowedCharacters: Self.segmentCharacters)
        guard let segment, let url = URL(string: Self.wikipedia(language).absoluteString + segment) else { return nil }
        let answer = try await send(url)
        if answer.status == 404 { return nil }
        struct Summary: Decodable {
            var extract: String?
            var contentUrls: [String: [String: String]]?
        }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let summary = try decoder.decode(Summary.self, from: answer.body())
        guard let text = summary.extract?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty
        else { return nil }
        let page = summary.contentUrls?["desktop"]?["page"]
        let article = URL(string: "https://\(language.rawValue).wikipedia.org/wiki/" + segment)
        return (text, Self.trusted(page.flatMap { URL(string: $0) }) ?? article)
    }

    /// The picture of a Commons file with its credit. Nil when Commons has no usable picture for the file.
    func portrait(file: String) async throws -> (portrait: PersonPortrait, credit: PersonCredit)? {
        let answer = try await get(
            Self.commons,
            [
                "action": "query", "titles": "File:\(file)", "prop": "imageinfo", "iiprop": "url|size|extmetadata",
                "iiurlwidth": "1280",
            ])
        return Self.parsePortrait(answer)
    }

    private static let segmentCharacters = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))

    /// An Action API request. It carries maxlag, as Wikimedia asks of clients that run without a person waiting.
    private func get(_ base: URL, _ query: KeyValuePairs<String, String>) async throws -> ActionAnswer? {
        let items = query.map { URLQueryItem(name: $0.key, value: $0.value) }
        let common = [URLQueryItem(name: "format", value: "json"), URLQueryItem(name: "maxlag", value: Self.maxlag)]
        return try await ActionAnswer(send(base.appending(queryItems: items + common)).body())
    }

    /// Sends a request when the pacer allows it. A throttle (429, a 503 with Retry-After, or a maxlag error)
    /// sends it again after the pacer's wait. A long hold fails the request with 429 and sends nothing.
    /// A 503 without Retry-After comes from the cache layer, and Wikimedia asks clients not to repeat it at once.
    private func send(_ url: URL) async throws -> Web.Response {
        while true {
            guard await pacer.wait() else { throw Web.Failure.http(429) }
            let response = try await fetch(Web.request(url, timeout: Self.timeout))
            guard Self.isThrottle(response) else {
                await pacer.succeeded()
                return response
            }
            guard await pacer.throttled(retryAfter: response.retryAfter) != nil else {
                throw Web.Failure.http(response.status == 200 ? 503 : response.status)
            }
        }
    }

    static func isThrottle(_ response: Web.Response) -> Bool {
        switch response.status {
        case 429: return true
        case 503: return response.retryAfter != nil
        // The Action API answers a lag above maxlag with status 200 and this error code.
        case 200..<300: return ActionAnswer(response.data)?.error?.code == "maxlag"
        default: return false
        }
    }

    // MARK: Parsing

    static func isQID(_ text: String) -> Bool {
        text.count > 1 && text.hasPrefix("Q") && text.dropFirst().allSatisfy(\.isASCII)
            && text.dropFirst().allSatisfy(\.isNumber)
    }

    /// The languages that a Wikidata request asks for: the wanted ones, and English for the name.
    static func labelLanguages(_ texts: TextLanguages) -> String {
        var codes = texts.wanted.map(\.rawValue)
        if !codes.contains(AppLanguage.source.rawValue) { codes.append(AppLanguage.source.rawValue) }
        return codes.joined(separator: "|")
    }

    /// `languages` are the wanted text languages, best first. The name is in the source language when Wikidata has
    /// it: the name settles which item a tag stands for, and a listener's tag is the name that the app shows.
    static func parse(_ item: WikidataItem, qid: String, languages: [AppLanguage] = [.source]) -> PersonFacts {
        let codes = languages.map(\.rawValue)
        let labels = item.labels?.value ?? [:]
        let descriptions = item.descriptions?.value ?? [:]
        let name = ([AppLanguage.source.rawValue] + codes).lazy.compactMap { labels[$0]?.value }.first
        let language = codes.first { descriptions[$0] != nil }
        let claims = item.claims?.value
        var facts = PersonFacts(
            qid: qid, name: name ?? qid, description: language.flatMap { descriptions[$0]?.value },
            born: WikidataItem.best(claims?.born)?.year, died: WikidataItem.best(claims?.died)?.year,
            activeFrom: WikidataItem.best(claims?.activeFrom)?.year)
        facts.descriptionLanguage = language
        return facts
    }

    static func parsePortrait(_ answer: ActionAnswer?) -> (portrait: PersonPortrait, credit: PersonCredit)? {
        guard let info = answer?.query?.pages?.values.first?.imageinfo?.first,
            let url = trusted(info.thumburl ?? info.url)
        else { return nil }
        func field(_ key: String) -> String { plain(info.extmetadata?.value?[key]?.value?.value ?? "") }
        let author = field("Artist")
        let filePage = trusted(info.descriptionurl)
        let text = [author.isEmpty ? L("Unknown author") : author, field("LicenseShortName"), "Wikimedia Commons"]
            .filter { !$0.isEmpty }.joined(separator: ", ")
        let portrait = PersonPortrait(
            url: url, page: filePage, original: trusted(info.url), width: info.width, height: info.height)
        return (portrait, PersonCredit(kind: .picture, text: text, url: filePage))
    }

    /// Commons gives the author as HTML, sometimes as a file name. This keeps the words.
    static func plain(_ html: String) -> String {
        let text = decodeEntities(html.replacing(try! Regex("<[^>]*>"), with: ""))
            .replacing(try! Regex(#"\s+"#), with: " ")
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// One pass, so that "&amp;lt;" comes out as "&lt;" and not as "<".
    static func decodeEntities(_ text: String) -> String {
        let named = ["amp": "&", "quot": "\"", "apos": "'", "lt": "<", "gt": ">", "nbsp": " "]
        var result = ""
        var rest = Substring(text)
        while let ampersand = rest.firstIndex(of: "&") {
            result += rest[..<ampersand]
            let tail = rest[rest.index(after: ampersand)...]
            guard let end = tail.firstIndex(of: ";"), tail.distance(from: tail.startIndex, to: end) <= 8 else {
                result.append("&")
                rest = tail
                continue
            }
            let name = String(tail[..<end])
            var decoded: String?
            if name.hasPrefix("#x") || name.hasPrefix("#X") {
                decoded = UInt32(name.dropFirst(2), radix: 16).flatMap(Unicode.Scalar.init).map { String($0) }
            } else if name.hasPrefix("#") {
                decoded = UInt32(name.dropFirst()).flatMap(Unicode.Scalar.init).map { String($0) }
            } else {
                decoded = named[name]
            }
            if let decoded {
                result += decoded
                rest = tail[tail.index(after: end)...]
            } else {
                result.append("&")
                rest = tail
            }
        }
        return result + rest
    }
}
