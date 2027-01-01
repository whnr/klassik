import Foundation
import Testing

@testable import Klassik

private final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var date: Date
    init(_ date: Date) { self.date = date }
    var now: Date { lock.withLock { date } }
    func advance(days: Double) { lock.withLock { date = date.addingTimeInterval(days * 86_400) } }
}

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    private var log: [Int] = []
    func next() -> Int {
        lock.withLock {
            defer { value += 1 }
            return value
        }
    }
    var count: Int { lock.withLock { value } }
    func record(_ seconds: Int) { lock.withLock { log.append(seconds) } }
    var seconds: [Int] { lock.withLock { log } }
}

/// The page views that Wikimedia answers. Nil answers 503.
private final class ViewsAnswer: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Int?
    var count: Int? {
        get { lock.withLock { value } }
        set { lock.withLock { value = newValue } }
    }
}

/// The pictures that the sweep hands on, with the picture that each person had before.
@MainActor private final class KeptFlag {
    var value: Bool
    init(_ value: Bool) { self.value = value }
}

@MainActor private final class PictureLog {
    private(set) var found: [PersonPortrait] = []
    private(set) var old: [PersonPortrait?] = []
    func add(_ portrait: PersonPortrait, _ before: PersonPortrait?) {
        found.append(portrait)
        old.append(before)
    }
}

