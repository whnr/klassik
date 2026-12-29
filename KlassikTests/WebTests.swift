import Foundation
import Synchronization
import Testing

@testable import Klassik

/// The rules of the services for each request (ADRs 0011 and 0042), seen at the fetch of each source.
struct WebTests {
    private final class Sent: Sendable {
        private let requests = Mutex<[URLRequest]>([])
        let answer: Web.Response

        init(_ body: String = "{}", status: Int = 200) {
            answer = Web.Response(data: Data(body.utf8), status: status)
        }

        var fetch: Web.Fetch {
            { request in
                self.requests.withLock { $0.append(request) }
                return self.answer
            }
        }

        var hosts: Set<String> { Set(requests.withLock { $0 }.compactMap { $0.url?.host() }) }
        var agents: Set<String> {
            Set(requests.withLock { $0 }.map { $0.value(forHTTPHeaderField: "User-Agent") ?? "none" })
        }
    }

    private static let work = "3c6f04d7-dca0-3f06-b603-0d9d8cecdb27"

    private func expectBot(_ sent: Sent, from host: String) {
        #expect(sent.hosts.contains(host))
        #expect(!sent.agents.isEmpty)
        for agent in sent.agents {
            #expect(agent.hasPrefix("Klassik/"))
            #expect(agent.hasSuffix(" (https://github.com/whnr/klassik) person-facts bot"))
        }
    }

    @Test func aPersonLookupNamesTheBotToEachWikimediaSite() async throws {
        let sent = Sent(RecordedWikimedia.bachEntity)
        let service = PersonFactsService(fetch: sent.fetch, pacer: WikimediaPacer(interval: .zero))
        _ = try await service.facts(qid: "Q1339")
        expectBot(sent, from: "commons.wikimedia.org")
        expectBot(sent, from: "en.wikipedia.org")
        expectBot(sent, from: "wikimedia.org")
    }

    @Test func aPictureDownloadNamesTheBot() async {
        let sent = Sent(status: 404)
        _ = await PortraitLoader.load(URL(string: "https://upload.wikimedia.org/a.jpg")!, fetch: sent.fetch)
        expectBot(sent, from: "upload.wikimedia.org")
    }

    @Test @MainActor func aKeptPictureNamesTheBot() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        // The failed download may leave no temporary folder to remove.
        defer { try? FileManager.default.removeItem(at: folder) }
        let sent = Sent(status: 404)
        await PortraitLoader.keep(
            PersonPortrait(url: URL(string: "https://upload.wikimedia.org/a.jpg")!), replacing: nil,
            screen: PortraitSizeTests.proMax, store: ImageStore(folder: folder), fetch: sent.fetch)
        expectBot(sent, from: "upload.wikimedia.org")
    }

    @Test func aDateQueryNamesTheBotToWikidata() async throws {
        let sent = Sent(#"{"results":{"bindings":[]}}"#)
        _ = try await Wikidata(fetch: sent.fetch, pacer: Pacer(interval: 0)).published(musicBrainzIDs: [Self.work])
        expectBot(sent, from: "query.wikidata.org")
    }

    @Test func musicBrainzGetsTheNameAndTheContact() async throws {
        let sent = Sent(status: 404)
        _ = try await MusicBrainz(fetch: sent.fetch, pacer: Pacer(interval: 0)).work(id: Self.work)
        let agent = try #require(sent.agents.first)
        #expect(sent.hosts == ["musicbrainz.org"] && sent.agents.count == 1)
        #expect(agent.hasPrefix("Klassik/") && agent.hasSuffix(" ( https://github.com/whnr/klassik )"))
    }

    @Test func aLookupFailureHasAPlainSentence() {
        let unavailable = "The lookup service is unavailable. Klassik tries again by itself."
        #expect(Web.lookupErrorText(Web.Failure.http(503)) == unavailable)
        #expect(Web.lookupErrorText(URLError(.timedOut)) == unavailable)
        let offline = "The lookup needs an internet connection. Klassik tries again by itself."
        for code in [URLError.Code.notConnectedToInternet, .networkConnectionLost, .dataNotAllowed] {
            #expect(Web.lookupErrorText(URLError(code)) == offline)
        }
    }

    @Test func retryAfterAcceptsAnHTTPDate() {
        #expect(Web.retryAfter("120", now: .distantPast) == 120)
        let now = Date(timeIntervalSince1970: 0)
        #expect(Web.retryAfter("Thu, 01 Jan 1970 00:01:00 GMT", now: now) == 60)
    }

    @Test(arguments: [0, 199, 300, 404, 503])
    func onlyASuccessHasABody(status: Int) throws {
        #expect(throws: Web.Failure.http(status)) { try Web.Response(data: Data(), status: status).body() }
        #expect(try Web.Response(data: Data("a".utf8), status: 204).body() == Data("a".utf8))
    }
}
