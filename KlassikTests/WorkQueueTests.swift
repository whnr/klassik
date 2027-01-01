import Testing

@testable import Klassik

/// The order of the works lookup, its failures and the lists of the composers, without a request.
struct WorkQueueTests {
    private static let composer = "Clara Schumann"
    private static let index = WorkIndex(
        songs: ["A", "B", "C", "D"].map { EnrichmentTests.song($0, composer: composer, work: $0) })
    private static func id(_ title: String) -> String { index.composers[0].works.first { $0.title == title }!.id }

    /// One pass over the open works of the index.
    private final class Pass {
        var queue = WorkQueue()
        var settled: Set<String> = []
        var list: WorkQueue.List { queue.list(of: WorkQueueTests.composer) }

        init(open: Set<String> = ["A", "B", "C", "D"], failedPasses: Int = 0) {
            queue.start(WorkQueueTests.index, failedPasses: failedPasses) { open.contains($0.title) }
        }

        func next() -> String? {
            let settled = settled
            return queue.next { !settled.contains($0.title) }?.title
        }

        /// Fails the next work and returns its title, with a mark when the pass must end.
        func fail() -> String? {
            let settled = settled
            guard let work = queue.next(where: { !settled.contains($0.title) }) else { return nil }
            return work.title + (queue.fail(work) ? "" : "!")
        }

        func wantsList(needsIt: Bool = false) -> Bool {
            queue.wantsList(of: WorkQueueTests.composer, needsIt: { _ in needsIt })
        }

        func addPage(of total: Int) {
            queue.add((works: [MusicBrainz.Work(id: "work", title: "Work")], total: total), to: WorkQueueTests.composer)
        }
    }

    @Test func openedPlayingAndFirstRowWorksGoFirst() {
        let pass = Pass()
        pass.queue.firstRows = [Self.id("C")]
        #expect(pass.next() == "C")
        pass.queue.play(Self.id("D"))
        #expect(pass.next() == "D")
        pass.queue.open(Self.id("B"))
        for title in ["B", "D", "C", "A"] {
            #expect(pass.next() == title)
            pass.settled.insert(title)
        }
        #expect(pass.next() == nil)
    }

    @Test func aFailedWorkGetsOneMoreTryAfterTheOthers() {
        let pass = Pass(open: ["A", "B"])
        #expect(pass.fail() == "A")
        pass.queue.answered()
        #expect(pass.next() == "B")
        pass.settled = ["B"]
        #expect(pass.fail() == "A")
        #expect(pass.queue.isLastRound)
        #expect(pass.next() == nil)
    }

    @Test func anOpenedWorkDoesNotWaitForTheEndAfterAFailure() {
        let pass = Pass()
        #expect(pass.fail() == "A")
        pass.queue.answered()
        #expect(pass.next() == "B")
        pass.queue.open(Self.id("A"))
        #expect(pass.next() == "A")
        #expect(!pass.queue.isLastRound)
    }

    /// Another work can play before the turn of the failed one.
    @Test func aWorkThatPlayedAfterAFailureKeepsItsTurn() {
        let pass = Pass(open: ["A", "B"])
        #expect(pass.fail() == "A")
        pass.queue.answered()
        #expect(pass.next() == "B")
        pass.queue.play(Self.id("A"))
        pass.queue.play(nil)
        pass.settled = ["B"]
        #expect(pass.next() == "A")
        #expect(!pass.queue.isLastRound)
    }

    /// Works that always fail would else hold up the ones behind them in every pass.
    @Test func eachFailedPassAllowsOneFailureMore() {
        let first = Pass()
        #expect(first.fail() == "A")
        #expect(first.fail() == "B!")
        let second = Pass(failedPasses: 1)
        #expect(second.fail() == "A")
        #expect(second.fail() == "B")
        #expect(second.fail() == "C!")
    }

    /// The player says what plays only when it changes.
    @Test func aStopKeepsThePlayingWork() {
        let pass = Pass()
        pass.queue.open(Self.id("B"))
        pass.queue.play(Self.id("D"))
        pass.queue.clear()
        #expect(pass.next() == nil)
        pass.queue.start(Self.index, failedPasses: 0) { _ in true }
        #expect(pass.next() == "D")
    }

    // MARK: The lists

    @Test func aListMayCostAsManyPagesAsItReplacesLookups() {
        let whole = Pass()
        #expect(whole.wantsList())
        whole.addPage(of: 500)
        #expect(whole.queue.offset(of: Self.composer) == 100)
        #expect(whole.wantsList())
        for _ in 0..<4 { whole.addPage(of: 500) }
        #expect(whole.list.isWhole)

        let long = Pass()
        #expect(long.wantsList())
        long.addPage(of: 501)
        #expect(!long.wantsList())
        #expect(!long.list.isWhole)
        #expect(long.list.known.count == 1)
    }

    @Test func aListCanReplaceBothSearchAndFactsRequests() {
        let pass = Pass()
        let wants = pass.queue.wantsList(of: Self.composer, needsIt: { _ in false }, searchCost: { _ in 2 })
        #expect(wants)
        pass.addPage(of: 600)
        #expect(pass.wantsList())
    }

    /// The last open work of a composer can be left over from a pass whose list failed.
    @Test func aWorkThatOnlyTheListCanMatchCountsAllWorksOfTheComposer() {
        #expect(!Pass(open: ["A"]).wantsList())
        #expect(Pass(open: ["A"]).wantsList(needsIt: true))
    }

    @Test func aFailedListIsAskedAgainAfterTheOthers() {
        let pass = Pass()
        #expect(pass.wantsList(needsIt: true))
        pass.queue.failList(of: Self.composer)
        #expect(!pass.wantsList(needsIt: true))
        #expect(pass.list.isFailed)
        #expect(pass.fail() == "A")
        pass.settled = ["B", "C", "D"]
        #expect(pass.next() == "A")
        #expect(pass.wantsList(needsIt: true))
    }
}
