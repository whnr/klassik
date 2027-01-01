import Testing

@testable import Klassik

@MainActor
struct NavigatorTests {
    typealias Origin = Navigator<String>.Origin

    /// The page that Onboarding hands over has the Library behind it.
    @Test func aFirstPageStandsOnTheLibraryStack() {
        let navigator = Navigator(opening: "composer")
        #expect(navigator.selection == .library)
        #expect(navigator.pages(in: .library) == ["composer"])
        navigator.back()
        #expect(navigator.pages(in: .library).isEmpty)
        #expect(navigator.selection == .library)
        #expect(navigator.backTarget(for: .library) == nil)
    }

    /// A tab or a link opens Search empty; back from a result keeps the search.
    @Test func aTabOrALinkStartsSearchAfresh() {
        let navigator = Navigator<String>()
        navigator.selectTab(.search)
        #expect(navigator.searchStarts == 1)
        navigator.open("work", in: .search)
        navigator.back()
        #expect(navigator.searchStarts == 1)
        navigator.select(.library)
        navigator.select(.search)
        #expect(navigator.searchStarts == 2)
        navigator.selectTab(.search)
        #expect(navigator.searchStarts == 3)
    }

    /// The tab restores a result page, so back from it must still find the search behind it.
    @Test func aTabThatRestoresAResultKeepsTheSearch() {
        let navigator = Navigator<String>()
        navigator.select(.search)
        navigator.open("work", in: .search)
        navigator.selectTab(.library)
        navigator.selectTab(.search)
        #expect(navigator.pages(in: .search) == ["work"])
        #expect(navigator.searchStarts == 1)
        navigator.goBack(from: .search)
        navigator.select(.search)
        #expect(navigator.searchStarts == 1)
    }

    /// Only a second tap on the Chronology tab asks the chart to return to the current composer.
    @Test func aSecondChronologyTabTapReturnsToTheCurrentComposer() {
        let navigator = Navigator<String>()
        navigator.selectTab(.chronology)
        #expect(navigator.chronologyReturns == 0)
        navigator.open("work", in: .chronology)
        navigator.selectTab(.chronology)
        #expect(navigator.pages(in: .chronology).isEmpty)
        #expect(navigator.chronologyReturns == 1)
        navigator.selectTab(.chronology)
        #expect(navigator.chronologyReturns == 2)
        navigator.selectTab(.library)
        navigator.selectTab(.chronology)
        navigator.showChronology()
        #expect(navigator.chronologyReturns == 2)
    }

    @Test func composerLinkReturnsToTheChronologyRoot() {
        let navigator = Navigator<String>()
        navigator.open("library composer", in: .library)
        navigator.select(.chronology)
        navigator.open("work", in: .chronology)
        navigator.open("composer", in: .chronology)
        navigator.showChronology()
        #expect(navigator.selection == .chronology)
        #expect(navigator.pages(in: .chronology).isEmpty)
        #expect(navigator.pages(in: .library) == ["library composer"])
        navigator.back()
        #expect(navigator.selection == .library)
    }

    @Test func composerLinkOpensTheChartFromAnotherTab() {
        let navigator = Navigator<String>()
        navigator.open("old composer", in: .chronology)
        navigator.open("composer", in: .library)
        navigator.showChronology()
        #expect(navigator.selection == .chronology)
        #expect(navigator.pages(in: .chronology).isEmpty)
        navigator.back()
        #expect(navigator.selection == .library)
        #expect(navigator.pages(in: .library) == ["composer"])
    }

