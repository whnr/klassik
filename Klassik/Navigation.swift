import CoreGraphics
import Foundation
import Observation

/// One of the top-level parts of the app (CONTEXT.md: Place).
enum Place: String, CaseIterable, Hashable, Sendable {
    case library
    case chronology
    case search

    var title: String {
        switch self {
        case .library: L("Library")
        case .chronology: L("Chronology")
        case .search: L("Search")
        }
    }
}

/// Which place shows, the stack of each place (CONTEXT.md: Stack), the pages that Back left, and where the back arrow
/// of a place goes.
@MainActor @Observable
final class Navigator<Page: Hashable> {
    /// The place and page that the listener left to open another place.
    struct Origin: Equatable {
        var place: Place
        /// Nil when the listener left the root of the place.
        var page: Page?
    }

    private(set) var selection = Place.library
    private(set) var isPlayerOpen = false
    private var stacks: [Place: [Page]] = [:]
    /// The pages that Back left in each place, the nearest first.
    private var ahead: [Place: [Page]] = [:]
    private var forwardRevision = 0
    @ObservationIgnored var onForwardInvalidated: (() -> Void)?
    var forwardSwipeActive = false
    var timelineFrame = CGRect.null

    func invalidateForward() {
        forwardRevision += 1
        onForwardInvalidated?()
    }

    private var origins: [Place: Origin] = [:]
    /// Counts the arrivals that open Search empty: a tab or a link to its root. Back from a result is none, so the
    /// search stays.
    private(set) var searchStarts = 0
    /// Counts the second taps on the Chronology tab, which return the chart to the current composer.
    private(set) var chronologyReturns = 0

    /// The app opens on Library. A first page stands on its stack, so that Back leads to the Library.
    init(opening first: Page? = nil) {
        if let first { stacks[.library] = [first] }
    }

    func pages(in place: Place) -> [Page] {
        stacks[place] ?? []
    }

    /// Pushes a page. A page that the stack holds already is pushed again: Back is one step back.
    func open(_ page: Page, in place: Place) {
        invalidateForward()
        stacks[place, default: []].append(page)
        ahead[place] = []
    }

    /// Takes a page that has done its work off the top of the stack. Forward does not bring it back.
    func close(_ page: Page, in place: Place) {
        guard stacks[place]?.last == page else { return }
        invalidateForward()
        stacks[place]?.removeLast()
        ahead[place] = []
    }

    /// The page that Forward brings back.
    func nextPage(in place: Place) -> Page? {
        ahead[place]?.first
    }

    /// Brings back the page that Back left last.
    func goForward(in place: Place) {
        guard let page = nextPage(in: place) else { return }
        invalidateForward()
        ahead[place]?.removeFirst()
        stacks[place, default: []].append(page)
    }

    /// The page and the path at the start of a Forward action.
    struct ForwardVisit {
        let place: Place
        let pages: [Page]
        let page: Page
        let next: Page?
        let revision: Int
    }

    func forwardVisit(in place: Place) -> ForwardVisit? {
        guard selection == place, !isPlayerOpen, let page = nextPage(in: place) else { return nil }
        return ForwardVisit(
            place: place, pages: pages(in: place), page: page, next: ahead[place]?.dropFirst().first,
            revision: forwardRevision)
    }

    func isCurrent(_ visit: ForwardVisit) -> Bool {
        visit.revision == forwardRevision && selection == visit.place && !isPlayerOpen
            && pages(in: visit.place) == visit.pages && nextPage(in: visit.place) == visit.page
    }

    /// The wait for a portrait or a finger must not open a different page.
    func goForward(_ visit: ForwardVisit, outcome: ForwardOutcome = .commit) {
        guard outcome == .commit, isCurrent(visit) else { return }
        goForward(in: visit.place)
    }

    /// Goes back to a page of the stack and keeps the pages above it for Forward.
    private func goBack(to count: Int, in place: Place) {
        invalidateForward()
        let pages = pages(in: place)
        ahead[place, default: []].insert(contentsOf: pages.dropFirst(count), at: 0)
        stacks[place] = Array(pages.prefix(count))
    }

    /// The player lives above the places, so opening or closing it cannot change a page stack.
    func openPlayer() {
        invalidateForward()
        isPlayerOpen = true
    }

    func closePlayer() { isPlayerOpen = false }

    /// The player shows what plays, so the queue end and Stop close it.
    func playbackChanged(hasItem: Bool) {
        if !hasItem { closePlayer() }
    }

    /// Takes the stack from the system after a push or a pop. The system does not say which one it was.
    func setPages(_ pages: [Page], in place: Place) {
        guard self.pages(in: place) != pages else { return }
        if self.pages(in: place).starts(with: pages) {
            goBack(to: pages.count, in: place)
        } else {
            invalidateForward()
            stacks[place] = pages
            ahead[place] = []
        }
    }

    /// Shows a place. It remembers the page that the listener leaves, for the back arrow of the new place.
    func select(_ place: Place) {
        guard place != selection else { return }
        invalidateForward()
        origins[place] = Origin(place: selection, page: pages(in: selection).last)
        selection = place
        // A tab restores the page on top of the stack. Back from that result must still find its search.
        if place == .search, pages(in: place).isEmpty { searchStarts += 1 }
    }

    /// A composer link opens the chart, including from a page within the Chronology stack.
    func showChronology() {
        invalidateForward()
        stacks[.chronology] = []
        ahead[.chronology] = []
        select(.chronology)
    }

    /// A second tap on the selected tab returns to its root without changing other stacks.
    func selectTab(_ place: Place) {
        invalidateForward()
        if isPlayerOpen {
            closePlayer()
            select(place)
        } else if place == selection {
            goBack(to: 0, in: place)
            if place == .search { searchStarts += 1 }
            if place == .chronology { chronologyReturns += 1 }
        } else {
            select(place)
        }
    }

    /// Where the back arrow of a place goes: the page it was opened from, else Library. Library at launch has
    /// no place behind it, so it has no arrow.
    func backTarget(for place: Place) -> Origin? {
        guard place != .library else { return origins[place] }
        return origins[place] ?? Origin(place: .library, page: nil)
    }

    /// Leaves the page on top of the place that shows, or goes back to the place before from its root.
    func back() {
        let pages = pages(in: selection)
        if pages.isEmpty {
            goBack(from: selection)
        } else {
            goBack(to: pages.count - 1, in: selection)
        }
    }

    /// Returns to the page that the place was opened from.
    func goBack(from place: Place) {
        guard let target = backTarget(for: place) else { return }
        invalidateForward()
        origins[place] = nil
        selection = target.place
    }
}