@MainActor
struct PersonSweepTests {
    static let bach = Person(kind: .composer, tag: "Johann Sebastian Bach")
    nonisolated static let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func makeStore(
        cache: String? = nil, fetch: Web.Fetch? = nil
    ) throws -> (store: PersonFactsStore, stub: PersonStub) {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).json")
        if let cache { try Data(cache.utf8).write(to: url) }
        let stub = PersonStub(PersonStub.bachRules)
        let service = PersonFactsService(fetch: fetch ?? stub.fetch, pacer: WikimediaPacer(interval: .zero))
        return (PersonFactsStore(service: service, cacheURL: url), stub)
    }

    /// A saved cache with one person. `born` and `died` are years; the person is checked at `checked` seconds.
    private func cache(tag: String, born: Int, died: Int?, checked: Date, kind: String = "composer") -> String {
        let death = died.map { ",\"died\":\($0)" } ?? ""
        let facts = "{\"qid\":\"Q1\",\"name\":\"\(tag)\",\"born\":\(born)\(death),\"credits\":[]}"
        let stamp = checked.timeIntervalSinceReferenceDate
        let resolution =
            kind == "composer"
            ? "\"composers\":{\"\(tag)\":{\"person\":{\"_0\":\"Q1\"}}},\"performers\":{}"
            : "\"composers\":{},\"performers\":{\"\(tag)\":\"Q1\"}"
        return "{\"people\":{\"Q1\":\(facts)},\(resolution),\"artists\":{},\"chosen\":[],\"inputs\":{},"
            + "\"checked\":{\"\(kind):\(tag)\":\(stamp)},\"version\":\(PersonFactsStore.Cache.version)}"
    }

    @Test func aSingleFullNameHitNeedsNoSeparateLabelRequest() async throws {
        let (store, stub) = try makeStore()
        let sweep = PersonSweep(store: store, now: { Self.start })
        await sweep.run([Self.bach])
        let items = stub.requests.filter { $0.contains("action=wbgetentities") }
        #expect(items.count == 1)
        #expect(store.facts(of: Self.bach)?.born == 1685)
    }

    @Test func thePeoplePassResumesAfterBackgroundExpiry() async throws {
        let (store, _) = try makeStore()
        let sweep = PersonSweep(store: store, now: { Self.start })
        sweep.start([Self.bach])
        sweep.expireBackgroundPass()
        // The next background run can expire before it starts a pass.
        sweep.expireBackgroundPass()
        sweep.resumeAfterBackgroundExpiry()
        await sweep.finish()
        #expect(store.facts(of: Self.bach)?.born == 1685)
    }

    @Test func aReturnWithoutExpiryStartsNoPeoplePass() async throws {
        let (store, stub) = try makeStore()
        let sweep = PersonSweep(store: store, now: { Self.start })
        sweep.start([Self.bach])
        sweep.stop()
        sweep.resumeAfterBackgroundExpiry()
        #expect(!sweep.isRunning)
        await sweep.finish()
        #expect(stub.requests.isEmpty)
    }

    @Test func anExpiryBeforeAnyPassKeepsTheCounts() async throws {
        let (store, _) = try makeStore()
        let sweep = PersonSweep(store: store, now: { Self.start })
        sweep.measure([Self.bach])
        sweep.expireBackgroundPass()
        sweep.resumeAfterBackgroundExpiry()
        #expect(!sweep.isRunning)
        #expect(sweep.counts[.composer]?.total == 1)
    }

    /// An expired background task ends while the pass that the return started still runs.
    @Test(.timeLimit(.minutes(1))) func aCancelledWaitDoesNotWaitForTheNextPass() async throws {
        let gate = Gate()
        let (started, signal) = AsyncStream.makeStream(of: Void.self)
        let (store, _) = try makeStore(fetch: { _ in
            signal.yield()
            await gate.wait()
            return .init(data: Data(PersonStub.search([]).utf8), status: 200)
        })
        let sweep = PersonSweep(store: store, now: { Self.start })
        sweep.start([Self.bach])
        var requests = started.makeAsyncIterator()
        _ = await requests.next()
        sweep.expireBackgroundPass()
        sweep.resumeAfterBackgroundExpiry()
        let expired = Task { await sweep.finish() }
        expired.cancel()
        await expired.value
        #expect(sweep.isRunning)
        sweep.stop()
        await sweep.finish()
    }

    @Test func aSlowComposerDoesNotHoldTheNextComposer() async throws {
        let gate = Gate()
        let bach = Self.bach.tag
        let (started, signal) = AsyncStream.makeStream(of: Void.self)
        let (store, _) = try makeStore(fetch: { request in
            let url = request.url?.absoluteString.removingPercentEncoding ?? ""
            if url.contains(bach) {
                signal.yield()
                await gate.wait()
            }
            return .init(data: Data(PersonStub.search([]).utf8), status: 200)
        })
        let sweep = PersonSweep(store: store, now: { Self.start })
        let other = Person.composer("Other Composer")
        let pass = Task { await sweep.run([Self.bach, other]) }
        defer {
            gate.open()
            pass.cancel()
        }
        var requests = started.makeAsyncIterator()
        _ = await requests.next()
        for _ in 0..<100 where store.cache.checked[other.key] == nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(store.cache.checked[other.key] == Self.start)
        #expect(store.cache.checked[Self.bach.key] == nil)
        gate.open()
        await pass.value
        #expect(store.cache.checked[Self.bach.key] == Self.start)
    }

    @Test func aNewPersonIsLookedUpAndSettled() async throws {
        let (store, stub) = try makeStore()
        let sweep = PersonSweep(store: store, now: { Self.start })
        await sweep.run([Self.bach])
        #expect(store.facts(of: .composer(Self.bach.tag))?.name == "Johann Sebastian Bach")
        #expect(store.cache.checked[Self.bach.key] == Self.start)
        #expect(sweep.state == .upToDate)
        #expect(!stub.requests.isEmpty)
    }

    @Test func eachLookupKeepsThePictureAndALaterLookupFetchesItAgain() async throws {
        let (store, _) = try makeStore()
        let clock = TestClock(Self.start)
        let log = PictureLog()
        let sweep = PersonSweep(
            store: store, now: { clock.now }, jitter: { 0 },
            pictures: { portrait, old in
                log.add(portrait, old)
                return .kept
            })
        await sweep.run([Self.bach])
        await sweep.finish()
        #expect(log.found.map(\.url.absoluteString) == ["https://thumb.wikimedia.org/bach-1200.jpg"])
        #expect(log.old == [nil])
        clock.advance(days: Double(PersonSweep.deadDays) + PersonSweep.jitterDays + 1)
        await sweep.run([Self.bach])
        await sweep.finish()
        #expect(log.found.count == 2)
        #expect(log.old.count == 2)
        #expect(log.old[1] == log.found[0])
    }

    @Test func aCheckedPersonGetsItsMissingPictureWithoutAnotherMetadataLookup() async throws {
        let (store, stub) = try makeStore()
        let initial = PersonSweep(store: store, now: { Self.start })
        await initial.run([Self.bach])
        await initial.finish()
        let checked = store.cache.checked
        let requests = stub.requests.count
        let log = PictureLog()
        let sweep = PersonSweep(
            store: store, now: { Self.start },
            pictures: { portrait, old in
                log.add(portrait, old)
                return .kept
            }, hasPicture: { _ in false })
        await sweep.run([Self.bach])
        await sweep.finish()
        #expect(log.found.count == 1)
        #expect(store.cache.checked == checked)
        #expect(stub.requests.count == requests)
        #expect(store.cache.picturePending.isEmpty)
    }

    @Test func aKeptPictureIsNotFetchedAgainAndALaterPassQueuesAMissingOne() async throws {
        let (store, _) = try makeStore()
        let initial = PersonSweep(store: store, now: { Self.start })
        await initial.run([Self.bach])
        await initial.finish()
        let log = PictureLog()
        let kept = KeptFlag(true)
        let sweep = PersonSweep(
            store: store, now: { Self.start },
            pictures: { portrait, old in
                log.add(portrait, old)
                return .kept
            }, hasPicture: { _ in kept.value })
        await sweep.run([Self.bach])
        await sweep.finish()
        #expect(log.found.isEmpty)
        kept.value = false
        await sweep.run([Self.bach])
        await sweep.finish()
        #expect(log.found.count == 1)
    }

    @Test func aFailedPictureRetriesBeforeMetadataExpires() async throws {
        let (store, stub) = try makeStore()
        let attempts = Counter()
        let sweep = PersonSweep(
            store: store, now: { Self.start },
            pictures: { _, _ in
                attempts.next() > 0 ? .kept : .failed
            })
        await sweep.run([Self.bach])
        await sweep.finish()
        #expect(store.cache.picturePending.count == 1)
        let checked = store.cache.checked
        let requests = stub.requests.count
        await sweep.run([Self.bach])
        await sweep.finish()
        #expect(store.cache.picturePending.isEmpty)
        #expect(store.cache.checked == checked)
        #expect(stub.requests.count == requests)
    }

    /// A fetch that fails the first `times` Commons requests and answers the rest from the Bach rules.
    private func commonsFailing(times: Int) -> Web.Fetch {
        let stub = PersonStub(PersonStub.bachRules)
        let attempts = Counter()
        return { request in
            let url = request.url?.absoluteString ?? ""
            if url.contains("commons.wikimedia.org"), attempts.next() < times { throw URLError(.networkConnectionLost) }
            return try await stub.fetch(request)
        }
    }

    @Test func aFailedCommonsRequestLeavesThePersonOpenUntilThePictureArrives() async throws {
        let (store, _) = try makeStore(fetch: commonsFailing(times: PersonSweep.triesPerPass))
        let log = PictureLog()
        let clock = TestClock(Self.start)
        let sweep = PersonSweep(
            store: store, now: { clock.now }, sleep: { _ in },
            pictures: { portrait, old in
                log.add(portrait, old)
                return .kept
            })
        await sweep.run([Self.bach])
        await sweep.finish()
        #expect(store.facts(of: .composer(Self.bach.tag))?.born == 1685)
        #expect(store.facts(of: .composer(Self.bach.tag))?.portrait == nil)
        #expect(store.cache.checked[Self.bach.key] == nil)
        // The picture waits its short wait, not the cadence of the person.
        #expect(sweep.plan([Self.bach]).new.isEmpty)
        clock.advance(days: PersonSweep.pictureWaitHours / 24)
        #expect(sweep.plan([Self.bach]).new == [Self.bach])
        await sweep.run([Self.bach])
        await sweep.finish()
        let facts = try #require(store.facts(of: .composer(Self.bach.tag)))
        #expect(facts.portrait?.url.absoluteString == "https://thumb.wikimedia.org/bach-1200.jpg")
        #expect(facts.pictureUnread == nil)
        #expect(store.cache.checked[Self.bach.key] == clock.now)
        #expect(store.cache.pictureWait[Self.bach.key] == nil)
        #expect(store.cache.pictureFailures[Self.bach.key] == nil)
        #expect(log.found.count == 1)
    }

    @Test func failedPageViewsAskAgainAfterADayAndKeepTheOldViews() async throws {
        let stub = PersonStub(PersonStub.bachRules)
        let views = ViewsAnswer()
        let (store, _) = try makeStore(fetch: { request in
            guard request.url?.absoluteString.contains("metrics/pageviews") == true else {
                return try await stub.fetch(request)
            }
            guard let count = views.count else { return .init(data: Data(), status: 503) }
            return .init(data: Data("{\"items\":[{\"views\":\(count)}]}".utf8), status: 200)
        })
        let clock = TestClock(Self.start)
        let sweep = PersonSweep(store: store, now: { clock.now }, sleep: { _ in }, jitter: { 0 })
        await sweep.run([Self.bach])
        #expect(store.facts(of: .composer(Self.bach.tag))?.pageViews == nil)
        #expect(store.facts(of: .composer(Self.bach.tag))?.pageViewsUnread == true)
        #expect(store.cache.checked[Self.bach.key] == Self.start)
        #expect(store.cache.due[Self.bach.key] == Self.start.addingTimeInterval(PersonSweep.pageViewsWaitDays * 86_400))
        clock.advance(days: PersonSweep.pageViewsWaitDays)
        #expect(sweep.plan([Self.bach]).due == [Self.bach])
        views.count = 120
        await sweep.run([Self.bach])
        var facts = try #require(store.facts(of: .composer(Self.bach.tag)))
        #expect(facts.pageViews == 120)
        #expect(facts.pageViewsUnread == nil)
        let checked = clock.now
        #expect(store.cache.due[Self.bach.key] == checked.addingTimeInterval(Double(PersonSweep.deadDays) * 86_400))
        clock.advance(days: Double(PersonSweep.deadDays))
        views.count = nil
        await sweep.run([Self.bach])
        facts = try #require(store.facts(of: .composer(Self.bach.tag)))
        #expect(facts.pageViews == 120)
        #expect(facts.pageViewsUnread == true)
        #expect(store.cache.due[Self.bach.key] == clock.now.addingTimeInterval(PersonSweep.pageViewsWaitDays * 86_400))
    }

    @Test func aLastingCommonsFailureSendsNoThirdRequestInTheWait() async throws {
        let commons = Counter()
        let stub = PersonStub(PersonStub.bachRules)
        let (store, _) = try makeStore(fetch: { request in
            if request.url?.absoluteString.contains("commons.wikimedia.org") == true {
                _ = commons.next()
                throw URLError(.networkConnectionLost)
            }
            return try await stub.fetch(request)
        })
        let clock = TestClock(Self.start)
        let sweep = PersonSweep(store: store, now: { clock.now }, sleep: { _ in })
        await sweep.run([Self.bach])
        await sweep.run([Self.bach])
        #expect(commons.count == PersonSweep.triesPerPass)
        sweep.measure([Self.bach])
        #expect(sweep.state == .upToDate)
        // The first wait is one hour: no request before it, one more pass after it, then a wait of two hours.
        clock.advance(days: (PersonSweep.pictureWaitHours * 3600 - 1) / 86_400)
        await sweep.run([Self.bach])
        #expect(commons.count == PersonSweep.triesPerPass)
        clock.advance(days: 1.0 / 86_400)
        await sweep.run([Self.bach])
        #expect(commons.count == 2 * PersonSweep.triesPerPass)
        #expect(store.cache.pictureFailures[Self.bach.key] == 2)
        let wait = try #require(store.cache.pictureWait[Self.bach.key])
        #expect(wait == clock.now.addingTimeInterval(2 * PersonSweep.pictureWaitHours * 3600))
    }

    @Test func aRetryAsksCommonsOnly() async throws {
        let stub = PersonStub(PersonStub.bachRules)
        let sent = NameLog()
        let failures = Counter()
        let tries = PersonSweep.triesPerPass
        let (store, _) = try makeStore(fetch: { request in
            let url = request.url?.absoluteString.removingPercentEncoding ?? ""
            sent.append(url)
            if url.contains("commons.wikimedia.org"), failures.next() < tries {
                throw URLError(.networkConnectionLost)
            }
            return try await stub.fetch(request)
        })
        let clock = TestClock(Self.start)
        let sweep = PersonSweep(store: store, now: { clock.now }, sleep: { _ in })
        await sweep.run([Self.bach])
        // The second try of the pass asks Commons only.
        #expect(sent.names.filter { $0.contains("en.wikipedia.org/api/rest_v1/page/summary/") }.count == 1)
        #expect(sent.names.filter { $0.contains("metrics/pageviews/per-article/") }.count == 1)
        #expect(sent.names.filter { $0.contains("commons.wikimedia.org") }.count == PersonSweep.triesPerPass)
        let before = sent.names.count
        clock.advance(days: PersonSweep.pictureWaitHours / 24)
        await sweep.run([Self.bach])
        let retry = Array(sent.names.dropFirst(before))
        #expect(retry.count == 1)
        #expect(retry.allSatisfy { $0.contains("commons.wikimedia.org") })
        let facts = try #require(store.facts(of: .composer(Self.bach.tag)))
        #expect(facts.portrait?.url.absoluteString == "https://thumb.wikimedia.org/bach-1200.jpg")
        #expect(facts.credits.filter { $0.kind == .picture }.count == 1)
        #expect(facts.bio == "Johann Sebastian Bach was a German composer.")
        #expect(store.cache.checked[Self.bach.key] == clock.now)
    }

    @Test func aGoneItemClearsAnUnreadPicture() async throws {
        let old = Self.start.addingTimeInterval(-400 * 86_400)
        let saved = cache(tag: Self.bach.tag, born: 1685, died: 1750, checked: old)
            .replacingOccurrences(of: "\"version\":\(PersonFactsStore.Cache.version)", with: "\"version\":1")
        let gone = PersonStub([("ids=Q1&", "{\"entities\":{\"Q1\":{\"id\":\"Q1\",\"missing\":\"\"}}}")])
        let (store, _) = try makeStore(cache: saved, fetch: gone.fetch)
        #expect(store.facts(of: .composer(Self.bach.tag))?.pictureUnread == true)
        let sweep = PersonSweep(store: store, now: { Self.start }, sleep: { _ in })
        await sweep.run([Self.bach])
        #expect(store.facts(of: .composer(Self.bach.tag))?.pictureUnread == nil)
        #expect(store.facts(of: .composer(Self.bach.tag))?.born == 1685)
        #expect(store.cache.checked[Self.bach.key] == Self.start)
        sweep.measure([Self.bach])
        #expect(sweep.state == .upToDate)
    }

    @Test func aRefreshWithAFailedCommonsRequestKeepsTheStoredPicture() async throws {
        let old = Self.start.addingTimeInterval(-400 * 86_400)
        let picture = "\"portrait\":{\"url\":\"https://thumb.wikimedia.org/old.jpg\"},\"credits\":[]"
        let saved = cache(tag: "Johann Sebastian Bach", born: 1685, died: 1750, checked: old)
            .replacingOccurrences(of: "\"Q1\"", with: "\"Q1339\"").replacingOccurrences(of: "Q1:", with: "Q1339:")
            .replacingOccurrences(of: "\"credits\":[]", with: picture)
        let (store, _) = try makeStore(cache: saved, fetch: commonsFailing(times: .max))
        let sweep = PersonSweep(store: store, now: { Self.start }, sleep: { _ in })
        await sweep.run([Self.bach])
        let facts = try #require(store.facts(of: .composer(Self.bach.tag)))
        #expect(facts.bio == "Johann Sebastian Bach was a German composer.")
        #expect(facts.portrait?.url.absoluteString == "https://thumb.wikimedia.org/old.jpg")
        #expect(store.cache.checked[Self.bach.key] == old)
    }

    @Test func factsSavedWithoutAPictureByAnOlderBuildGetOneNewCheck() async throws {
        let saved = cache(tag: "Johann Sebastian Bach", born: 1685, died: 1750, checked: Self.start)
            .replacingOccurrences(of: "\"Q1\"", with: "\"Q1339\"").replacingOccurrences(of: "Q1:", with: "Q1339:")
            .replacingOccurrences(of: "\"version\":\(PersonFactsStore.Cache.version)", with: "\"version\":1")
        let (store, stub) = try makeStore(cache: saved)
        let sweep = PersonSweep(store: store, now: { Self.start })
        #expect(sweep.plan([Self.bach]).due == [Self.bach])
        await sweep.run([Self.bach])
        await sweep.finish()
        #expect(stub.requests.contains { $0.contains("commons.wikimedia.org") })
        #expect(store.facts(of: .composer(Self.bach.tag))?.portrait != nil)
        #expect(sweep.plan([Self.bach]).due.isEmpty)
    }

    @Test(arguments: [true, false])
    func factsWithoutBestKnownMeasuresRefreshEvenWhenTheListenerChoseTheMatch(checked: Bool) async throws {
        let saved = cache(tag: Self.bach.tag, born: 1685, died: 1750, checked: Self.start)
            .replacingOccurrences(of: "\"Q1\"", with: "\"Q1339\"")
            .replacingOccurrences(of: "\"chosen\":[]", with: "\"chosen\":[\"Johann Sebastian Bach\"]")
            .replacingOccurrences(of: "\"version\":\(PersonFactsStore.Cache.version)", with: "\"version\":2")
        var object = try #require(JSONSerialization.jsonObject(with: Data(saved.utf8)) as? [String: Any])
        if !checked { object["checked"] = [String: Date]() }
        let stored = String(decoding: try JSONSerialization.data(withJSONObject: object), as: UTF8.self)
        let (store, stub) = try makeStore(cache: stored)
        let sweep = PersonSweep(store: store, now: { Self.start })
        #expect((checked ? sweep.plan([Self.bach]).due : sweep.plan([Self.bach]).new) == [Self.bach])
        await sweep.run([Self.bach])
        await sweep.finish()
        #expect(store.facts(of: .composer(Self.bach.tag))?.sitelinkCount == 1)
        #expect(store.cache.chosen == [Self.bach.tag])
        #expect(!stub.requests.contains { $0.contains("list=search") })
        #expect(sweep.plan([Self.bach]).due.isEmpty)
    }

    @Test func anInterruptedPictureRemainsPendingAcrossRelaunch() async throws {
        let (store, _) = try makeStore()
        let started = Gate()
        let sweep = PersonSweep(
            store: store, now: { Self.start },
            pictures: { _, _ in
                started.open()
                do { try await Task.sleep(for: .seconds(60)) } catch { return .failed }
                return .failed
            })
        await sweep.run([Self.bach])
        for _ in 0..<300 where !started.isOpen { try await Task.sleep(for: .milliseconds(10)) }
        #expect(started.isOpen)
        sweep.stop()
        await sweep.finish()
        await store.saved()
        #expect(store.cache.picturePending.count == 1)
        let json = try #require(String(data: JSONEncoder().encode(store.cache), encoding: .utf8))
        let (restored, stub) = try makeStore(cache: json)
        let log = PictureLog()
        let retry = PersonSweep(
            store: restored, now: { Self.start },
            pictures: { portrait, old in
                log.add(portrait, old)
                return .kept
            })
        await retry.run([Self.bach])
        await retry.finish()
        #expect(log.found.count == 1)
        #expect(stub.requests.isEmpty)
        #expect(restored.cache.picturePending.isEmpty)
        #expect(restored.cache.checked == store.cache.checked)
    }

    @Test func aSecondPassAsksNothingForKnownPeople() async throws {
        let (store, stub) = try makeStore()
        let sweep = PersonSweep(store: store, now: { Self.start })
        await sweep.run([Self.bach])
        let asked = stub.requests.count
        await sweep.run([Self.bach])
        #expect(stub.requests.count == asked)
        #expect(sweep.state == .upToDate)
    }

    @Test func aNewPersonComesBeforeADueOne() throws {
        let old = Self.start.addingTimeInterval(-400 * 86_400)
        let (store, _) = try makeStore(cache: cache(tag: "Old Master", born: 1600, died: 1670, checked: old))
        let sweep = PersonSweep(store: store, now: { Self.start })
        let master = Person(kind: .composer, tag: "Old Master")
        let plan = sweep.plan([master, Self.bach])
        #expect(plan.new == [Self.bach])
        #expect(plan.due == [master])
    }

    @Test func aLivingPersonIsDueAfterAMonthAndADeadOneAfterAYear() throws {
        let clock = TestClock(Self.start)
        let living = cache(tag: "Alive", born: 1960, died: nil, checked: Self.start)
        let dead = cache(tag: "Gone", born: 1700, died: 1760, checked: Self.start)
        let alive = Person(kind: .composer, tag: "Alive")
        let gone = Person(kind: .composer, tag: "Gone")
        let livingSweep = PersonSweep(store: try makeStore(cache: living).store, now: { clock.now })
        let deadSweep = PersonSweep(store: try makeStore(cache: dead).store, now: { clock.now })
        clock.advance(days: 29)
        #expect(livingSweep.plan([alive]).due.isEmpty)
        clock.advance(days: 2)
        #expect(livingSweep.plan([alive]).due == [alive])
        #expect(deadSweep.plan([gone]).due.isEmpty)
        clock.advance(days: 340)
        #expect(deadSweep.plan([gone]).due == [gone])
    }

    @Test func aPersonWithoutAnItemIsDueAfterThreeMonths() throws {
        let tag = "Nobody"
        let stamp = Self.start.timeIntervalSinceReferenceDate
        let cache =
            "{\"people\":{},\"composers\":{},\"performers\":{\"\(tag)\":\"\"},\"artists\":{},\"chosen\":[],"
            + "\"inputs\":{},\"checked\":{\"performer:\(tag)\":\(stamp)},\"version\":\(PersonFactsStore.Cache.version)}"
        let clock = TestClock(Self.start)
        let person = Person(kind: .performer, tag: tag)
        let sweep = PersonSweep(store: try makeStore(cache: cache).store, now: { clock.now })
        clock.advance(days: 89)
        #expect(sweep.plan([person]).due.isEmpty)
        clock.advance(days: 2)
        #expect(sweep.plan([person]).due == [person])
    }

    @Test func aDuePersonKeepsTheirResolutionAndGetsNewFacts() async throws {
        let old = Self.start.addingTimeInterval(-400 * 86_400)
        let saved = cache(tag: "Johann Sebastian Bach", born: 1685, died: 1750, checked: old)
            .replacingOccurrences(of: "\"Q1\"", with: "\"Q1339\"").replacingOccurrences(of: "Q1:", with: "Q1339:")
        let (store, stub) = try makeStore(cache: saved)
        let sweep = PersonSweep(store: store, now: { Self.start })
        await sweep.run([Self.bach])
        #expect(stub.requests.contains { $0.contains("ids=Q1339") })
        #expect(store.facts(of: .composer(Self.bach.tag))?.bio == "Johann Sebastian Bach was a German composer.")
        #expect(store.cache.checked[Self.bach.key] == Self.start)
    }

    @Test func aPoorConnectionPausesThePass() async throws {
        let (store, _) = try makeStore()
        let checks = Counter()
        let paused = Counter()
        let sweep = PersonSweep(
            store: store, isConnectionGood: { checks.next() >= 2 }, now: { Self.start },
            sleep: { duration in paused.record(Int(duration.components.seconds)) })
        await sweep.run([Self.bach])
        #expect(paused.seconds == [30, 30])
        #expect(sweep.state == .upToDate)
        #expect(store.cache.checked[Self.bach.key] != nil)
    }

    /// A fetch that fails every request naming `failing` for its first `times` requests, and answers the rest from
    /// the Bach rules. It logs the tag that each name request carries, in order.
    private func failing(_ failing: String, times: Int = .max, names: [String], log: NameLog) -> Web.Fetch {
        let stub = PersonStub(PersonStub.bachRules)
        let attempts = Counter()
        return { request in
            let url = request.url?.absoluteString.removingPercentEncoding ?? ""
            if let name = names.first(where: { url.contains($0) }) { log.append(name) }
            if url.contains(failing), attempts.next() < times { throw URLError(.timedOut) }
            return try await stub.fetch(request)
        }
    }

    @Test func aFailedComposerIsTriedAgainBehindTheComposersAndBeforeThePerformers() async throws {
        let log = NameLog()
        let names = [Self.bach.tag, Self.clara.tag, Self.mutter.tag, Self.ma.tag]
        let (store, _) = try makeStore(fetch: failing(Self.bach.tag, times: 1, names: names, log: log))
        let waits = Counter()
        let sweep = PersonSweep(
            store: store, now: { Self.start }, sleep: { duration in waits.record(Int(duration.components.seconds)) })
        await sweep.run([Self.bach, Self.clara, Self.mutter, Self.ma])
        let bach = try #require(log.names.firstIndex(of: Self.bach.tag))
        let clara = try #require(log.names.firstIndex(of: Self.clara.tag))
        let bachAgain = try #require(log.names.lastIndex(of: Self.bach.tag))
        let mutter = try #require(log.names.firstIndex(of: Self.mutter.tag))
        #expect(bach < bachAgain)
        #expect(clara < bachAgain)
        #expect(bachAgain < mutter)
        #expect(waits.seconds.isEmpty)
        #expect(store.cache.checked[Self.bach.key] == Self.start)
        #expect(store.cache.checked[Self.ma.key] == Self.start)
        #expect(sweep.state == .upToDate)
    }

    private static let tenComposers = (0..<10).map { Person.composer("Composer \($0)") }

    @Test func aShortOutageWithManyComposersPausesOneMinute() async throws {
        let waits = Counter()
        let (store, _) = try makeStore(fetch: { _ in
            if waits.seconds.isEmpty { throw URLError(.timedOut) }
            return .init(data: Data(PersonStub.search([]).utf8), status: 200)
        })
        let sweep = PersonSweep(
            store: store, now: { Self.start }, sleep: { duration in waits.record(Int(duration.components.seconds)) })
        await sweep.run(Self.tenComposers)
        #expect(waits.seconds == [60])
        #expect(Self.tenComposers.allSatisfy { store.cache.checked[$0.key] == Self.start })
    }

    @Test func aLastingOutageDoublesTheWaitOncePerPause() async throws {
        let (store, _) = try makeStore(fetch: { _ in throw URLError(.timedOut) })
        let waits = Counter()
        let sweep = PersonSweep(
            store: store, now: { Self.start }, sleep: { duration in waits.record(Int(duration.components.seconds)) })
        await sweep.run(Self.tenComposers)
        #expect(Array(waits.seconds.prefix(4)) == [60, 120, 240, 480])
    }

    @Test func aPageThatLoadsTheSameComposerIsNoFailedTry() async throws {
        let gate = Gate()
        let stub = PersonStub(PersonStub.bachRules)
        let (started, signal) = AsyncStream.makeStream(of: Void.self)
        let (store, _) = try makeStore(fetch: { request in
            signal.yield()
            await gate.wait()
            return try await stub.fetch(request)
        })
        let sweep = PersonSweep(store: store, now: { Self.start }, sleep: { _ in })
        let page = Task { await store.resolve(Self.bach) }
        var requests = started.makeAsyncIterator()
        _ = await requests.next()
        let pass = Task { await sweep.run([Self.bach]) }
        try await Task.sleep(for: .milliseconds(50))
        gate.open()
        _ = await page.value
        await pass.value
        #expect(store.cache.checked[Self.bach.key] == Self.start)
        #expect(stub.requests.filter { $0.contains("list=search") }.count == 1)
    }

    @Test func aPersonStopsAfterTwoFailuresAndWaitsForTheStandardCadence() async throws {
        let mutter = Person(kind: .performer, tag: "Anne-Sophie Mutter")
        let log = NameLog()
        let clock = TestClock(Self.start)
        let (store, _) = try makeStore(fetch: failing(Self.bach.tag, names: [Self.bach.tag], log: log))
        let sweep = PersonSweep(store: store, now: { clock.now }, sleep: { _ in }, jitter: { 0 })
        await sweep.run([Self.bach, mutter])
        #expect(PersonSweep.triesPerPass == 2)
        #expect(log.names == [Self.bach.tag, Self.bach.tag])
        #expect(store.cache.checked[Self.bach.key] == nil)
        #expect(store.cache.checked[mutter.key] != nil)
        let due = try #require(store.cache.due[Self.bach.key])
        #expect(due == Self.start.addingTimeInterval(Double(PersonSweep.unknownDays) * 86_400))
        // The failed person waits for its due time, then is looked up as a new person.
        await sweep.run([Self.bach, mutter])
        #expect(log.names.count == 2)
        clock.advance(days: Double(PersonSweep.unknownDays) - 1)
        #expect(sweep.plan([Self.bach]).new.isEmpty)
        clock.advance(days: 2)
        #expect(sweep.plan([Self.bach]).new == [Self.bach])
    }

    @Test func aCancelledSecondAttemptStaysInTheNextPass() async throws {
        let attempts = Counter()
        let (started, signal) = AsyncStream.makeStream(of: Int.self)
        let stub = PersonStub(PersonStub.bachRules)
        let (store, _) = try makeStore(fetch: { request in
            let attempt = attempts.next()
            signal.yield(attempt)
            if attempt == 0 { throw URLError(.timedOut) }
            if attempt == 1 { try await Task.sleep(for: .seconds(60)) }
            return try await stub.fetch(request)
        })
        let sweep = PersonSweep(store: store, now: { Self.start }, jitter: { 0 })
        let task = Task { await sweep.run([Self.bach]) }
        defer { task.cancel() }
        var requests = started.makeAsyncIterator()
        #expect(await requests.next() == 0)
        #expect(await requests.next() == 1)
        task.cancel()
        await task.value
        #expect(store.cache.checked[Self.bach.key] == nil)
        #expect(store.cache.due[Self.bach.key] == nil)
        #expect(sweep.plan([Self.bach]).new == [Self.bach])
        #expect(sweep.newCount == 1)
        #expect(sweep.state == .idle)

        await sweep.run([Self.bach])
        #expect(store.cache.checked[Self.bach.key] == Self.start)
        #expect(sweep.state == .upToDate)
    }

    @Test func failuresInARowBackOffFromTheSecond() async throws {
        let (store, _) = try makeStore(fetch: { _ in throw URLError(.timedOut) })
        let other = Person(kind: .composer, tag: "Other Composer")
        let waits = Counter()
        let sweep = PersonSweep(
            store: store, now: { Self.start }, sleep: { duration in waits.record(Int(duration.components.seconds)) })
        await sweep.run([Self.bach, other])
        // Bach, Other, Bach, Other: no wait after the first failure, none after the last try of the pass.
        #expect(waits.seconds == [60, 120])
        #expect(store.cache.checked.isEmpty)
        #expect(store.cache.due[Self.bach.key] != nil)
        #expect(store.cache.due[other.key] != nil)
    }

    @Test func aLongRetryAfterHoldsThePassUntilItEnds() async throws {
        let clock = PacerClock()
        let stub = PersonStub(PersonStub.bachRules)
        let sent = Counter()
        let waits = Counter()
        let sentBeforeWait = Counter()
        let service = PersonFactsService(
            fetch: { request in
                if sent.next() == 0 { return .init(data: Data(), status: 429, retryAfter: 600) }
                return try await stub.fetch(request)
            }, pacer: WikimediaPacer(interval: .zero, now: { clock.now }))
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).json")
        let store = PersonFactsStore(service: service, cacheURL: url)
        let sweep = PersonSweep(
            store: store, now: { Self.start },
            sleep: { duration in
                let seconds = Int(duration.components.seconds)
                waits.record(seconds)
                sentBeforeWait.record(stub.requests.count)
                clock.advance(seconds: seconds)
            })
        await sweep.run([Self.bach])
        #expect(waits.seconds == [600])
        #expect(sentBeforeWait.seconds == [0])
        #expect(store.facts(of: .composer(Self.bach.tag)) != nil)
    }

    @Test func aFailedPersonIsNotMarkedChecked() async throws {
        let (store, _) = try makeStore(fetch: { _ in throw URLError(.notConnectedToInternet) })
        let sweep = PersonSweep(store: store, now: { Self.start })
        let task = Task { await sweep.run([Self.bach]) }
        try await Task.sleep(for: .milliseconds(200))
        task.cancel()
        await task.value
        #expect(store.cache.checked[Self.bach.key] == nil)
    }

    @Test func theSavedCheckSurvivesARestart() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).json")
        let stub = PersonStub(PersonStub.bachRules)
        let service = PersonFactsService(fetch: stub.fetch, pacer: WikimediaPacer(interval: .zero))
        let first = PersonFactsStore(service: service, cacheURL: url)
        await PersonSweep(store: first, now: { Self.start }).run([Self.bach])
        for _ in 0..<100 where !FileManager.default.fileExists(atPath: url.path) {
            try await Task.sleep(for: .milliseconds(20))
        }
        let second = PersonFactsStore(service: PersonStub([]).service, cacheURL: url)
        #expect(PersonSweep(store: second, now: { Self.start }).plan([Self.bach]).new.isEmpty)
    }

    // MARK: Order

    static let mutter = Person(kind: .performer, tag: "Anne-Sophie Mutter")
    static let ma = Person(kind: .performer, tag: "Yo-Yo Ma")

    /// The names in the order the pass took them, each lookup once.
    private func lookups(_ log: NameLog) -> [String] {
        log.names.reduce(into: []) { order, name in if order.last != name { order.append(name) } }
    }

    @Test func everyComposerComesBeforeEveryPerformer() throws {
        let old = Self.start.addingTimeInterval(-400 * 86_400)
        let (store, _) = try makeStore(cache: cache(tag: "Old Master", born: 1600, died: 1670, checked: old))
        let sweep = PersonSweep(store: store, now: { Self.start })
        let master = Person(kind: .composer, tag: "Old Master")
        // A due composer still goes before a new performer; new ones go first inside each group.
        #expect(sweep.order([Self.mutter, master, Self.ma, Self.bach]) == [Self.bach, master, Self.mutter, Self.ma])
    }

    @Test func thePassLooksUpComposersBeforePerformers() async throws {
        let log = NameLog()
        let names = [Self.bach.tag, Self.mutter.tag]
        let (store, _) = try makeStore(fetch: failing("nobody", times: 0, names: names, log: log))
        let sweep = PersonSweep(store: store, now: { Self.start })
        await sweep.run([Self.mutter, Self.bach])
        #expect(lookups(log) == [Self.bach.tag, Self.mutter.tag])
    }

    @Test func aShownPerformerGoesFirst() async throws {
        let log = NameLog()
        let names = [Self.bach.tag, Self.mutter.tag, Self.ma.tag]
        let (store, _) = try makeStore(fetch: failing("nobody", times: 0, names: names, log: log))
        let sweep = PersonSweep(store: store, now: { Self.start })
        sweep.prefer(performers: [Self.ma.tag])
        await sweep.run([Self.bach, Self.mutter, Self.ma])
        #expect(lookups(log) == [Self.ma.tag, Self.bach.tag, Self.mutter.tag])
        #expect(sweep.shown.isEmpty)
    }

    @Test func aPageShownDuringThePassMovesItsPerformersForward() async throws {
        let log = NameLog()
        let names = [Self.bach.tag, Self.mutter.tag, Self.ma.tag]
        let gate = Gate()
        let (started, signal) = AsyncStream.makeStream(of: Void.self)
        let inner = failing("nobody", times: 0, names: names, log: log)
        let (store, _) = try makeStore(fetch: { request in
            signal.yield()
            while !gate.isOpen { try await Task.sleep(for: .milliseconds(10)) }
            return try await inner(request)
        })
        let sweep = PersonSweep(store: store, now: { Self.start })
        let pass = Task { await sweep.run([Self.bach, Self.mutter, Self.ma]) }
        var requests = started.makeAsyncIterator()
        _ = await requests.next()
        sweep.prefer(performers: [Self.ma.tag])
        gate.open()
        await pass.value
        #expect(lookups(log) == [Self.bach.tag, Self.ma.tag, Self.mutter.tag])
    }

    @Test func aCheckedPerformerIsNotPutInFront() throws {
        let (store, _) = try makeStore(
            cache: cache(tag: Self.mutter.tag, born: 1963, died: nil, checked: Self.start, kind: "performer"))
        let sweep = PersonSweep(store: store, now: { Self.start })
        sweep.prefer(performers: [Self.mutter.tag, Self.ma.tag, Self.ma.tag])
        #expect(sweep.shown == [Self.ma])
    }

    @Test func theLatestPageGoesFirst() throws {
        let (store, _) = try makeStore()
        let sweep = PersonSweep(store: store, now: { Self.start })
        sweep.prefer(performers: [Self.mutter.tag])
        sweep.prefer(performers: [Self.ma.tag, Self.mutter.tag])
        #expect(sweep.shown == [Self.ma, Self.mutter])
        sweep.prefer(performers: (0..<150).map { "Player \($0)" })
        #expect(sweep.shown.count == PersonSweep.shownLimit)
    }

    @Test func aShownPerformerThatFailsStillGoesToTheEnd() async throws {
        let log = NameLog()
        let names = [Self.bach.tag, Self.mutter.tag, Self.ma.tag]
        let (store, _) = try makeStore(fetch: failing(Self.ma.tag, times: 1, names: names, log: log))
        let sweep = PersonSweep(store: store, now: { Self.start }, sleep: { _ in })
        sweep.prefer(performers: [Self.ma.tag])
        await sweep.run([Self.bach, Self.mutter, Self.ma])
        #expect(lookups(log) == [Self.ma.tag, Self.bach.tag, Self.mutter.tag, Self.ma.tag])
        #expect(store.cache.checked[Self.ma.key] == Self.start)
    }

    @Test func aCancelledShownPerformerStaysInFront() async throws {
        let attempts = Counter()
        let (started, signal) = AsyncStream.makeStream(of: Int.self)
        let stub = PersonStub(PersonStub.bachRules)
        let (store, _) = try makeStore(fetch: { request in
            let attempt = attempts.next()
            signal.yield(attempt)
            if attempt == 0 { try await Task.sleep(for: .seconds(60)) }
            return try await stub.fetch(request)
        })
        let sweep = PersonSweep(store: store, now: { Self.start }, jitter: { 0 })
        sweep.prefer(performers: [Self.ma.tag])
        let task = Task { await sweep.run([Self.bach, Self.ma]) }
        defer { task.cancel() }
        var requests = started.makeAsyncIterator()
        #expect(await requests.next() == 0)
        task.cancel()
        await task.value
        #expect(store.cache.checked[Self.ma.key] == nil)
        #expect(store.cache.due[Self.ma.key] == nil)
        #expect(sweep.shown == [Self.ma])
    }

    // MARK: Persons that a sync adds

    /// A sweep whose first request waits for the gate, with a signal at each request.
    private func gatedSweep(
        log: NameLog, gate: Gate, failing name: String = "nobody", times: Int = 0,
        isConnectionGood: @escaping @MainActor @Sendable () -> Bool = { true },
        sleep: @escaping @Sendable (Duration) async -> Void = { _ in }
    ) throws -> (sweep: PersonSweep, store: PersonFactsStore, requests: AsyncStream<Void>) {
        let (requests, signal) = AsyncStream.makeStream(of: Void.self)
        let names = [Self.bach.tag, Self.clara.tag, Self.mutter.tag, Self.ma.tag]
        let inner = failing(name, times: times, names: names, log: log)
        let (store, _) = try makeStore(fetch: { request in
            signal.yield()
            await gate.wait()
            return try await inner(request)
        })
        let sweep = PersonSweep(
            store: store, isConnectionGood: isConnectionGood, now: { Self.start }, sleep: sleep, jitter: { 0 })
        return (sweep, store, requests)
    }

    static let clara = Person(kind: .composer, tag: "Clara Schumann")

    @Test func aSyncDuringThePassHandsOverItsNewPeople() async throws {
        let log = NameLog()
        let gate = Gate()
        let (sweep, store, requests) = try gatedSweep(log: log, gate: gate)
        sweep.start([Self.bach, Self.mutter])
        var asked = requests.makeAsyncIterator()
        _ = await asked.next()
        // The sync adds a composer and a performer while Bach is looked up.
        sweep.start([Self.bach, Self.clara, Self.mutter, Self.ma])
        #expect(sweep.isWorking(on: .composer))
        #expect(sweep.counts[.composer] == LookupCount(done: 0, total: 2))
        gate.open()
        await sweep.finish()
        // Each person once, and the new composer before the performers that wait.
        #expect(lookups(log) == [Self.bach.tag, Self.clara.tag, Self.mutter.tag, Self.ma.tag])
        #expect(store.cache.checked[Self.clara.key] == Self.start)
        #expect(store.cache.checked[Self.ma.key] == Self.start)
        #expect(sweep.counts[.composer] == LookupCount(done: 2, total: 2))
        #expect(sweep.counts[.performer] == LookupCount(done: 2, total: 2))
        #expect(sweep.newCount == 0)
        #expect(sweep.dueCount == 0)
        #expect(sweep.state == .upToDate)
        #expect(!sweep.isWorking(on: .composer))
    }

    @Test func aPersonThatComesDuringTheLastLookupIsNotLost() async throws {
        let log = NameLog()
        let gate = Gate()
        let (sweep, store, requests) = try gatedSweep(log: log, gate: gate)
        sweep.start([Self.bach])
        var asked = requests.makeAsyncIterator()
        _ = await asked.next()
        sweep.start([Self.bach, Self.clara])
        // A second sync with the same people adds nobody.
        sweep.start([Self.bach, Self.clara])
        gate.open()
        await sweep.finish()
        #expect(lookups(log) == [Self.bach.tag, Self.clara.tag])
        #expect(store.cache.checked[Self.clara.key] == Self.start)
        #expect(sweep.state == .upToDate)
    }

    @Test func aPersonThatComesBeforeThePassBeginsIsNotLost() async throws {
        let (store, _) = try makeStore()
        let sweep = PersonSweep(store: store, now: { Self.start }, sleep: { _ in })
        // The task of the pass has not run yet at the second call.
        sweep.start([Self.bach])
        sweep.start([Self.bach, Self.clara])
        await sweep.finish()
        #expect(store.cache.checked[Self.bach.key] == Self.start)
        #expect(store.cache.checked[Self.clara.key] == Self.start)
    }

    @Test func aPersonThatComesInAPauseGoesBeforeThePerformers() async throws {
        let log = NameLog()
        let gate = Gate()
        gate.open()
        let held = HeldSleep()
        let connection = KeptFlag(false)
        let (sweep, _, _) = try gatedSweep(
            log: log, gate: gate, isConnectionGood: { connection.value }, sleep: { await held.sleep($0) })
        sweep.start([Self.mutter])
        #expect(await held.next() == 30)
        #expect(sweep.state == .paused(.connection))
        sweep.start([Self.clara, Self.mutter])
        connection.value = true
        held.end()
        await sweep.finish()
        #expect(lookups(log) == [Self.clara.tag, Self.mutter.tag])
    }

    @Test func aStoppedPassTakesInNobodyAndTheNextOneTakesAll() async throws {
        let log = NameLog()
        let gate = Gate()
        let (sweep, store, requests) = try gatedSweep(log: log, gate: gate)
        sweep.start([Self.bach])
        var asked = requests.makeAsyncIterator()
        _ = await asked.next()
        sweep.start([Self.bach, Self.clara])
        sweep.stop()
        #expect(!sweep.isWorking(on: .composer))
        gate.open()
        sweep.start([Self.bach, Self.clara])
        await sweep.finish()
        #expect(store.cache.checked[Self.bach.key] == Self.start)
        #expect(store.cache.checked[Self.clara.key] == Self.start)
    }

    // MARK: Parallel start and one person per request

    @Test func thePersonPassDoesNotWaitForTheMusicBrainzPass() async throws {
        let gate = Gate()
        let finished = Gate()
        let musicBrainzCalls = Counter()
        let blocked: Web.Fetch = { _ in
            _ = musicBrainzCalls.next()
            while !gate.isOpen { try await Task.sleep(for: .milliseconds(10)) }
            return .init(data: Data(), status: 404)
        }
        let enrichment = Enrichment(
            musicBrainz: MusicBrainz(fetch: blocked, pacer: Pacer(interval: 0)),
            wikidata: Wikidata(fetch: blocked, pacer: Pacer(interval: 0)),
            cacheURL: FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).json"))
        let (store, stub) = try makeStore()
        let sweep = PersonSweep(store: store, now: { Self.start })
        // MusicBrainz is asked only for a work with a catalogue number.
        let index = WorkIndex(songs: [
            EnrichmentTests.song("1", composer: "Johann Sebastian Bach", work: "Cello Suite No. 1, BWV 1007")
        ])
        let pass = Task {
            await AppModel.enrich(index, enrichment: enrichment, sweep: sweep)
            finished.open()
        }
        for _ in 0..<300 where store.cache.checked[Self.bach.key] == nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        // The person is settled while the MusicBrainz pass still waits for its answer.
        #expect(store.facts(of: .composer(Self.bach.tag)) != nil)
        #expect(store.cache.checked[Self.bach.key] != nil)
        #expect(!finished.isOpen)
        #expect(musicBrainzCalls.next() > 0)
        #expect(!stub.requests.isEmpty)
        gate.open()
        await pass.value
        #expect(finished.isOpen)
    }

    @Test func aLookupUsesTheNameOnlyAndAsksForOnePersonAtATime() async throws {
        let mutter = Person(kind: .performer, tag: "Anne-Sophie Mutter")
        let (store, stub) = try makeStore()
        let sweep = PersonSweep(store: store, now: { Self.start })
        await sweep.run([Self.bach, mutter])
        #expect(stub.requests.contains { $0.contains(Self.bach.tag) })
        #expect(stub.requests.contains { $0.contains(mutter.tag) })
        for request in stub.requests {
            // No lookup by a MusicBrainz composer ID or work ID.
            #expect(!request.contains("P434="))
            #expect(!request.contains("P435"))
            #expect([Self.bach.tag, mutter.tag].filter { request.contains($0) }.count <= 1)
            if request.contains("props=labels|descriptions|claims") {
                let tail = request.components(separatedBy: "ids=").dropFirst().first ?? ""
                let ids = tail.components(separatedBy: "&").first ?? ""
                #expect(!ids.isEmpty)
                #expect(!ids.contains("|"))
            }
        }
    }

    // MARK: Jitter

    @Test func aDueTimeMovesByAtMostTenDays() async throws {
        for (offset, expected) in [(10.0, 375.0), (-10.0, 355.0), (25.0, 375.0), (-25.0, 355.0), (0.0, 365.0)] {
            let (store, _) = try makeStore()
            let sweep = PersonSweep(store: store, now: { Self.start }, jitter: { offset })
            await sweep.run([Self.bach])
            let due = try #require(store.cache.due[Self.bach.key])
            #expect(due == Self.start.addingTimeInterval(expected * 86_400))
        }
    }

    @Test func theRandomJitterStaysInsideItsBounds() async throws {
        #expect(PersonSweep.jitterDays == 10)
        var spread: Set<Double> = []
        for _ in 0..<20 {
            let (store, _) = try makeStore()
            await PersonSweep(store: store, now: { Self.start }).run([Self.bach])
            let due = try #require(store.cache.due[Self.bach.key])
            let days = due.timeIntervalSince(Self.start) / 86_400
            #expect((355...375).contains(days))
            spread.insert(days)
        }
        #expect(spread.count > 1)
    }

    @Test func thePlanUsesTheSavedDueTime() throws {
        let stamp = Self.start.addingTimeInterval(25 * 86_400).timeIntervalSinceReferenceDate
        let saved = cache(tag: "Alive", born: 1960, died: nil, checked: Self.start)
            .replacingOccurrences(of: ",\"version\"", with: ",\"due\":{\"composer:Alive\":\(stamp)},\"version\"")
        let clock = TestClock(Self.start)
        let alive = Person(kind: .composer, tag: "Alive")
        let sweep = PersonSweep(store: try makeStore(cache: saved).store, now: { clock.now })
        clock.advance(days: 24)
        #expect(sweep.plan([alive]).due.isEmpty)
        clock.advance(days: 2)
        #expect(sweep.plan([alive]).due == [alive])
    }
}