    @Test func startsInLibraryWithoutPages() {
        let navigator = Navigator<String>()
        #expect(navigator.selection == .library)
        for tab in AppTab.allCases { #expect(navigator.pages(in: tab).isEmpty) }
    }

    @Test func eachTabKeepsItsOwnStack() {
        let navigator = Navigator<String>()
        navigator.open("composer", in: .library)
        navigator.open("page", in: .chronology)
        #expect(navigator.pages(in: .library) == ["composer"])
        #expect(navigator.pages(in: .chronology) == ["page"])
        #expect(navigator.pages(in: .search).isEmpty)
    }

    @Test func aTabKeepsItsStackWhileAnotherShows() {
        let navigator = Navigator<String>()
        navigator.open("composer", in: .library)
        navigator.select(.chronology)
        navigator.select(.library)
        #expect(navigator.pages(in: .library) == ["composer"])
    }

    @Test func libraryAtLaunchHasNoBackArrow() {
        let navigator = Navigator<String>()
        #expect(navigator.backTarget(for: .library) == nil)
    }

    @Test func libraryReachedFromAnotherTabGoesBackToIt() {
        let navigator = Navigator<String>()
        navigator.select(.chronology)
        navigator.open("page", in: .chronology)
        navigator.select(.library)
        #expect(navigator.backTarget(for: .library) == Origin(tab: .chronology, page: "page"))
        navigator.goBack(from: .library)
        #expect(navigator.selection == .chronology)
        #expect(navigator.backTarget(for: .library) == nil)
    }

    @Test func aTabOpenedFromAPageGoesBackToThatPage() {
        let navigator = Navigator<String>()
        navigator.open("composer", in: .library)
        navigator.open("work", in: .library)
        navigator.select(.chronology)
        #expect(navigator.backTarget(for: .chronology) == Origin(tab: .library, page: "work"))
        navigator.goBack(from: .chronology)
        #expect(navigator.selection == .library)
        #expect(navigator.pages(in: .library) == ["composer", "work"])
    }

    @Test func aTabOpenedFromARootGoesBackToThatRoot() {
        let navigator = Navigator<String>()
        navigator.select(.chronology)
        navigator.select(.search)
        #expect(navigator.backTarget(for: .search) == Origin(tab: .chronology, page: nil))
        navigator.goBack(from: .search)
        #expect(navigator.selection == .chronology)
    }

    @Test func aTabOpenedFromNowhereGoesBackToLibrary() {
        let navigator = Navigator<String>()
        #expect(navigator.backTarget(for: .chronology) == Origin(tab: .library, page: nil))
        navigator.goBack(from: .chronology)
        #expect(navigator.selection == .library)
    }

    @Test func eachOpeningSetsTheBackTargetAgain() {
        let navigator = Navigator<String>()
        navigator.open("composer", in: .library)
        navigator.select(.chronology)
        navigator.select(.library)
        navigator.open("work", in: .library)
        navigator.select(.chronology)
        #expect(navigator.backTarget(for: .chronology) == Origin(tab: .library, page: "work"))
    }

    @Test func aSecondTabTapReturnsToTheRoot() {
        let navigator = Navigator<String>()
        navigator.open("composer", in: .library)
        navigator.selectTab(.chronology)
        navigator.open("work", in: .chronology)
        navigator.selectTab(.library)
        #expect(navigator.pages(in: .library) == ["composer"])
        navigator.selectTab(.library)
        #expect(navigator.pages(in: .library).isEmpty)
        #expect(navigator.pages(in: .chronology) == ["work"])
        #expect(navigator.backTarget(for: .library) == Origin(tab: .chronology, page: "work"))
    }

    @Test func aSecondTapOnTheTabKeepsTheBackTarget() {
        let navigator = Navigator<String>()
        navigator.open("composer", in: .library)
        navigator.select(.chronology)
        navigator.select(.chronology)
        #expect(navigator.backTarget(for: .chronology) == Origin(tab: .library, page: "composer"))
    }

    @Test func backFromATabThatShowsLibraryDoesNothing() {
        let navigator = Navigator<String>()
        navigator.goBack(from: .library)
        #expect(navigator.selection == .library)
    }

    @Test func backLeavesThePageOnTopOfTheShownTab() {
        let navigator = Navigator<String>()
        navigator.open("composer", in: .library)
        navigator.open("work", in: .library)
        navigator.back()
        #expect(navigator.selection == .library)
        #expect(navigator.pages(in: .library) == ["composer"])
    }

    @Test func backOnARootReturnsToTheTabItWasReachedFrom() {
        let navigator = Navigator<String>()
        navigator.open("composer", in: .library)
        navigator.select(.chronology)
        navigator.back()
        #expect(navigator.selection == .library)
        #expect(navigator.pages(in: .library) == ["composer"])
    }

    @Test func backOnLibraryAtLaunchDoesNothing() {
        let navigator = Navigator<String>()
        navigator.back()
        #expect(navigator.selection == .library)
    }

    @Test func linkToAPageInTheStackPushesItAgain() {
        let navigator = Navigator<String>()
        for page in ["composer", "work", "recording", "composer"] { navigator.open(page, in: .library) }
        #expect(navigator.pages(in: .library) == ["composer", "work", "recording", "composer"])
    }

    @Test func linkToThePageOnTopPushesItAgain() {
        let navigator = Navigator<String>()
        navigator.open("work", in: .library)
        navigator.open("work", in: .library)
        #expect(navigator.pages(in: .library) == ["work", "work"])
    }

    @Test func pathFromTheSystemKeepsRepeatedPages() {
        let navigator = Navigator<String>()
        navigator.setPages(["composer", "work", "composer"], in: .library)
        #expect(navigator.pages(in: .library) == ["composer", "work", "composer"])
        navigator.setPages(["composer"], in: .library)
        #expect(navigator.pages(in: .library) == ["composer"])
        navigator.setPages([], in: .library)
        #expect(navigator.pages(in: .library).isEmpty)
    }

    @Test func aTabTapKeepsTheStackOfTheTabItLeaves() {
        let navigator = Navigator<String>()
        navigator.setPages(["composer", "work", "composer"], in: .library)
        navigator.select(.chronology)
        navigator.goBack(from: .chronology)
        #expect(navigator.selection == .library)
        #expect(navigator.pages(in: .library) == ["composer", "work", "composer"])
    }

    @Test func aTripAcrossTabsBacksOutOneArrowAtATime() {
        let navigator = Navigator<String>()
        navigator.open("composer", in: .library)
        navigator.select(.chronology)
        navigator.open("work", in: .chronology)
        navigator.select(.search)
        #expect(navigator.backTarget(for: .search) == Origin(tab: .chronology, page: "work"))
        navigator.goBack(from: .search)
        #expect(navigator.selection == .chronology)
        #expect(navigator.backTarget(for: .chronology) == Origin(tab: .library, page: "composer"))
        navigator.goBack(from: .chronology)
        #expect(navigator.selection == .library)
        #expect(navigator.pages(in: .chronology) == ["work"])
    }

    @Test func forwardBringsBackThePagesThatBackLeftOneAtATime() {
        let navigator = Navigator<String>()
        navigator.setPages(["composer", "work"], in: .library)
        #expect(navigator.nextPage(in: .library) == nil)
        navigator.back()
        #expect(navigator.nextPage(in: .library) == "work")
        navigator.back()
        #expect(navigator.nextPage(in: .library) == "composer")
        navigator.goForward(in: .library)
        #expect(navigator.pages(in: .library) == ["composer"])
        #expect(navigator.nextPage(in: .library) == "work")
        navigator.goForward(in: .library)
        #expect(navigator.pages(in: .library) == ["composer", "work"])
        #expect(navigator.nextPage(in: .library) == nil)
        navigator.goForward(in: .library)
        #expect(navigator.pages(in: .library) == ["composer", "work"])
    }

    /// The system button, the swipe and the pages menu report only the shorter stack.
    @Test func backThroughTheSystemKeepsThePagesInTheirOrder() {
        let navigator = Navigator<String>()
        navigator.setPages(["composer", "work", "composer", "recording"], in: .library)
        navigator.setPages(["composer", "work", "composer"], in: .library)
        navigator.setPages(["composer"], in: .library)
        for page in ["work", "composer", "recording"] {
            #expect(navigator.nextPage(in: .library) == page)
            navigator.goForward(in: .library)
        }
        #expect(navigator.pages(in: .library) == ["composer", "work", "composer", "recording"])
    }

    /// The system can report the stack that the navigator holds already.
    @Test func anUnchangedStackFromTheSystemKeepsForward() {
        let navigator = Navigator<String>()
        navigator.setPages(["composer", "work"], in: .library)
        navigator.setPages(["composer"], in: .library)
        navigator.setPages(["composer"], in: .library)
        #expect(navigator.nextPage(in: .library) == "work")
    }

    /// The bar of a page must hold the same buttons before and after Back uncovers it.
    @Test func backChangesNoButtonOfThePageBelow() {
        let navigator = Navigator<String>()
        navigator.setPages(["composer", "work", "composer"], in: .library)
        var slots = [ForwardSlot<String>](repeating: ForwardSlot(), count: 3)
        func shown(_ depth: Int) -> String? {
            slots[depth].page(
                at: depth, in: navigator.pages(in: .library), ahead: navigator.nextPage(in: .library))
        }
        for depth in 0..<3 { slots[depth].cover() }
        let covered = (0..<3).map { shown($0) }
        #expect(covered == ["composer", "work", "composer"])
        for depth in [2, 1, 0] {
            let before = shown(depth)
            navigator.back()
            #expect(shown(depth) == before)
            slots[depth].rest(before: navigator.nextPage(in: .library))
            #expect(shown(depth) == before)
        }
    }

    /// A page under a new one changes no button while its bar still shows.
    @Test func aNewPageChangesNoButtonOfThePageBelowBeforeItCoversIt() {
        let navigator = Navigator<String>()
        navigator.setPages(["composer"], in: .library)
        var slot = ForwardSlot<String>()
        slot.rest(before: nil)
        func shown() -> String? {
            slot.page(at: 1, in: navigator.pages(in: .library), ahead: navigator.nextPage(in: .library))
        }
        navigator.open("work", in: .library)
        #expect(shown() == nil)
        slot.cover()
        #expect(shown() == "work")
        navigator.back()
        slot.rest(before: navigator.nextPage(in: .library))
        navigator.goForward(in: .library)
        #expect(shown() == "work")
    }

    /// Back makes the page that it leaves the next one. The bar of that page must not offer the page itself.
    @Test func thePageThatBackLeavesShowsNoForwardToItself() {
        let navigator = Navigator<String>()
        navigator.open("work", in: .library)
        var slot = ForwardSlot<String>()
        slot.rest(before: nil)
        navigator.back()
        #expect(navigator.nextPage(in: .library) == "work")
        #expect(slot.page(at: 1, in: navigator.pages(in: .library), ahead: "work") == nil)
    }

    /// Connect closes itself, and Forward must not bring it back.
    @Test func aPageThatClosesItselfLeavesNoForwardBelow() {
        let navigator = Navigator<String>()
        var slot = ForwardSlot<String>()
        navigator.open("connect", in: .library)
        slot.cover()
        navigator.close("connect", in: .library)
        #expect(slot.page(at: 0, in: navigator.pages(in: .library), ahead: navigator.nextPage(in: .library)) == nil)
    }

    @Test func aChangeOfTheTabKeepsForward() {
        let navigator = Navigator<String>()
        navigator.open("work", in: .library)
        navigator.back()
        navigator.selectTab(.search)
        #expect(navigator.nextPage(in: .search) == nil)
        navigator.open("composer", in: .search)
        navigator.goBack(from: .search)
        #expect(navigator.selection == .library)
        #expect(navigator.nextPage(in: .library) == "work")
    }

    @Test func aSecondTabTapKeepsThePagesForForward() {
        let navigator = Navigator<String>()
        navigator.setPages(["composer", "work", "recording"], in: .library)
        navigator.back()
        navigator.selectTab(.library)
        for page in ["composer", "work", "recording"] {
            #expect(navigator.nextPage(in: .library) == page)
            navigator.goForward(in: .library)
        }
    }

    @Test func anotherPageEndsForward() {
        let opened = Navigator<String>()
        opened.setPages(["composer", "work"], in: .library)
        opened.back()
        opened.open("performer", in: .library)
        #expect(opened.nextPage(in: .library) == nil)
        opened.back()
        #expect(opened.nextPage(in: .library) == "performer")

        let pushed = Navigator<String>()
        pushed.setPages(["composer", "work"], in: .library)
        pushed.setPages(["composer"], in: .library)
        // The system reports a push of the same page as of any other one.
        pushed.setPages(["composer", "work"], in: .library)
        #expect(pushed.nextPage(in: .library) == nil)
    }

    @Test func aLinkToTheChartEndsForwardInTheChronology() {
        let navigator = Navigator<String>()
        navigator.open("work", in: .library)
        navigator.back()
        navigator.setPages(["work", "composer"], in: .chronology)
        navigator.setPages(["work"], in: .chronology)
        navigator.showChronology()
        #expect(navigator.nextPage(in: .chronology) == nil)
        #expect(navigator.nextPage(in: .library) == "work")
    }

    /// A page that has done its work closes itself. That is no step back.
    @Test func aPageThatClosesItselfDoesNotComeBack() {
        let navigator = Navigator<String>()
        navigator.setPages(["settings", "connect"], in: .library)
        navigator.close("settings", in: .library)
        #expect(navigator.pages(in: .library) == ["settings", "connect"])
        navigator.close("connect", in: .library)
        #expect(navigator.pages(in: .library) == ["settings"])
        #expect(navigator.nextPage(in: .library) == nil)
    }

    @Test func slidingDownKeepsThePageUnderThePlayer() {
        let navigator = Navigator<String>()
        navigator.setPages(["composer", "work", "recording"], in: .library)
        navigator.openPlayer()
        #expect(navigator.isPlayerOpen)
        navigator.closePlayer()
        #expect(!navigator.isPlayerOpen)
        #expect(navigator.selection == .library)
        #expect(navigator.pages(in: .library) == ["composer", "work", "recording"])
    }

    /// A finger can hold a player that is already closed for the navigator. Each command must reach it.
    @Test func everyNavigationCommandCallsThePlayer() {
        let navigator = Navigator<String>()
        var calls = navigator.playerCalls
        func expectCall(_ name: String, _ command: () -> Void) {
            command()
            #expect(navigator.playerCalls > calls, "\(name) does not call the player")
            #expect(!navigator.isPlayerOpen)
            calls = navigator.playerCalls
        }
        expectCall("Another tab") { navigator.selectTab(.search) }
        expectCall("The same tab") { navigator.selectTab(.search) }
        expectCall("Back to a tab") { navigator.goBack(from: .search) }
        expectCall("A page") { navigator.open("work", in: .library) }
        expectCall("The chart") { navigator.showChronology() }
        expectCall("Close") { navigator.closePlayer() }
        navigator.playerMoved(isOpen: true)
        #expect(navigator.isPlayerOpen)
        #expect(navigator.playerCalls == calls, "The finger that moved the player calls it too")
    }

    @Test func theEndOfPlaybackClosesThePlayerAndKeepsThePage() {
        let navigator = Navigator<String>()
        navigator.setPages(["composer", "work"], in: .library)
        navigator.openPlayer()
        navigator.playbackChanged(hasItem: true)
        #expect(navigator.isPlayerOpen)
        navigator.playbackChanged(hasItem: false)
        #expect(!navigator.isPlayerOpen)
        #expect(navigator.pages(in: .library) == ["composer", "work"])
    }

    @Test(arguments: AppTab.allCases, AppTab.allCases)
    func everyTabLeavesThePlayerOnItsLastPage(underlying: AppTab, tapped: AppTab) {
        let navigator = Navigator<String>()
        for tab in AppTab.allCases {
            navigator.setPages(["root-child", tab.rawValue], in: tab)
        }
        navigator.select(underlying)
        navigator.openPlayer()
        navigator.selectTab(tapped)
        #expect(!navigator.isPlayerOpen)
        #expect(navigator.selection == tapped)
        for tab in AppTab.allCases {
            #expect(navigator.pages(in: tab) == ["root-child", tab.rawValue])
        }
        navigator.selectTab(tapped)
        #expect(navigator.pages(in: tapped).isEmpty)
    }
}

/// A page that Forward opens reads the library at that time. The navigator keeps only the names of the pages.
@MainActor
struct ForwardLibraryTests {
    private func song(_ album: String, genre: String) -> Song {
        Song(
            id: album, title: "Movement", album: album, albumId: album, track: 1, genres: [.init(name: genre)],
            displayComposer: "Fixture",
            contributors: [.init(role: "conductor", artist: .init(id: "p-\(album)", name: "Person \(album)"))],
            works: [.init(name: "Work")])
    }

