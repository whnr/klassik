/// The open works of one pass: their order, the lists of their composers and the failures. It sends nothing, so a test
/// needs no network.
struct WorkQueue {
    /// What MusicBrainz lists for one composer. Each reason for a missing work has its own case, because only some of
    /// them say that MusicBrainz does not have it.
    enum List {
        /// The pages from `offset` on are still to read.
        case reading(known: [String: MusicBrainz.Work], offset: Int)
        /// The other pages cost more requests than they save.
        case partial([String: MusicBrainz.Work])
        case whole([String: MusicBrainz.Work])
        /// Too few works to list, or MusicBrainz knows no composer of this name.
        case unwanted
        /// A request for the list failed. It says nothing about any work.
        case failed

        var known: [String: MusicBrainz.Work] {
            switch self {
            case .reading(let known, _), .partial(let known), .whole(let known): known
            case .unwanted, .failed: [:]
            }
        }

        var isWhole: Bool { if case .whole = self { true } else { false } }
        var isFailed: Bool { if case .failed = self { true } else { false } }
    }

    /// The works that the listener opened, the last one first.
    private var opened: [String] = []
    private var playing: String?
    /// The works behind the first Library rows.
    var firstRows: [String] = []

    /// The works of this round in library order. `waiting` holds the ones that still need a turn.
    private var order: [WorkIndex.Work] = []
    private var position = 0
    private var waiting: [String: WorkIndex.Work] = [:]
    /// The works that failed. They get one more try after the others.
    private var again: [WorkIndex.Work] = []
    private(set) var isLastRound = false
    private var lists: [String: List] = [:]
    /// The open and all tagged works of each composer at the start of the pass.
    private var sizes: [String: (open: Int, all: Int)] = [:]
    /// How many requests a list may cost after its first page.
    private var budgets: [String: Int] = [:]
    private var failuresInARow = 0
    private var failureLimit = 2

    // MARK: The order

    /// Starts a pass. Two failures in a row point to a service problem. Each failed pass before this one allows one
    /// failure more, so that a few works that always fail do not hold up the ones behind them.
    mutating func start(_ index: WorkIndex, failedPasses: Int, isOpen: (WorkIndex.Work) -> Bool) {
        order = []
        sizes = [:]
        for composer in index.composers {
            let tagged = composer.works.filter(\.isTagged)
            let open = tagged.filter(isOpen)
            order += open
            sizes[composer.name] = (open.count, tagged.count)
        }
        again = []
        isLastRound = false
        lists = [:]
        budgets = [:]
        failuresInARow = 0
        failureLimit = 2 + failedPasses
        fill()
    }

    private mutating func fill() {
        position = 0
        waiting = Dictionary(order.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    /// The work whose turn it is. It stays the next one until it is settled or fails.
    mutating func next(where isOpen: (WorkIndex.Work) -> Bool) -> WorkIndex.Work? {
        while true {
            while let work = front() {
                if isOpen(work) { return work }
                waiting[work.id] = nil
            }
            guard !again.isEmpty else { return nil }
            isLastRound = true
            order = again
            again = []
            lists = lists.filter { !$0.value.isFailed }
            fill()
        }
    }

    private mutating func front() -> WorkIndex.Work? {
        for id in opened {
            if let work = waiting[id] { return work }
        }
        if let playing, let work = waiting[playing] { return work }
        for id in firstRows {
            if let work = waiting[id] { return work }
        }
        while position < order.count {
            if let work = waiting[order[position].id] { return work }
            position += 1
        }
        return nil
    }

    /// The first waiting work of the composer that meets the condition.
    func first(of composer: String, where condition: (WorkIndex.Work) -> Bool) -> WorkIndex.Work? {
        order.first { $0.composer == composer && waiting[$0.id] != nil && condition($0) }
    }

    mutating func open(_ id: String) {
        opened.removeAll { $0 == id }
        opened.insert(id, at: 0)
        bringBack(id)
    }

    mutating func play(_ id: String?) {
        playing = id
        if let id { bringBack(id) }
    }

    /// A failed work does not wait for the end of the pass once the listener wants it.
    private mutating func bringBack(_ id: String) {
        guard let index = again.firstIndex(where: { $0.id == id }) else { return }
        waiting[id] = again.remove(at: index)
        // Its place in the order can be behind the pass, and another work can play before its turn.
        position = 0
    }

    /// True for the works that the listener opened or plays.
    func isUrgent(_ work: WorkIndex.Work) -> Bool { opened.contains(work.id) || playing == work.id }

    /// Forgets the works, but not what plays, because the player does not say it again.
    mutating func clear() {
        let playing = playing
        self = WorkQueue()
        self.playing = playing
    }

    // MARK: The failures

    mutating func answered() { failuresInARow = 0 }

    /// Counts a failed request. The work goes behind the others, or stays open for the next pass after its second
    /// try. Nil: the work can go on without the request. Returns false when the pass must end.
    mutating func fail(_ work: WorkIndex.Work?) -> Bool {
        if let work { putOff(work) }
        failuresInARow += 1
        return failuresInARow < failureLimit
    }

    mutating func putOff(_ work: WorkIndex.Work) {
        waiting[work.id] = nil
        if !isLastRound { again.append(work) }
    }

    // MARK: The lists

    func list(of composer: String) -> List { lists[composer] ?? .unwanted }

    func offset(of composer: String) -> Int {
        if case .reading(_, let offset) = list(of: composer) { offset } else { 0 }
    }

    /// True while pages of the composer's list are to be read. A list costs a request for each page, so it must
    /// replace as many lookups. A work that only the list can match counts all works of the composer: the others can
    /// be settled by an earlier pass whose list failed.
    mutating func wantsList(
        of composer: String, needsIt: (WorkIndex.Work) -> Bool, searchCost: (WorkIndex.Work) -> Int = { _ in 1 }
    ) -> Bool {
        if lists[composer] == nil {
            let size = sizes[composer] ?? (open: 0, all: 0)
            let budget = first(of: composer, where: needsIt) == nil ? size.open : size.all
            // An unlinked work can cost a search and a second request for its facts.
            // Reserve requests for the first page and the composer ID.
            let searchRequests = order.lazy.filter { $0.composer == composer }.reduce(0) { $0 + searchCost($1) }
            budgets[composer] = max(budget, searchRequests - 2)
            lists[composer] = budget < 2 ? .unwanted : .reading(known: [:], offset: 0)
        }
        return if case .reading = list(of: composer) { true } else { false }
    }

    mutating func add(_ page: (works: [MusicBrainz.Work], total: Int), to composer: String) {
        guard case .reading(var known, let offset) = list(of: composer) else { return }
        for work in page.works { known[work.id] = work }
        let next = offset + MusicBrainz.pageSize
        let morePages = (page.total - 1) / MusicBrainz.pageSize
        if page.total > 0, next >= page.total {
            lists[composer] = .whole(known)
        } else if page.total > 0, morePages <= budgets[composer] ?? 0 {
            lists[composer] = .reading(known: known, offset: next)
        } else {
            lists[composer] = .partial(known)
        }
    }

    mutating func skipList(of composer: String) { lists[composer] = .unwanted }

    mutating func failList(of composer: String) { lists[composer] = .failed }
}