/// A pacer clock that moves only when the test moves it.
private final class PacerClock: @unchecked Sendable {
    private let lock = NSLock()
    private let start = ContinuousClock.now
    private var offset = Duration.zero
    var now: ContinuousClock.Instant { lock.withLock { start + offset } }
    func advance(seconds: Int) { lock.withLock { offset += .seconds(seconds) } }
}

/// The person names of the requests, in the order sent.
private final class NameLog: @unchecked Sendable {
    private let lock = NSLock()
    private var log: [String] = []
    func append(_ name: String) { lock.withLock { log.append(name) } }
    var names: [String] { lock.withLock { log } }
}

private final class Gate: @unchecked Sendable {
    private let lock = NSLock()
    private var opened = false
    var isOpen: Bool { lock.withLock { opened } }
    func open() { lock.withLock { opened = true } }
    func wait() async {
        while !isOpen, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(5)) }
    }
}

/// Wikimedia's throttle signals: 429, 503 with Retry-After, and the maxlag error.
struct WikimediaPacingTests {
    private final class Script: @unchecked Sendable {
        private let lock = NSLock()
        private var answers: [Web.Response]
        private var sent: [String] = []
        private var slept: [Double] = []

        init(_ answers: [Web.Response]) { self.answers = answers }

        var fetch: Web.Fetch {
            { request in
                self.lock.withLock {
                    self.sent.append(request.url?.absoluteString.removingPercentEncoding ?? "")
                    return self.answers.count > 1 ? self.answers.removeFirst() : self.answers[0]
                }
            }
        }