    private func launch(on device: ClassicalFilterTests.Device) async throws -> Library {
        try await device.launch([
            song("a", genre: "Classical > Concerto"), song("b", genre: "Classical > Opera"),
        ])
    }

    @Test func forwardShowsTheChangesSinceBack() async throws {
        let device = try ClassicalFilterTests.Device()
        defer { device.clear() }
        let library = try await launch(on: device)
        let work = try #require(library.index.composers.first?.works.first)
        #expect(work.recordings.count == 2)
        let navigator = AppNavigator()
        navigator.open(.work(work.id), in: .library)
        navigator.back()

        library.filter = ClassicalFilter([[.genreContains("Concerto")], [.hasWork]])
        await library.filterSettled()
        navigator.goForward(in: .library)

        let page = try #require(navigator.pages(in: .library).last)
        guard case .work(let shown) = page.content(in: library) else {
            Issue.record("Forward did not open the work")
            return
        }
        #expect(shown.recordings.map(\.album) == ["a"])
    }

    /// A page without its thing stays on the way and says that it is gone. The pages after it stay in reach.
    @Test func forwardFindsNothingThatTheLibraryLost() async throws {
        let device = try ClassicalFilterTests.Device()
        defer { device.clear() }
        let library = try await launch(on: device)
        let work = try #require(library.index.composers.first?.works.first)
        let recording = try #require(work.recordings.first)
        let performer = try #require(library.index.performers.first)
        let album = try #require(recording.songs.first?.albumKey)
        let pages: [Page] = [
            .composer(work.composer), .work(work.id), .sources(work: work.id),
            .recording(work: work.id, recording: recording.id), .rawTags(work: work.id, recording: recording.id),
            .performer(performer.name), .album(album),
        ]
        for page in pages { #expect(page.content(in: library) != nil, "\(page)") }
        let navigator = AppNavigator()
        navigator.setPages(pages, in: .library)
        navigator.selectTab(.library)

        library.clear()

        for page in pages {
            navigator.goForward(in: .library)
            #expect(navigator.pages(in: .library).last == page)
            #expect(page.content(in: library) == nil, "\(page)")
        }
    }
}
