import Foundation
import Observation

/// One of the top-level parts of the app (CONTEXT.md: Tab).
enum AppTab: String, CaseIterable, Hashable, Sendable {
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

/// Which tab shows, the stack of each tab (CONTEXT.md: Stack), the pages that Back left, and where the back arrow
/// of a tab goes.
@MainActor @Observable
final class Navigator<Page: Hashable> {
    /// The tab and page that the listener left to open another tab.
    struct Origin: Equatable {
        var tab: AppTab
        /// Nil when the listener left the root of the tab.
        var page: Page?
    }

    private(set) var selection = AppTab.library
    private(set) var isPlayerOpen = false
    /// Counts the commands that open or close the player. A finger can hold a player that is closed already, so a
    /// command counts also when it changes nothing here.
    private(set) var playerCalls = 0
    private var stacks: [AppTab: [Page]] = [:]
    /// The pages that Back left in each tab, the nearest first.
    private var ahead: [AppTab: [Page]] = [:]
    private var origins: [AppTab: Origin] = [:]
    /// Counts the arrivals that open Search empty: a tab or a link to its root. Back from a result is none, so the
    /// search stays.
    private(set) var searchStarts = 0
    /// Counts the second taps on the Chronology tab, which return the chart to the current composer.
    private(set) var chronologyReturns = 0

    /// The app opens on Library. A first page stands on its stack, so that Back leads to the Library.
    init(opening first: Page? = nil) {
        if let first { stacks[.library] = [first] }
    }

    func pages(in tab: AppTab) -> [Page] {
        stacks[tab] ?? []
    }

    /// Pushes a page. A page that the stack holds already is pushed again: Back is one step back.
    func open(_ page: Page, in tab: AppTab) {
        closePlayer()
        stacks[tab, default: []].append(page)
        ahead[tab] = []
    }

    /// Takes a page that has done its work off the top of the stack. Forward does not bring it back.
    func close(_ page: Page, in tab: AppTab) {
        guard stacks[tab]?.last == page else { return }
        stacks[tab]?.removeLast()
        ahead[tab] = []
    }

    /// The page that Forward brings back.
    func nextPage(in tab: AppTab) -> Page? {
        ahead[tab]?.first
    }

    /// Brings back the page that Back left last.
    func goForward(in tab: AppTab) {
        guard let page = nextPage(in: tab) else { return }
        ahead[tab]?.removeFirst()
        stacks[tab, default: []].append(page)
    }

    /// Goes back to a page of the stack and keeps the pages above it for Forward.
    private func goBack(to count: Int, in tab: AppTab) {
        let pages = pages(in: tab)
        ahead[tab, default: []].insert(contentsOf: pages.dropFirst(count), at: 0)
        stacks[tab] = Array(pages.prefix(count))
    }

    /// The player lives above the tabs, so opening or closing it cannot change a page stack.
    func openPlayer() {
        isPlayerOpen = true
        playerCalls += 1
    }

    func closePlayer() {
        isPlayerOpen = false
        playerCalls += 1
    }

    /// A finger moved the player. This is no command: the finger may still hold it.
    func playerMoved(isOpen: Bool) { isPlayerOpen = isOpen }

    /// The player shows what plays, so the queue end and Stop close it.
    func playbackChanged(hasItem: Bool) {
        if !hasItem { closePlayer() }
    }

    /// Takes the stack from the system after a push or a pop. The system does not say which one it was.
    func setPages(_ pages: [Page], in tab: AppTab) {
        if self.pages(in: tab).starts(with: pages) {
            goBack(to: pages.count, in: tab)
        } else {
            stacks[tab] = pages
            ahead[tab] = []
        }
    }

    /// Shows a tab. It remembers the page that the listener leaves, for the back arrow of the new tab.
    func select(_ tab: AppTab) {
        guard tab != selection else { return }
        origins[tab] = Origin(tab: selection, page: pages(in: selection).last)
        selection = tab
        // A tab restores the page on top of the stack. Back from that result must still find its search.
        if tab == .search, pages(in: tab).isEmpty { searchStarts += 1 }
    }

    /// A composer link opens the chart, including from a page within the Chronology stack.
    func showChronology() {
        closePlayer()
        stacks[.chronology] = []
        ahead[.chronology] = []
        select(.chronology)
    }

    /// A second tap on the selected tab returns to its root without changing other stacks.
    func selectTab(_ tab: AppTab) {
        let wasOpen = isPlayerOpen
        closePlayer()
        if wasOpen {
            select(tab)
        } else if tab == selection {
            goBack(to: 0, in: tab)
            if tab == .search { searchStarts += 1 }
            if tab == .chronology { chronologyReturns += 1 }
        } else {
            select(tab)
        }
    }

    /// Where the back arrow of a tab goes: the page it was opened from, else Library. Library at launch has
    /// no tab behind it, so it has no arrow.
    func backTarget(for tab: AppTab) -> Origin? {
        guard tab != .library else { return origins[tab] }
        return origins[tab] ?? Origin(tab: .library, page: nil)
    }

    /// Leaves the page on top of the tab that shows, or goes back to the tab before from its root.
    func back() {
        let pages = pages(in: selection)
        if pages.isEmpty {
            goBack(from: selection)
        } else {
            goBack(to: pages.count - 1, in: selection)
        }
    }

    /// Returns to the page that the tab was opened from.
    func goBack(from tab: AppTab) {
        guard let target = backTarget(for: tab) else { return }
        closePlayer()
        origins[tab] = nil
        selection = target.tab
    }
}