        func sleep(_ duration: Duration) {
            let (seconds, attoseconds) = duration.components
            lock.withLock { slept.append(Double(seconds) + Double(attoseconds) / 1e18) }
        }

        var urls: [String] { lock.withLock { sent } }
        /// The waits of a second or more, rounded. The pacer also waits microseconds between requests.
        var waits: [Double] { lock.withLock { slept.filter { $0 >= 1 }.map { $0.rounded() } } }
    }

    private static let found = Web.Response(data: Data(PersonStub.search([]).utf8), status: 200)
    private static let lag = Data(#"{"error":{"code":"maxlag","info":"Waiting for db: 6 seconds lagged."}}"#.utf8)

    private func service(_ script: Script) -> PersonFactsService {
        PersonFactsService(
            fetch: script.fetch, pacer: WikimediaPacer(interval: .zero, sleep: { script.sleep($0) }))
    }

    @Test func everyActionRequestCarriesMaxlag() async throws {
        let script = Script([Self.found])
        _ = try await service(script).composers(named: "Johann Sebastian Bach")
        #expect(!script.urls.isEmpty)
        #expect(script.urls.allSatisfy { $0.contains("maxlag=5") })
    }

    @Test func aThrottleAlsoStopsARequestThatAlreadyHasATurn() async throws {
        let clock = PacerClock()
        let held = HeldSleep()
        let gate = Gate()
        let (started, signal) = AsyncStream.makeStream(of: Void.self)
        let calls = Counter()
        let service = PersonFactsService(
            fetch: { _ in
                _ = calls.next()
                signal.yield()
                await gate.wait()
                return .init(data: Data(), status: 429, retryAfter: 600)
            }, pacer: WikimediaPacer(interval: .seconds(1), sleep: { await held.sleep($0) }, now: { clock.now }))
        let first = Task { try await service.composers(named: "Bach") }
        var requests = started.makeAsyncIterator()
        _ = await requests.next()
        let second = Task { try await service.composers(named: "Mozart") }
        defer {
            gate.open()
            held.end()
            first.cancel()
            second.cancel()
        }
        #expect(await held.next() == 1)
        gate.open()
        await #expect(throws: Web.Failure.http(429)) { _ = try await first.value }
        clock.advance(seconds: 1)
        held.end()
        await #expect(throws: Web.Failure.http(429)) { _ = try await second.value }
        #expect(calls.count == 1)
    }

    @Test func aThrottleOfTwoRunningRequestsCountsOnce() async throws {
        let clock = PacerClock()
        let gate = Gate()
        let release = Gate()
        let slept = Counter()
        let calls = Counter()
        let (started, signal) = AsyncStream.makeStream(of: Void.self)
        let pacer = WikimediaPacer(
            interval: .zero,
            sleep: { duration in
                slept.record(Int(duration.components.seconds))
                await release.wait()
            }, now: { clock.now })
        let service = PersonFactsService(
            fetch: { _ in
                let call = calls.next()
                signal.yield()
                guard call < 2 else { return Self.found }
                await gate.wait()
                return .init(data: Data(), status: 429)
            }, pacer: pacer)
        async let first = service.composers(named: "Bach")
        async let second = service.composers(named: "Mozart")
        var requests = started.makeAsyncIterator()
        _ = await requests.next()
        _ = await requests.next()
        gate.open()
        // Both answers must arrive before a success ends the row of throttles.
        while slept.seconds.count < 2 { try await Task.sleep(for: .milliseconds(5)) }
        release.open()
        _ = try await (first, second)
        // The clock stands still, so the hold shows the longest wait that a throttle set.
        #expect(await pacer.hold == 5)
        #expect(slept.seconds == [5, 5])
        #expect(calls.count == 4)
    }

    @Test func aPageRequestGoesBeforeAWaitingPicture() async throws {
        let pacer = WikimediaPacer(interval: .zero)
        let gate = Gate()
        let log = NameLog()
        let request = URLRequest(url: PersonFactsService.wikidata)
        let running = (0..<3).map { _ in
            Task {
                try await pacer.send(request) { _ in
                    log.append("running")
                    await gate.wait()
                    return Self.found
                }
            }
        }
        while log.names.count < 3 { try await Task.sleep(for: .milliseconds(5)) }
        let picture = Task {
            try await pacer.send(request, order: .last) { _ in
                log.append("picture")
                return Self.found
            }
        }
        while await pacer.waiting.count < 1 { try await Task.sleep(for: .milliseconds(5)) }
        let page = Task {
            try await pacer.send(request) { _ in
                log.append("page")
                return Self.found
            }
        }
        while await pacer.waiting.count < 2 { try await Task.sleep(for: .milliseconds(5)) }
        running[0].cancel()
        _ = await running[0].result
        _ = try await page.value
        _ = try await picture.value
        #expect(log.names == ["running", "running", "running", "page", "picture"])
        gate.open()
        for task in running.dropFirst() { _ = try await task.value }
    }

    @Test func a429WaitsForRetryAfterAndTriesAgain() async throws {
        let script = Script([.init(data: Data(), status: 429, retryAfter: 7), Self.found])
        _ = try await service(script).composers(named: "Bach")
        #expect(script.waits == [7])
        #expect(script.urls.count == 2)
    }

    @Test func a429WithoutRetryAfterWaitsFiveSecondsThenDoubles() async throws {
        let busy = Web.Response(data: Data(), status: 429)
        let script = Script([busy, busy, Self.found])
        _ = try await service(script).composers(named: "Bach")
        #expect(script.waits == [5, 10])
    }

    @Test func aShortRetryAfterStillWaitsFiveSeconds() async throws {
        let script = Script([.init(data: Data(), status: 429, retryAfter: 1), Self.found])
        _ = try await service(script).composers(named: "Bach")
        #expect(script.waits == [5])
    }

    @Test func aMaxlagErrorWaitsForRetryAfterAndTriesAgain() async throws {
        let script = Script([.init(data: Self.lag, status: 200, retryAfter: 6), Self.found])
        _ = try await service(script).composers(named: "Bach")
        #expect(script.waits == [6])
        #expect(script.urls.count == 2)
    }

    @Test func maxlagIgnoresMalformedPayload() async throws {
        let lag = Data(#"{"error":{"code":"maxlag"},"query":3,"entities":[]}"#.utf8)
        let script = Script([.init(data: lag, status: 200, retryAfter: 6), Self.found])
        _ = try await service(script).composers(named: "Bach")
        #expect(script.waits == [6])
        #expect(script.urls.count == 2)
    }

    @Test func a503TriesAgainOnlyWithRetryAfter() async throws {
        let again = Script([.init(data: Data(), status: 503, retryAfter: 5), Self.found])
        _ = try await service(again).composers(named: "Bach")
        #expect(again.urls.count == 2)
        let down = Script([.init(data: Data(), status: 503)])
        await #expect(throws: Web.Failure.http(503)) {
            _ = try await service(down).composers(named: "Bach")
        }
        #expect(down.urls.count == 1)
    }

    @Test(arguments: [Double.infinity, 1e300, Double(Int64.max)])
    func aHugeRetryAfterHoldsForTheLongestHoldWithoutCrashing(retryAfter: Double) async throws {
        let script = Script([.init(data: Data(), status: 429, retryAfter: retryAfter), Self.found])
        let service = service(script)
        await #expect(throws: Web.Failure.http(429)) {
            _ = try await service.composers(named: "Bach")
        }
        let hold = await service.pacer.hold
        #expect(hold > 3500 && hold <= WikimediaPacer.longestHold)
    }

    @Test func aNanRetryAfterCountsAsAbsent() async throws {
        let script = Script([.init(data: Data(), status: 429, retryAfter: .nan), Self.found])
        _ = try await service(script).composers(named: "Bach")
        #expect(script.waits == [5])
    }

    @Test func aNegativeRetryAfterCountsAsAbsent() async throws {
        let script = Script([.init(data: Data(), status: 429, retryAfter: -30), Self.found])
        _ = try await service(script).composers(named: "Bach")
        #expect(script.waits == [5])
    }

    @Test func aLongRetryAfterHoldsEveryLaterRequest() async throws {
        let script = Script([.init(data: Data(), status: 429, retryAfter: 600), Self.found])
        let service = service(script)
        await #expect(throws: Web.Failure.http(429)) {
            _ = try await service.composers(named: "Bach")
        }
        await #expect(throws: Web.Failure.http(429)) {
            _ = try await service.facts(qid: "Q1339")
        }
        #expect(script.urls.count == 1)
        #expect(await service.pacer.hold > 599)
    }

    @Test func aLongThrottleFailsTheRequestSoThatThePassBacksOff() async throws {
        let script = Script([.init(data: Data(), status: 429)])
        await #expect(throws: Web.Failure.http(429)) {
            _ = try await service(script).composers(named: "Bach")
        }
        #expect(script.waits == [5, 10, 20, 40])
    }
}
