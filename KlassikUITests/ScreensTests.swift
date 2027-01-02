import CryptoKit
import UIKit
import XCTest

// Each area is one class, and each test starts from a reset app and keeps a few screenshots. So a UI change can
// walk only its own area, and one failed test does not stop the screenshots of the others. scripts/screens.sh
// takes the class names without "Screens" in KLASSIK_UI. scripts/screen_report.py reads the names of the
// screenshots from the snap calls in this file.

/// The three tabs, the stack of each tab and the back arrow between them.
final class PlacesScreens: ScreensTestCase {
    @MainActor
    func testStayOfflineLineOnLibraryAndSearch() throws {
        let app = try launchAndConnect(openComposers: false)
        openSettings(app)
        reveal(app.buttons["server-connection"], in: app).tap()
        setStayOffline(app, true)
        openTab(app, "Library")
        XCTAssertTrue(app.links["Go Online"].waitUntilExists(timeout: 10))
        XCTAssertTrue(
            app.descendants(matching: .any)
                .matching(NSPredicate(format: "label CONTAINS %@", "Offline.")).firstMatch.exists)
        snap(app, "01v-library-stay-offline")
        pull(app)
        // The pill of a sync or its result is a button. The offline pill is not.
        XCTAssertFalse(
            eventually(timeout: 3) { app.buttons["lookup-line"].exists },
            "An offline pull shows another status")
        XCTAssertTrue(app.links["Go Online"].exists, "An offline pull hides the choice")
        snap(app, "01y-library-offline-pull-failed")
        openTab(app, "Search")
        XCTAssertTrue(app.links["Go Online"].waitUntilExists(timeout: 10))
        snap(app, "02v-search-stay-offline")

        app.terminate()
        app.launchArguments = ["-hideTips"] + Self.settledLookups
        app.launch()
        XCTAssertTrue(app.links["Go Online"].waitUntilExists(timeout: 15))
        snap(app, "01w-library-offline-restart")
        app.links["Go Online"].tap()
        XCTAssertTrue(app.links["Go Online"].waitUntilGone(timeout: 15))
    }

    @MainActor
    func testSlowFirstAnswerDoesNotDrawOffline() throws {
        let app = try launchAndConnect(openComposers: false)
        app.terminate()
        app.launchArguments = ["-hideTips", "-slowFirstAnswer"] + Self.settledLookups
        app.launch()
        let offline = app.links["Stay Offline"]
        let cards = app.descendants(matching: .any).matching(identifier: "library-card")
        let dimmed = cards.matching(NSPredicate(format: "label CONTAINS %@", "Not on this iPhone")).firstMatch
        let composers = app.buttons["library-composers"]
        let pick = app.descendants(matching: .any)["library-pick-text"].firstMatch
        var sawOffline = false
        XCTAssertTrue(
            eventually(timeout: 10) {
                sawOffline = sawOffline || offline.exists || dimmed.exists
                return composers.exists || pick.exists
            })
        XCTAssertFalse(sawOffline, "The library opened offline")
        XCTAssertFalse(
            eventually(timeout: 4) { offline.exists || dimmed.exists },
            "A slow first answer drew the offline line or dimmed the library")
        snap(app, "01x-library-slow-first-answer")
    }

    @MainActor
    func testComposerListPage() throws {
        let app = try launchAndConnect()
        let find = app.textFields["list-find"]
        XCTAssertTrue(find.exists)
        XCTAssertTrue(app.staticTexts["list-summary"].label.contains("sorted by name"))
        find.tap()
        find.typeText("chopin\n")
        XCTAssertEqual(app.buttons.matching(identifier: "composer").count, 1)
        snap(app, "02n-composers-find")
        app.buttons["search-filters"].tap()
        app.buttons["list-setting-filter"].tap()
        let term = app.buttons.matching(identifier: "filter-term").matching(
            NSPredicate(format: "label CONTAINS %@", "Frédéric Chopin")
        ).firstMatch
        XCTAssertTrue(term.waitUntilExists(timeout: 10))
        expectSheetCount(app, "filter") { $0.hasSuffix("composer") }
        term.tap()
        app.buttons["filter-done"].tap()
        XCTAssertTrue(app.staticTexts["list-summary"].label.contains("filtered by"))
        snap(app, "02o-composers-filtered")
        let reset = app.links["reset filters"]
        XCTAssertTrue(reset.exists)
        reset.tap()
        XCTAssertFalse(app.staticTexts["list-summary"].label.contains("filtered by"))
        XCTAssertEqual(find.value as? String, "chopin")
        app.buttons["search-clear"].tap()
        app.buttons["search-filters"].tap()
        app.buttons["list-setting-form"].tap()
        app.buttons["Compact list"].tap()
        app.buttons["list-filter-done"].tap()
        snap(app, "02p-composers-compact")
        app.buttons["search-filters"].tap()
        app.buttons["list-setting-form"].tap()
        app.buttons["Grid"].tap()
        app.buttons["list-filter-done"].tap()
        let faces = app.buttons.matching(identifier: "composer")
        XCTAssertGreaterThanOrEqual(faces.count, 3)
        XCTAssertEqual(faces.element(boundBy: 0).frame.minY, faces.element(boundBy: 2).frame.minY, accuracy: 1)
        snap(app, "02q-composers-grid")
        composer(app, "Frédéric Chopin").tap()
        // The composer tabs read as a group, not as a button.
        XCTAssertTrue(app.descendants(matching: .any)["composer-tabs"].firstMatch.waitUntilExists(timeout: 10))
        back(app)
        XCTAssertTrue(find.waitUntilExists(timeout: 10))
        back(app)
        openComposerList(app)
        XCTAssertTrue(app.textFields["list-find"].waitUntilExists(timeout: 10))
        app.buttons["search-filters"].tap()
        app.buttons["list-setting-form"].tap()
        XCTAssertTrue(app.buttons["Rich list"].isSelected)
        expectSheetCount(app, "list-filter") { $0.hasSuffix("composers") }
        expectSheetBar(app, "list-filter")
        snap(app, "02r-composers-fresh-visit")
    }

    @MainActor
    func testComposerGridAtAccessibilitySizes() throws {
        for (size, columns) in [
            ("UICTContentSizeCategoryAccessibilityM", 2), ("UICTContentSizeCategoryAccessibilityXL", 1),
        ] {
            let app = try launchAndConnect(
                openComposers: false, arguments: ["-UIPreferredContentSizeCategoryName", size])
            openComposerList(app)
            XCTAssertTrue(app.textFields["list-find"].waitUntilExists(timeout: 10))
            app.buttons["search-filters"].tap()
            let form = reveal(app.buttons["list-setting-form"], in: app)
            if columns == 2 { snap(app, "02s-composers-filters-ax1") }
            form.tap()
            app.buttons["Grid"].tap()
            app.buttons["list-filter-done"].tap()
            let faces = app.buttons.matching(identifier: "composer")
            XCTAssertTrue(waitUntilStill(faces.firstMatch, timeout: 10))
            if columns == 2 {
                XCTAssertEqual(faces.element(boundBy: 0).frame.minY, faces.element(boundBy: 1).frame.minY, accuracy: 1)
            }
            if columns == 2 { snap(app, "02s-composers-grid-ax1") } else { snap(app, "02t-composers-grid-ax3") }
            // The list builds a grid row only near the screen, so the second row can need a scroll first.
            let firstName = faces.element(boundBy: 0).label
            for _ in 0..<4 where faces.count <= columns {
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6))
                    .press(
                        forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)))
            }
            let labels = faces.allElementsBoundByIndex.map(\.label)
            guard let top = labels.firstIndex(of: firstName), top + columns < labels.count else {
                return XCTFail("No second grid row after \(firstName): \(labels)")
            }
            XCTAssertGreaterThan(
                faces.element(boundBy: top + columns).frame.minY, faces.element(boundBy: top).frame.minY)
            app.terminate()
        }
    }

    /// A Performers row title opens Performers with the row's people first. Lines read tagged roles and recording
    /// counts in every form; a line opens the performer page and Back returns to the list.
    @MainActor
    func testPerformerListPage() throws {
        let app = try launchAndConnect(openComposers: false)
        let edit = app.buttons["library-edit"]
        XCTAssertTrue(edit.waitUntilExists(timeout: 10))
        edit.tap()
        XCTAssertTrue(waitUntilStill(app.buttons["edit-done"], timeout: 10))
        app.buttons["edit-add"].tap()
        XCTAssertTrue(app.buttons["edit-kind-performers"].waitUntilExists(timeout: 5))
        app.buttons["edit-kind-performers"].tap()
        XCTAssertTrue(app.buttons["edit-back"].waitUntilExists(timeout: 5))
        app.buttons["edit-back"].tap()
        closeLibraryEdit(app, edited: "library-performers")

        openLibraryRow(app, "library-performers", toward: .top)
        let summary = app.staticTexts["list-summary"]
        XCTAssertTrue(summary.waitUntilExists(timeout: 10))
        XCTAssertTrue(summary.label.contains("Performers; sorted by name"), summary.label)
        let lines = app.buttons.matching(identifier: "performer")
        XCTAssertGreaterThan(lines.count, 1, "The page lists no two performers")
        let anna = lines.matching(NSPredicate(format: "label BEGINSWITH %@", "Anna Probe")).firstMatch
        XCTAssertTrue(anna.waitUntilExists(timeout: 10))
        let facts = anna.value as? String ?? ""
        XCTAssertTrue(facts.contains("Conductor") && facts.contains("recordings"), facts)
        snap(app, "02zc-performers-from-row")

        app.buttons["search-filters"].tap()
        app.buttons["list-setting-sort"].tap()
        app.buttons["Best known"].tap()
        expectSheetCount(app, "list-filter") { $0.hasSuffix("performers") }
        app.buttons["list-filter-done"].tap()
        XCTAssertTrue(summary.label.contains("sorted by best known"), summary.label)
        snap(app, "02zd-performers-best-known")
        app.buttons["search-filters"].tap()
        app.buttons["list-setting-form"].tap()
        app.buttons["Compact list"].tap()
        app.buttons["list-filter-done"].tap()
        snap(app, "02ze-performers-compact")
        let find = app.textFields["list-find"]
        find.tap()
        find.typeText("Sine Wave\n")
        XCTAssertEqual(lines.count, 1)
        XCTAssertEqual(lines.firstMatch.label, "Sine Wave Chamber Orchestra")
        snap(app, "02ze-performers-compact-wrapped")
        app.buttons["search-clear"].tap()
        app.buttons["search-filters"].tap()
        app.buttons["list-setting-form"].tap()
        app.buttons["Grid"].tap()
        app.buttons["list-filter-done"].tap()
        XCTAssertGreaterThanOrEqual(lines.count, 3)
        XCTAssertEqual(lines.element(boundBy: 0).frame.minY, lines.element(boundBy: 2).frame.minY, accuracy: 1)
        snap(app, "02zf-performers-grid")

        anna.tap()
        XCTAssertTrue(app.descendants(matching: .any)["performer-tabs"].firstMatch.waitUntilExists(timeout: 10))
        back(app)
        XCTAssertTrue(summary.waitUntilExists(timeout: 10))
        XCTAssertTrue(summary.label.contains("sorted by best known"), "Back lost the visit: \(summary.label)")
    }

    /// The Albums tile opens Albums as covers, newest added first. Every sort stays one flat list; a cover opens the
    /// album page and Back keeps the visit. The Recently added title opens Albums in its standard settings.
    @MainActor
    func testAlbumListPage() throws {
        let app = try launchAndConnect(openComposers: false)
        openLibraryRow(app, "library-link-albums")
        let summary = app.staticTexts["list-summary"]
        XCTAssertTrue(summary.waitUntilExists(timeout: 10))
        XCTAssertTrue(summary.label.contains("Albums; sorted by date added"), summary.label)
        let covers = app.buttons.matching(identifier: "album")
        XCTAssertTrue(covers.firstMatch.waitUntilExists(timeout: 10))
        XCTAssertGreaterThanOrEqual(covers.count, 2)
        let first = covers.element(boundBy: 0).frame
        let second = covers.element(boundBy: 1).frame
        XCTAssertEqual(first.minY, second.minY, accuracy: 1, "Two covers do not stand across")
        XCTAssertLessThan(first.maxX, second.minX)
        snap(app, "02zg-albums-grid")

        app.buttons["search-filters"].tap()
        app.buttons["list-setting-sort"].tap()
        app.buttons["A to Z"].tap()
        expectSheetCount(app, "list-filter") { $0.hasSuffix("Albums") }
        app.buttons["list-filter-done"].tap()
        XCTAssertTrue(summary.label.contains("sorted by title"), summary.label)
        let titles = covers.allElementsBoundByIndex.map(\.label)
        XCTAssertEqual(titles, titles.sorted { $0.localizedStandardCompare($1) == .orderedAscending })
        app.buttons["search-filters"].tap()
        app.buttons["list-setting-form"].tap()
        app.buttons["Rich list"].tap()
        app.buttons["list-filter-done"].tap()
        XCTAssertGreaterThan(covers.element(boundBy: 1).frame.minY, covers.element(boundBy: 0).frame.minY)
        snap(app, "02zh-albums-rich")
        app.buttons["search-filters"].tap()
        app.buttons["list-setting-sort"].tap()
        app.buttons["Year"].tap()
        app.buttons["list-filter-done"].tap()
        XCTAssertTrue(summary.label.contains("sorted by year"), summary.label)
        snap(app, "02zi-albums-year")

        covers.firstMatch.tap()
        XCTAssertTrue(app.buttons["play-recording"].waitUntilExists(timeout: 10))
        back(app)
        XCTAssertTrue(summary.waitUntilExists(timeout: 10))
        XCTAssertTrue(summary.label.contains("sorted by year"), "Back lost the visit: \(summary.label)")
        back(app)
        XCTAssertTrue(summary.waitUntilGone(timeout: 10))
        openLibraryRow(app, "library-added")
        let newest = expectation(
            for: NSPredicate(format: "label CONTAINS 'sorted by date added'"), evaluatedWith: summary)
        XCTAssertEqual(XCTWaiter.wait(for: [newest], timeout: 10), .completed, summary.label)
        XCTAssertTrue(covers.firstMatch.waitUntilExists(timeout: 10))
        snap(app, "02zj-albums-recently-added")
    }

    /// Each default tile opens its whole page in the standard settings. A change lasts for the visit: after Back the
    /// same tile opens the standard page again.
    @MainActor
    func testLinkTilesReopenTheStandardPages() throws {
        let app = try launchAndConnect(openComposers: false)
        let summary = app.staticTexts["list-summary"]
        let pages: [(tile: String, start: String, change: () -> Void)] = [
            ("performers", "Performers; sorted by name", { self.chooseSort(app, "Best known") }),
            ("albums", "Albums; sorted by date added", { self.chooseSort(app, "A to Z") }),
            ("genres", "Genres; sorted by name", { self.findText(app, "Romantic") }),
            ("roles", "Roles; sorted by name", { self.findText(app, "Piano") }),
        ]
        for page in pages {
            // The link row is below the strips. The list can leave its tiles out of the accessibility hierarchy.
            openLibraryRow(app, "library-link-\(page.tile)")
            XCTAssertTrue(summary.waitUntilExists(timeout: 10))
            let standard = summary.label
            XCTAssertTrue(standard.contains(page.start), standard)
            XCTAssertFalse(standard.contains("Today"), standard)
            if page.tile == "performers" { snap(app, "02zt-performers-from-tile") }
            page.change()
            XCTAssertTrue(eventually(timeout: 10) { summary.label != standard }, "Nothing changed: \(standard)")
            back(app)
            XCTAssertTrue(summary.waitUntilGone(timeout: 10))
            openLibraryRow(app, "library-link-\(page.tile)")
            XCTAssertTrue(summary.waitUntilExists(timeout: 10))
            XCTAssertEqual(summary.label, standard, "\(page.tile) kept the change of the last visit")
            back(app)
            XCTAssertTrue(summary.waitUntilGone(timeout: 10))
        }
    }

    @MainActor
    private func chooseSort(_ app: XCUIApplication, _ sort: String) {
        app.buttons["search-filters"].tap()
        app.buttons["list-setting-sort"].tap()
        app.buttons[sort].tap()
        app.buttons["list-filter-done"].tap()
    }

    @MainActor
    private func findText(_ app: XCUIApplication, _ text: String) {
        let field = app.textFields["list-find"]
        field.tap()
        field.typeText(text + "\n")
    }

    /// The Roles tile opens Roles: the app's role words A to Z, then the tagged subRoles indented under Performers, each
    /// with the number of people of the page that it opens. A role opens Performers filtered by it; Back returns to
    /// Roles. Filters opens the Filter level at once, because Roles has no Sort and no Form.
    @MainActor
    func testRoleListPage() throws {
        let app = try launchAndConnect(openComposers: false)
        openLibraryRow(app, "library-link-roles")
        let summary = app.staticTexts["list-summary"]
        XCTAssertTrue(summary.waitUntilExists(timeout: 10))
        XCTAssertTrue(summary.label.contains("Roles; sorted by name"), summary.label)
        let lines = app.buttons.matching(identifier: "role")
        XCTAssertTrue(lines.firstMatch.waitUntilExists(timeout: 10))
        let labels = lines.allElementsBoundByIndex.map(\.label)
        XCTAssertEqual(Array(labels.prefix(3)), ["Composers", "Conductors", "Performers"], labels.description)
        let piano = lines.matching(NSPredicate(format: "label == %@", "Piano")).firstMatch
        XCTAssertTrue(piano.waitUntilExists(timeout: 5), labels.description)
        XCTAssertTrue((piano.value as? String ?? "").contains("people"), piano.value as? String ?? "")
        snap(app, "02zq-roles")

        piano.tap()
        // Roles stays on the stack under Performers, so two sentences exist; the filtered one names the role.
        let filtered = app.staticTexts.matching(
            NSPredicate(format: "identifier == 'list-summary' AND label CONTAINS 'filtered by Role is Piano'"))
        XCTAssertTrue(filtered.firstMatch.waitUntilExists(timeout: 10), "Piano does not filter Performers")
        let pianists = app.buttons.matching(identifier: "performer")
        XCTAssertTrue(
            pianists.matching(NSPredicate(format: "label BEGINSWITH %@", "Daniel Keys")).firstMatch
                .waitUntilExists(timeout: 10))
        XCTAssertFalse(
            pianists.matching(NSPredicate(format: "label BEGINSWITH %@", "Anna Probe")).firstMatch.exists,
            "A conductor on a recording with a pianist passes the piano role")
        snap(app, "02zr-performers-by-role")
        back(app)
        XCTAssertTrue(
            eventually(timeout: 10) { summary.label.contains("Roles; sorted by name") }, "Back did not reach Roles")

        app.buttons["search-filters"].tap()
        let done = app.buttons["filter-done"]
        XCTAssertTrue(waitUntilStill(done, timeout: 10), "Filters does not open the Filter level")
        XCTAssertFalse(app.buttons["filter-back"].exists, "The Filter level of Roles shows Back")
        expectSheetBar(app, "filter")
        snap(app, "02zs-roles-filters")
        done.tap()
        XCTAssertTrue(done.waitUntilGone(timeout: 5))
    }

    /// The Genres tile opens Genres A to Z with work counts; Filters opens the Filter level at once. A genre opens the
    /// Results page on the Library stack: the genre is its title and stays when the conditions change. An item opens
    /// its page and Back keeps the visit. The visit saves no recent search.
    @MainActor
    func testGenresOpenUnsavedResults() throws {
        let app = try launchAndConnect(openComposers: false)
        openLibraryRow(app, "library-link-genres")
        let summary = app.staticTexts["list-summary"]
        XCTAssertTrue(summary.waitUntilExists(timeout: 10))
        XCTAssertTrue(summary.label.contains("Genres; sorted by name"), summary.label)
        let genres = app.buttons.matching(identifier: "genre")
        XCTAssertTrue(genres.firstMatch.waitUntilExists(timeout: 10))
        let names = genres.allElementsBoundByIndex.map(\.label)
        XCTAssertEqual(names, names.sorted { $0.localizedStandardCompare($1) == .orderedAscending })
        let romantic = genres.matching(NSPredicate(format: "label == %@", "Romantic")).firstMatch
        XCTAssertEqual(romantic.value as? String, "2\u{00A0}works")
        snap(app, "02zn-genres")
        app.buttons["search-filters"].tap()
        XCTAssertTrue(app.buttons["filter-done"].waitUntilExists(timeout: 10))
        XCTAssertFalse(app.buttons["list-setting-sort"].exists, "Genres offers a sort")
        app.buttons["filter-done"].tap()
        XCTAssertTrue(app.buttons["filter-done"].waitUntilGone(timeout: 5))

        reveal(romantic, in: app).tap()
        let heading = app.staticTexts["page-heading"]
        let opened = expectation(
            for: NSPredicate(format: "label CONTAINS %@", "filtered by Genre is Romantic"), evaluatedWith: summary)
        XCTAssertEqual(XCTWaiter.wait(for: [opened], timeout: 10), .completed, summary.label)
        XCTAssertEqual(heading.label, "Romantic")
        let works = app.buttons.matching(identifier: "search-work")
        XCTAssertEqual(works.count, 2)
        snap(app, "02zo-genres-results")

        app.buttons["search-filters"].tap()
        let term = app.buttons.matching(identifier: "filter-term").matching(
            NSPredicate(format: "label CONTAINS %@", "Frédéric Chopin")
        ).firstMatch
        XCTAssertTrue(term.waitUntilExists(timeout: 10))
        term.tap()
        app.buttons["filter-done"].tap()
        XCTAssertTrue(app.buttons["filter-done"].waitUntilGone(timeout: 5))
        XCTAssertTrue(summary.label.contains("Composer is Frédéric Chopin"), summary.label)
        XCTAssertEqual(heading.label, "Romantic", "The title left the genre")
        snap(app, "02zp-genres-results-filtered")

        reveal(works.firstMatch, in: app).tap()
        XCTAssertTrue(app.buttons.matching(identifier: "recording").firstMatch.waitUntilExists(timeout: 10))
        back(app)
        XCTAssertTrue(summary.waitUntilExists(timeout: 10))
        XCTAssertTrue(summary.label.contains("Composer is Frédéric Chopin"), "Back lost the visit: \(summary.label)")
        back(app)
        XCTAssertTrue(genres.firstMatch.waitUntilExists(timeout: 10))
        back(app)
        XCTAssertTrue(app.buttons["library-link-genres"].waitUntilExists(timeout: 10))

        openTab(app, "Search")
        XCTAssertTrue(app.staticTexts["search-hint"].waitUntilExists(timeout: 10), "The Results page saved a search")
        XCTAssertFalse(app.buttons.matching(identifier: "search-recent").firstMatch.exists)
    }

    /// The Recently heard title opens Recordings, last heard first, as one flat list: work title, composer and lead
    /// performer. A recording opens its page and Back keeps the visit. A Recordings row title opens the same page.
    @MainActor
    func testRecordingListPage() throws {
        // The server holds the listen data. Two plays of the fixture library, the later one last.
        try scrobble("Nocturne No. 20 in C-sharp minor, Op. posth.", minutesAgo: 90)
        try scrobble("Nocturne No. 4 in F major, Op. 15 No. 1", minutesAgo: 30)
        let app = try launchAndConnect(openComposers: false)
        // The row is the last one, and the list creates a row only when it comes near the screen.
        openLibraryRow(app, "library-heard")
        let summary = app.staticTexts["list-summary"]
        XCTAssertTrue(summary.waitUntilExists(timeout: 10))
        XCTAssertTrue(summary.label.contains("Recordings; sorted by last heard"), summary.label)
        let lines = app.buttons.matching(identifier: "recording")
        XCTAssertTrue(lines.firstMatch.waitUntilExists(timeout: 10))
        XCTAssertGreaterThan(lines.count, 2)
        XCTAssertTrue(lines.element(boundBy: 0).label.hasPrefix("Nocturne No. 4"), lines.element(boundBy: 0).label)
        XCTAssertTrue(lines.element(boundBy: 1).label.hasPrefix("Nocturne No. 20"), lines.element(boundBy: 1).label)
        let facts = lines.element(boundBy: 0).value as? String ?? ""
        XCTAssertTrue(facts.contains("Frédéric Chopin, Pia Nissimo"), facts)
        // One flat list: no Today or date headings.
        XCTAssertFalse(app.staticTexts["Today"].exists)
        snap(app, "02zk-recordings-heard")

        app.buttons["search-filters"].tap()
        app.buttons["list-setting-form"].tap()
        app.buttons["Grid"].tap()
        expectSheetCount(app, "list-filter") { $0.hasSuffix("Recordings") }
        app.buttons["list-filter-done"].tap()
        let first = lines.element(boundBy: 0).frame
        let second = lines.element(boundBy: 1).frame
        XCTAssertEqual(first.minY, second.minY, accuracy: 1, "Two covers do not stand across")
        snap(app, "02zl-recordings-grid")
        app.buttons["search-filters"].tap()
        app.buttons["list-setting-sort"].tap()
        app.buttons["A to Z"].tap()
        app.buttons["list-filter-done"].tap()
        XCTAssertTrue(summary.label.contains("sorted by work"), summary.label)

        lines.firstMatch.tap()
        XCTAssertTrue(app.buttons["play-recording"].waitUntilExists(timeout: 10))
        back(app)
        XCTAssertTrue(summary.waitUntilExists(timeout: 10))
        XCTAssertTrue(summary.label.contains("sorted by work"), "Back lost the visit: \(summary.label)")
        back(app)

        let edit = app.buttons["library-edit"]
        XCTAssertTrue(edit.waitUntilExists(timeout: 10))
        edit.tap()
        XCTAssertTrue(waitUntilStill(app.buttons["edit-done"], timeout: 10))
        app.buttons["edit-add"].tap()
        XCTAssertTrue(app.buttons["edit-kind-recordings"].waitUntilExists(timeout: 5))
        app.buttons["edit-kind-recordings"].tap()
        XCTAssertTrue(app.buttons["edit-back"].waitUntilExists(timeout: 5))
        app.buttons["edit-back"].tap()
        closeLibraryEdit(app, edited: "library-recordings")
        // A new row starts at the top, which the sheet dismissal can leave above the screen.
        openLibraryRow(app, "library-recordings", toward: .top)
        // A random row hands no sort, so the page opens in its standard settings.
        let standard = expectation(
            for: NSPredicate(format: "label CONTAINS 'sorted by last heard'"), evaluatedWith: summary)
        XCTAssertEqual(XCTWaiter.wait(for: [standard], timeout: 10), .completed, summary.label)
        XCTAssertTrue(lines.firstMatch.waitUntilExists(timeout: 10))
        snap(app, "02zm-recordings-from-row")
    }

    /// Records a play of the fixture track `title` on the server, as the app's scrobble does.
    private func scrobble(_ title: String, minutesAgo: Int) throws {
        let id = try fixtureTrack(title)
        let time = Int((Date.now.timeIntervalSince1970 - Double(minutesAgo * 60)) * 1000)
        let answer = try fixtureRequest(
            "scrobble",
            [
                .init(name: "id", value: id), .init(name: "submission", value: "true"),
                .init(name: "time", value: "\(time)"),
            ])
        XCTAssertTrue(String(decoding: answer, as: UTF8.self).contains("\"ok\""), "The server refused the play")
    }

    /// From AX1 a Library strip shows the face columns of the list grid, then part of the next card.
    @MainActor
    func testLibraryStripsAtAccessibilitySizes() throws {
        for (size, across) in [
            ("UICTContentSizeCategoryAccessibilityM", 2), ("UICTContentSizeCategoryAccessibilityXL", 1),
        ] {
            let app = try launchAndConnect(
                openComposers: false, arguments: ["-UIPreferredContentSizeCategoryName", size])
            // The lazy list removes the Daily pick after scrolling to the cards at larger sizes.
            let pick = app.descendants(matching: .any)["library-pick-text"]
            XCTAssertTrue(pick.waitUntilExists(timeout: 10), "The Library has no Daily pick sentence")
            let sentence = (pick.value as? String) ?? pick.label
            XCTAssertFalse(
                sentence.contains("l\u{00AD}ssohn"),
                "\(size): \(sentence.unicodeScalars.map { $0.isASCII ? String($0) : "<\($0.value)>" }.joined())")
            let first = reveal(app.descendants(matching: .any).matching(identifier: "library-card").firstMatch, in: app)
            XCTAssertTrue(first.exists && first.isHittable)
            let top = first.frame.minY
            // The first strip: every card at the height of its first card, in reading order. A card that the query
            // finds twice counts once.
            let frames = app.descendants(matching: .any).matching(identifier: "library-card").allElementsBoundByIndex
                .map(\.frame).filter { abs($0.minY - top) < 1 }.sorted { $0.minX < $1.minX }
            let strip = frames.reduce(into: [CGRect]()) { cards, frame in
                if let last = cards.last, abs(last.minX - frame.minX) < 1 { return }
                cards.append(frame)
            }
            XCTAssertGreaterThan(strip.count, across, "The strip has no card after its whole cards")
            guard strip.count > across else { return }
            let screen = app.frame
            for card in strip.prefix(across) {
                XCTAssertGreaterThanOrEqual(card.minX, screen.minX - 1, "\(size): a whole card starts off screen")
                XCTAssertLessThanOrEqual(card.maxX, screen.maxX + 1, "\(size): a whole card ends off screen")
            }
            let next = strip[across]
            XCTAssertGreaterThan(next.maxX, screen.maxX, "\(size): the next card shows whole")
            XCTAssertGreaterThanOrEqual(
                screen.maxX - next.minX, next.width * 0.6 - 1, "\(size): the next card shows less than 0.6")
            if across == 2 { snap(app, "02u-library-strips-ax1") } else { snap(app, "02v-library-strips-ax3") }
            app.terminate()
        }
    }

    @MainActor
    func testLibrary() throws {
        let app = try launchThroughOnboarding(snapConnect: true)
        // The default rows start with the Daily pick: a sentence and a cover that opens the item.
        XCTAssertTrue(app.buttons["library-pick-cover"].exists, "The tab shows no Daily pick")
        let composers = app.buttons["library-composers"]
        XCTAssertTrue(composers.exists)
        XCTAssertEqual(composers.label, "Composers")
        expectOneElement(composers)
        snap(app, "02-library")
        XCTAssertTrue(reveal(composers, in: app).isHittable)
        try expectInlineDisclosure(composers, in: app)
        openComposerList(app)
        XCTAssertTrue(waitUntilStill(composer(app, "Felix Mendelssohn"), timeout: 30))
        snap(app, "02d-composers")
        // The title must clear the system top blur, with the specimen gap below the bar.
        // The type style's line box reaches above the glyphs, so the check reads the drawn ink.
        let heading = app.staticTexts["page-heading"]
        XCTAssertTrue(heading.exists)
        let title = drawn(heading, in: app)
        XCTAssertGreaterThanOrEqual(
            title.minY, app.navigationBars.firstMatch.frame.maxY + Layout.headTop - 1, "Title ink \(title)")
        expectPageEdges(title, in: app, "Composers title")
        let rows = app.buttons.matching(identifier: "composer")
        XCTAssertGreaterThan(rows.count, 1, "The list has no two composers")
        expectHairline(between: rows.element(boundBy: 0), and: rows.element(boundBy: 1), in: app, "Composer hairline")
        back(app)
        XCTAssertTrue(waitUntilStill(app.buttons["library-composers"]))
        XCTAssertFalse(app.buttons["lookup-line"].exists, "`settledLookups` does not name the account of the app")
        for tile in ["performers", "albums", "genres", "roles"] {
            let button = reveal(app.buttons["library-link-\(tile)"], in: app)
            XCTAssertTrue(button.exists && button.isHittable, "No \(tile) tile")
        }
    }

    /// A pull during the first lookup pass returns to the same pill under the large title.
    @MainActor
    func testLibraryPullShowsTheSyncLine() throws {
        let app = try launchAndConnect(openComposers: false, arguments: ["-holdLookups"])
        let line = app.buttons["lookup-line"]
        XCTAssertTrue(app.staticTexts["page-heading"].waitForExistence(timeout: 30))
        XCTAssertTrue(waitUntilStill(line, timeout: 30))
        let before = line.frame
        XCTAssertTrue(
            pullLibrary(app) { line.exists && line.label.contains("Synced just now.") },
            "The pill does not show the sync result")
        XCTAssertTrue(line.label.contains("Details"))
        snap(app, "02w-library-sync-line")
        XCTAssertEqual(line.frame.minX, before.minX, accuracy: 1)
        XCTAssertEqual(line.frame.minY, before.minY, accuracy: 1)
        XCTAssertEqual(line.frame.width, before.width, accuracy: 1)
        XCTAssertEqual(line.frame.height, before.height, accuracy: 1)
        XCTAssertTrue(
            eventually(timeout: 7) { !line.label.contains("Synced just now.") },
            "The sync result does not give way to the lookups")
        XCTAssertEqual(line.frame.height, before.height, accuracy: 1)
    }

    /// Until the first lookups are done, Library and Chronology explain the background work. A tap opens the detail.
    /// `-holdLookups` keeps the works pass running, and people wait on the metered connection.
    @MainActor
    func testLookupLineOpensTheFiveJobs() throws {
        let app = try launchAndConnect(openComposers: false, arguments: ["-holdLookups", "-meteredNetwork"])
        let line = app.buttons["lookup-line"]
        let first = app.descendants(matching: .any)["library-pick-text"].firstMatch
        XCTAssertTrue(first.waitUntilExists(timeout: 10), "The Library has no first row")
        let before = line.exists ? "under the line" : "\(first.frame.minY)"
        XCTAssertTrue(line.waitUntilExists(timeout: 30), "The Library shows no lookup line")
        let works = NSPredicate(format: "label CONTAINS 'Adding dates and pictures…'")
        let named = expectation(for: works, evaluatedWith: line)
        XCTAssertEqual(XCTWaiter.wait(for: [named], timeout: 30), .completed, "The line reads \(line.label)")
        XCTAssertTrue(waitUntilStill(line))
        XCTAssertGreaterThanOrEqual(
            line.frame.minY, app.staticTexts["page-heading"].frame.maxY, "The line is not under the title")
        // The other tests start without the line, so only this one shows what its coming does to the rows.
        XCTAssertGreaterThanOrEqual(first.frame.minY, line.frame.maxY, "The line covers the first row")
        print("The lookup line moved the first row from y \(before) to \(first.frame.minY)")
        snap(app, "02x-library-lookup-line")

        line.tap()
        let detail = app.navigationBars["In the Background"]
        XCTAssertTrue(waitUntilStill(detail), "The tap opens no stable detail")
        detail.swipeUp()
        let jobs = app.descendants(matching: .any).matching(identifier: "lookup-job")
        let composers = jobs.matching(NSPredicate(format: "label == %@", "Composers")).firstMatch
        XCTAssertTrue(composers.waitUntilExists(timeout: 10))
        XCTAssertTrue(app.staticTexts["lookup-wikidata"].exists)
        XCTAssertTrue(jobs.matching(NSPredicate(format: "label == %@", "Performers")).firstMatch.exists)
        XCTAssertTrue(
            (composers.value as? String ?? "").hasPrefix("Waiting, "), "The composers do not wait for a connection")
        let dates = jobs.matching(NSPredicate(format: "label == %@", "Work dates")).firstMatch
        XCTAssertTrue(reveal(dates, in: app).exists)
        XCTAssertTrue((dates.value as? String ?? "").hasSuffix(" of 11"))
        let worksCount = jobs.matching(NSPredicate(format: "label == %@", "Works")).firstMatch
        XCTAssertTrue(reveal(worksCount, in: app).exists)
        XCTAssertTrue((worksCount.value as? String ?? "").hasSuffix(" of 11"))
        XCTAssertTrue(app.staticTexts["lookup-musicbrainz"].exists)
        expectSheetBar(app, "sheet")
        snap(app, "02y-lookup-detail")
        let covers = jobs.matching(NSPredicate(format: "label == %@", "Album covers")).firstMatch
        XCTAssertTrue(reveal(covers, in: app).exists)
        XCTAssertTrue(app.staticTexts["lookup-server"].exists)
        app.buttons["sheet-done"].tap()
        XCTAssertTrue(detail.waitUntilGone(timeout: 5))

        // No composer has life dates yet, and the pill explains why.
        openTab(app, "Chronology")
        XCTAssertTrue(app.staticTexts["No Composers"].waitUntilExists(timeout: 10))
        XCTAssertTrue(waitUntilStill(line), "The Chronology shows no stable lookup line")
        XCTAssertGreaterThanOrEqual(
            line.frame.minY, app.staticTexts["All composers"].frame.maxY, "The line is not under the head")
        snap(app, "02z-chronology-lookup-line")
    }

    @MainActor
    func testLookupPillAtLargestTextSize() throws {
        let app = try launchFresh(
            arguments: [
                "-walkSignIn", "-holdLookups", "-meteredNetwork",
                "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
            ])
        // Wait at the top of the Library while its first layout settles. Revealing Composers can unload
        // the status row before the lookup line appears.
        let composers = app.buttons["library-composers"]
        let pick = app.descendants(matching: .any)["library-pick-text"].firstMatch
        let error = app.staticTexts["walk-sign-in-error"]
        XCTAssertTrue(
            eventually(timeout: 90) { error.exists || composers.exists || pick.exists },
            "No Library after sign-in")
        if error.exists {
            XCTFail(error.label)
            return
        }
        let line = app.buttons["lookup-line"]
        XCTAssertTrue(line.waitUntilExists(timeout: 30), "The Library shows no lookup line")
        bring(line) { app.swipeDown() }
        XCTAssertLessThan(line.frame.height, app.frame.height / 3)
        snap(app, "02za-library-lookup-large-text")
        waitForLibrary(app, openComposers: false)
        openTab(app, "Chronology")
        XCTAssertTrue(line.waitUntilExists(timeout: 10))
        XCTAssertLessThan(line.frame.height, app.frame.height / 3)
        snap(app, "02zb-chronology-lookup-large-text")
    }

    /// Edit raises the half-height sheet over the live tab. Add, select, set, move and delete change the tab at once,
    /// and a tap on the tab selects a row and opens nothing.
    @MainActor
    func testLibraryEditMode() throws {
        let app = try launchAndConnect(openComposers: false)
        let edit = app.buttons["library-edit"]
        XCTAssertTrue(edit.waitUntilExists(timeout: 10))
        edit.tap()
        let done = app.buttons["edit-done"]
        XCTAssertTrue(waitUntilStill(done, timeout: 10))
        XCTAssertGreaterThan(done.frame.minY, app.frame.height / 3, "The sheet is not at half height")
        XCTAssertFalse(app.buttons["edit-back"].exists, "The first level shows Back")
        XCTAssertTrue(app.buttons["edit-add"].exists, "Add row is not at the top")
        let lines = app.buttons.matching(identifier: "edit-line")
        XCTAssertTrue(lines.firstMatch.waitUntilExists(timeout: 5))
        XCTAssertGreaterThanOrEqual(lines.count, 3)
        XCTAssertTrue(lines.element(boundBy: 0).label.contains("Daily pick"), lines.element(boundBy: 0).label)
        XCTAssertTrue(lines.element(boundBy: 1).label.contains("Composers"), lines.element(boundBy: 1).label)
        // Edit keeps its place in the bar and shows as selected while the sheet is up.
        XCTAssertTrue(edit.isHittable, "Edit leaves an empty place in the bar")
        XCTAssertTrue(edit.isSelected, "Edit is not selected while the sheet is up")
        expectSheetBar(app, "edit")
        snap(app, "02u-library-edit-list")

        // A tap on the tab selects the row and shows its settings. It opens no page.
        app.buttons["library-row-composers"].tap()
        XCTAssertTrue(app.buttons["edit-back"].waitUntilExists(timeout: 5), "The row settings show no Back")
        XCTAssertTrue(app.buttons["edit-field-sort"].exists)
        XCTAssertTrue(app.navigationBars["Library"].exists, "A tap on the tab opened a page")
        XCTAssertTrue(app.buttons["library-row-composers"].isSelected, "The row of the tab is not selected")
        expectSheetBar(app, "edit")
        snap(app, "02v-library-edit-row")

        app.buttons["edit-field-filter"].tap()
        XCTAssertTrue(app.buttons["filter-back"].waitUntilExists(timeout: 5))
        let narrow = app.textFields["filter-narrow"]
        narrow.tap()
        narrow.typeText("Bach\n")
        let bach = app.buttons.matching(identifier: "filter-term")
            .matching(NSPredicate(format: "label CONTAINS %@", "Johann Sebastian Bach")).firstMatch
        XCTAssertTrue(bach.waitUntilExists(timeout: 5))
        bach.tap()
        expectSheetCount(app, "filter") { $0 == "1\u{00A0}result" }
        XCTAssertEqual(app.buttons["library-row-composers"].label, "Composers, Johann Sebastian Bach")
        expectSheetBar(app, "filter")
        snap(app, "02x-library-row-filter")
        app.buttons["filter-back"].tap()
        XCTAssertTrue(app.buttons["edit-field-filter"].waitUntilExists(timeout: 5))
        XCTAssertTrue(app.buttons["edit-field-filter"].label.contains("Johann Sebastian Bach"))
        // The settings head names the main part of the row title. The Filter line names the filter.
        let bar = sheetBar(app, "edit")
        XCTAssertTrue(bar.staticTexts["Composers"].exists, "The row settings head is not the main part")
        XCTAssertFalse(bar.staticTexts["Composers, Johann Sebastian Bach"].exists, "The head names the filter")
        // The head is one line: less than two lines of its type style.
        let head = bar.staticTexts["Composers"]
        XCTAssertEqual(head.label, "Composers")
        XCTAssertLessThan(
            head.frame.height, UIFont.preferredFont(forTextStyle: .headline).lineHeight * 1.5,
            "The row settings head wraps")
        snap(app, "02x-library-row-filtered-head")
        app.buttons["edit-field-filter"].tap()
        let used = app.buttons.matching(identifier: "filter-term")
            .matching(NSPredicate(format: "label CONTAINS %@", "Johann Sebastian Bach")).firstMatch
        XCTAssertTrue(used.waitUntilExists(timeout: 5))
        used.tap()
        XCTAssertEqual(app.buttons["library-row-composers"].label, "Composers")
        app.buttons["filter-back"].tap()
        app.buttons["edit-field-sort"].tap()
        XCTAssertTrue(app.buttons["edit-choice-best"].waitUntilExists(timeout: 5))
        app.buttons["edit-choice-best"].tap()
        XCTAssertEqual(app.buttons["library-row-composers"].label, "Best known composers")
        snap(app, "02v-library-best-known")

        // Add row puts the new row below the selected row, and the tab shows it at once.
        app.buttons["edit-back"].tap()
        app.buttons["edit-add"].tap()
        XCTAssertTrue(app.buttons["edit-kind-albums"].waitUntilExists(timeout: 5))
        expectSheetBar(app, "edit")
        snap(app, "02w-library-edit-add")
        app.buttons["edit-kind-albums"].tap()
        XCTAssertTrue(app.buttons["library-row-albums"].waitUntilExists(timeout: 5), "The tab shows no new row")
        app.buttons["edit-field-count"].tap()
        app.buttons["edit-choice-6"].tap()
        app.buttons["edit-field-form"].tap()
        app.buttons["edit-choice-tiles"].tap()
        app.buttons["edit-back"].tap()
        let albums = lines.matching(NSPredicate(format: "label CONTAINS %@", "6 tiles"))
        XCTAssertTrue(albums.firstMatch.waitUntilExists(timeout: 5), "A setting left the line unchanged")
        XCTAssertTrue(lines.element(boundBy: 2).label.contains("Albums"), lines.element(boundBy: 2).label)

        // The tab holds its Daily pick, so a second one cannot be added.
        app.buttons["edit-add"].tap()
        XCTAssertTrue(app.buttons["edit-kind-pick"].waitUntilExists(timeout: 5))
        XCTAssertFalse(app.buttons["edit-kind-pick"].isEnabled, "A second Daily pick can be added")
        app.buttons["edit-back"].tap()

        // A long press lifts a line, as in any iOS list, and a drag puts it in another place.
        let first = lines.element(boundBy: 0)
        let before = first.label
        // The system drop needs a slow drag that rests on its target. The first drag since the simulator booted can
        // lift the line and then start no drag session; later drags start one, also in a new app process. That
        // drag is lost, so a lost drag repeats; three lost drags fail the check.
        var result = XCTWaiter.Result.timedOut
        for _ in 0..<3 where result != .completed {
            first.press(
                forDuration: 1, thenDragTo: lines.element(boundBy: 2), withVelocity: .slow, thenHoldForDuration: 1)
            // The drop animates before the list reports the new order.
            let moved = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "label != %@", before), object: lines.element(boundBy: 0))
            result = XCTWaiter.wait(for: [moved], timeout: 5)
        }
        XCTAssertEqual(result, .completed, "The drag did not move the line")
        XCTAssertTrue(app.buttons["edit-add"].exists, "The drag opened the settings of the line")

        // The system swipe to the left shows Delete, and Delete removes the row from the tab.
        // The system list draws only the lines near the screen, so the sheet count says how many rows are left.
        let rowCount = sheetCount(app, "edit")
        let count = Int(rowCount.label.prefix(while: \.isNumber)) ?? 0
        let delete = app.buttons["Delete"].firstMatch
        swipeLeft(lines.element(boundBy: 0), until: delete, "A swipe shows no Delete")
        delete.tap()
        let removed = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label BEGINSWITH %@", "\(count - 1)"), object: rowCount)
        XCTAssertEqual(XCTWaiter.wait(for: [removed], timeout: 5), .completed, "Delete left the line in the sheet")

        closeLibraryEdit(app, edited: "library-albums")
        XCTAssertTrue(app.navigationBars["Library"].exists)
        XCTAssertFalse(edit.isSelected, "Edit stays selected after Done")

        // A tap on the selected Edit ends editing, as Done does.
        edit.tap()
        XCTAssertTrue(waitUntilStill(done, timeout: 10))
        edit.tap()
        XCTAssertTrue(done.waitUntilGone(timeout: 5), "A tap on the selected Edit leaves the sheet up")
        expectHitPoint(ofHeading: "library-albums", in: app)
    }

    /// The settings of the link list check, uncheck and reorder its links, and the tab follows.
    @MainActor
    func testLinkListSettings() throws {
        let app = try launchAndConnect(openComposers: false)
        let edit = app.buttons["library-edit"]
        XCTAssertTrue(edit.waitUntilExists(timeout: 10))
        edit.tap()
        XCTAssertTrue(waitUntilStill(app.buttons["edit-done"], timeout: 10))
        let line = app.buttons.matching(identifier: "edit-line")
            .matching(NSPredicate(format: "label CONTAINS %@", "Performers, Albums, Genres, Roles")).firstMatch
        XCTAssertTrue(line.waitUntilExists(timeout: 5), "The sheet has no line for the link list")
        line.tap()
        func link(_ id: String) -> XCUIElement { app.buttons["edit-link-\(id)"] }
        XCTAssertTrue(waitUntilStill(link("performers"), timeout: 5), "The settings show no links")
        for id in ["performers", "albums", "genres", "roles"] {
            XCTAssertTrue(link(id).isSelected, "\(id) is not checked")
        }
        snap(app, "02w-library-edit-links")

        link("albums").tap()
        let unchecked = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "isSelected == false"), object: link("albums"))
        XCTAssertEqual(XCTWaiter.wait(for: [unchecked], timeout: 5), .completed, "A tap does not uncheck a link")

        // The handle is at the end of the line, outside the button. A lost first drag repeats, as in the row list.
        func handle(_ id: String) -> XCUICoordinate {
            let sheet = app.otherElements["edit-sheet"].frame
            let origin = app.coordinate(withNormalizedOffset: .zero)
            return origin.withOffset(CGVector(dx: sheet.maxX - 40, dy: link(id).frame.midY))
        }
        var isMoved = false
        for _ in 0..<3 where !isMoved {
            handle("genres").press(
                forDuration: 0.5, thenDragTo: handle("performers"), withVelocity: .slow, thenHoldForDuration: 1)
            isMoved = eventually(timeout: 5) { link("genres").frame.minY < link("performers").frame.minY }
        }
        XCTAssertTrue(isMoved, "The handle does not move a link")
        snap(app, "02w-library-edit-links-changed")

        // The sheet covers the lower lines, and the list draws only the lines near the screen.
        bring(link("composers")) { app.otherElements["edit-sheet"].swipeUp() }
        link("composers").tap()
        XCTAssertTrue(link("composers").waitForSelection(timeout: 5), "A tap does not check a link")
        app.buttons["edit-done"].tap()
        XCTAssertTrue(app.buttons["edit-done"].waitUntilGone(timeout: 5))

        let first = reveal(app.buttons["library-link-genres"], in: app)
        XCTAssertTrue(app.buttons["library-link-composers"].waitUntilExists(timeout: 5), "The tab has no new tile")
        XCTAssertFalse(app.buttons["library-link-albums"].exists, "The tab keeps the unchecked tile")
        XCTAssertLessThan(
            first.frame.minX, app.buttons["library-link-performers"].frame.minX, "The tiles keep the old order")
        snap(app, "02w-library-links-changed")
    }

    /// At the largest text size every link name ends before its handle, and a listener can check, uncheck and drag
    /// the links.
    @MainActor
    func testLinkListSettingsAtTheLargestText() throws {
        // The home indicator area of an iPhone without a Home button.
        let homeIndicator: CGFloat = 34
        let app = try launchAndConnect(
            openComposers: false,
            arguments: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        let edit = app.buttons["library-edit"]
        XCTAssertTrue(edit.waitUntilExists(timeout: 10))
        edit.tap()
        let sheet = app.otherElements["edit-sheet"]
        XCTAssertTrue(waitUntilStill(sheet, timeout: 10), "The edit sheet does not show")
        XCTAssertLessThan(sheet.frame.minY, app.frame.height * 0.3, "The sheet keeps the height of standard text")
        expectSheetBar(app, "edit")
        snap(app, "02u-library-edit-list-ax5")

        let origin = app.coordinate(withNormalizedOffset: .zero)
        func point(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate { origin.withOffset(CGVector(dx: x, dy: y)) }
        /// The part of the screen where the sheet shows its lines.
        func area() -> CGRect {
            let list = sheet.collectionViews.firstMatch
            let scroll = list.exists ? list.frame : sheet.scrollViews.firstMatch.frame
            // The list reaches under the bar, and a drag that starts on the bar moves the sheet.
            let top = max(scroll.minY, sheetBar(app, "edit").frame.maxY)
            let floor = min(scroll.maxY, app.frame.maxY - homeIndicator)
            return CGRect(x: scroll.minX, y: top, width: scroll.width, height: max(0, floor - top))
        }
        /// The frames of the named buttons that the sheet draws, all from one snapshot.
        func frames(of ids: [String]) -> [String: CGRect] {
            guard let root = try? sheet.snapshot() else { return [:] }
            var found: [String: CGRect] = [:]
            var pending: [any XCUIElementSnapshot] = [root]
            while let next = pending.popLast() {
                if next.elementType == .button, ids.contains(next.identifier) { found[next.identifier] = next.frame }
                pending += next.children
            }
            return found
        }
        /// The frames after the sheet stopped moving.
        func stillFrames(of ids: [String]) -> [String: CGRect] {
            var last: [String: CGRect] = [:]
            var same = 0
            _ = eventually(timeout: 10) {
                let now = frames(of: ids)
                same = !now.isEmpty && now == last ? same + 1 : 0
                last = now
                return same >= 3
            }
            return last
        }
        /// The visible part of a line, after a scroll if it needs one. A drag coasts further than the finger moves,
        /// so it can pass a line, and a system list drops a passed line from the tree. The line is thus never the
        /// guide. The scroll goes to the last line of the level, then to the first: there the list stops by itself.
        /// Each line that this test shows is on screen at one of the two ends.
        func show(_ id: String, of ids: [String]) -> CGRect {
            let view = area()
            let x = view.minX + view.width * 0.3
            for end in [ids.last, ids.first].compactMap({ $0 }) {
                let isLast = end == ids.last
                // A drag moves the list by half its height or more, and the longest level is about six heights long.
                for _ in 0..<12 {
                    let drawn = stillFrames(of: ids)
                    let part = (drawn[id] ?? .null).intersection(view)
                    if !part.isNull, part.height >= Measure.hitTarget { return part }
                    let atEnd = drawn[end].map { isLast ? $0.maxY <= view.maxY : $0.minY >= view.minY }
                    if atEnd == true { break }
                    let from = isLast ? view.maxY - 12 : view.minY + 12
                    point(x, from).press(
                        forDuration: 0.05, thenDragTo: point(x, from + view.height * (isLast ? -0.6 : 0.6)))
                }
            }
            XCTFail("The sheet does not show \(id) in \(view): \(frames(of: ids))")
            return .null
        }

        // A new link list goes to the top of the rows, so its line needs no scroll. Its settings open at once.
        app.buttons["edit-add"].tap()
        XCTAssertTrue(waitUntilStill(app.buttons["edit-kind-pick"], timeout: 5), "Add row shows no kinds")
        let kinds = [
            "pick", "composers", "performers", "recordings", "albums", "favourites", "added", "heard", "links",
            "iphone",
        ]
        let kind = show("edit-kind-links", of: kinds.map { "edit-kind-\($0)" })
        guard !kind.isNull else { return }
        point(kind.midX, kind.midY).tap()
        func link(_ id: String) -> XCUIElement { app.buttons["edit-link-\(id)"] }
        XCTAssertTrue(waitUntilStill(link("performers"), timeout: 5), "The settings show no links")
        snap(app, "02w-library-edit-links-ax5")

        let checked = ["performers", "albums", "genres", "roles"]
        let links = checked + ["composers", "favourites"]
        var handleX = CGFloat.nan
        for id in links {
            let part = show("edit-link-\(id)", of: links.map { "edit-link-\($0)" })
            guard !part.isNull else { return }
            XCTAssertGreaterThan(link(id).frame.minX, sheet.frame.minX, "\(id) starts outside the sheet")
            // The frame of the button is the whole cell with its handle, so only the pixels tell where the name ends.
            // The insets leave out the round corners of the card and the separators.
            let row = CGRect(x: sheet.frame.minX + 22, y: part.minY, width: sheet.frame.width - 44, height: part.height)
            let ink = try XCTUnwrap(ScreenPixels(app)).inkGroups(in: row.insetBy(dx: 0, dy: 12), gap: 8)
            XCTAssertEqual(
                ink.count, checked.contains(id) ? 3 : 2, "\(id) touches its check mark or its handle: \(ink)")
            if let handle = ink.last { handleX = (handle.lowerBound + handle.upperBound) / 2 }
            let before = link(id).isSelected
            XCTAssertEqual(before, checked.contains(id), "\(id) starts with the wrong check mark")
            for wanted in [!before, before] {
                point(part.midX, part.midY).tap()
                XCTAssertTrue(
                    eventually(timeout: 5) { link(id).isSelected == wanted }, "A tap does not change \(id)")
            }
        }

        // The first line of the rows is the new link list. Its settings open at the first link again.
        app.buttons["edit-back"].tap()
        let line = app.buttons.matching(identifier: "edit-line").element(boundBy: 0)
        XCTAssertTrue(waitUntilStill(line, timeout: 5), "The sheet shows no rows")
        XCTAssertTrue(line.label.contains("Performers, Albums, Genres, Roles"), line.label)
        line.tap()
        XCTAssertTrue(waitUntilStill(link("performers"), timeout: 5), "The settings show no links")

        // The handle is at the end of the line, outside the button. A lost first drag repeats, as in the row list.
        func handle(_ id: String) -> XCUICoordinate { point(handleX, link(id).frame.midY) }
        var isMoved = false
        for _ in 0..<3 where !isMoved {
            handle("performers").press(
                forDuration: 0.5, thenDragTo: handle("genres"), withVelocity: .slow, thenHoldForDuration: 1)
            isMoved = eventually(timeout: 5) { link("albums").frame.minY < link("performers").frame.minY }
        }
        XCTAssertTrue(isMoved, "The handle does not move a link")

        // The line of the row names its links in their new order.
        app.buttons["edit-back"].tap()
        XCTAssertTrue(waitUntilStill(line, timeout: 5), "The sheet shows no rows")
        XCTAssertTrue(line.label.contains("Albums, ") && line.label.contains("Performers"), line.label)
        XCTAssertFalse(line.label.contains("Performers, Albums"), "The row keeps the old order: \(line.label)")
    }

    /// A row title opens its page with the row's filter, and reset filters shows the whole page.
    @MainActor
    func testLibraryRowOpensItsPageFiltered() throws {
        let app = try launchAndConnect(openComposers: false)
        let edit = app.buttons["library-edit"]
        XCTAssertTrue(edit.waitUntilExists(timeout: 10))
        edit.tap()
        XCTAssertTrue(waitUntilStill(app.buttons["edit-done"], timeout: 10))
        app.buttons["library-row-composers"].tap()
        XCTAssertTrue(app.buttons["edit-field-filter"].waitUntilExists(timeout: 5))
        app.buttons["edit-field-filter"].tap()
        let narrow = app.textFields["filter-narrow"]
        XCTAssertTrue(narrow.waitUntilExists(timeout: 5))
        narrow.tap()
        narrow.typeText("Bach\n")
        let bach = app.buttons.matching(identifier: "filter-term")
            .matching(NSPredicate(format: "label CONTAINS %@", "Johann Sebastian Bach")).firstMatch
        XCTAssertTrue(bach.waitUntilExists(timeout: 5))
        bach.tap()
        app.buttons["filter-back"].tap()
        closeLibraryEdit(app, edited: "library-composers")

        openComposerList(app, toward: .top)
        let summary = app.staticTexts["list-summary"]
        XCTAssertTrue(summary.waitUntilExists(timeout: 10))
        XCTAssertTrue(summary.label.contains("Johann Sebastian Bach"), summary.label)
        XCTAssertEqual(app.buttons.matching(identifier: "composer").count, 1)
        snap(app, "02za-composers-from-filtered-row")
        let reset = app.links["reset filters"]
        XCTAssertTrue(reset.exists)
        reset.tap()
        XCTAssertFalse(summary.label.contains("filtered by"), summary.label)
        XCTAssertGreaterThan(app.buttons.matching(identifier: "composer").count, 1)
        snap(app, "02zb-composers-reset-from-row")
    }

    /// The filter of a Library row offers the Roles scope of Search. The row title names the role and opens its page
    /// with the same filter.
    @MainActor
    func testLibraryRowFiltersByRole() throws {
        let app = try launchAndConnect(openComposers: false)
        let edit = app.buttons["library-edit"]
        XCTAssertTrue(edit.waitUntilExists(timeout: 10))
        edit.tap()
        XCTAssertTrue(waitUntilStill(app.buttons["edit-done"], timeout: 10))
        app.buttons["library-row-composers"].tap()
        XCTAssertTrue(app.buttons["edit-field-filter"].waitUntilExists(timeout: 5))
        app.buttons["edit-field-filter"].tap()
        let kinds = app.descendants(matching: .any)["filter-scopes"]
        let roles = kinds.buttons["Roles"]
        XCTAssertTrue(roles.waitUntilExists(timeout: 5), "The row filter has no Roles scope")
        bring(roles) { kinds.swipeLeft() }
        roles.tap()
        let piano = app.buttons.matching(identifier: "filter-term")
            .matching(NSPredicate(format: "label BEGINSWITH %@", "Piano")).firstMatch
        XCTAssertTrue(piano.waitUntilExists(timeout: 10), "The Roles scope lists no Piano")
        piano.tap()
        XCTAssertTrue(
            eventually(timeout: 5) { app.buttons["library-row-composers"].label == "Composers, Piano" },
            app.buttons["library-row-composers"].label)
        snap(app, "02x-library-row-role-filter")
        app.buttons["filter-back"].tap()
        closeLibraryEdit(app, edited: "library-composers")

        openComposerList(app, toward: .top)
        let summary = app.staticTexts["list-summary"]
        XCTAssertTrue(summary.waitUntilExists(timeout: 10))
        XCTAssertTrue(summary.label.contains("Role is Piano"), summary.label)
    }

    /// Favourites and Never heard test the composer itself, name the row and reach the page behind its title. The test
    /// takes the star away again, because the fixture server keeps it for later tests.
    @MainActor
    func testLibraryRowFiltersByFavouritesAndNeverHeard() throws {
        let app = try launchAndConnect()
        let starred = "Felix Mendelssohn"
        let person = composer(app, starred)
        XCTAssertTrue(waitUntilStill(person, timeout: 30))
        person.press(forDuration: 1.2)
        XCTAssertTrue(menuFavourite(app).waitUntilExists(timeout: 5))
        if menuFavourite(app).label == "Favourite" {
            menuFavourite(app).tap()
        } else {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08)).tap()
        }
        XCTAssertTrue(eventually(timeout: 5) { !app.buttons["favourite-action"].exists }, "The menu stays open")
        back(app)

        let edit = app.buttons["library-edit"]
        XCTAssertTrue(edit.waitUntilExists(timeout: 10))
        edit.tap()
        XCTAssertTrue(waitUntilStill(app.buttons["edit-done"], timeout: 10))
        let row = app.buttons["library-row-composers"]
        row.tap()
        XCTAssertTrue(app.buttons["edit-field-filter"].waitUntilExists(timeout: 5))
        app.buttons["edit-field-filter"].tap()
        let strip = app.descendants(matching: .any)["filter-scopes"].firstMatch
        let favourites = app.buttons["filter-favourites"]
        XCTAssertTrue(favourites.waitUntilExists(timeout: 5), "The row filter has no Favourites switch")
        bring(favourites) { strip.swipeLeft() }
        favourites.tap()
        XCTAssertTrue(favourites.isSelected)
        XCTAssertTrue(eventually(timeout: 5) { row.label == "Favourite composers" }, row.label)
        snap(app, "02x-library-row-favourites-filter")
        favourites.tap()
        XCTAssertFalse(favourites.isSelected)

        let unheard = app.buttons["filter-unheard"]
        bring(unheard) { strip.swipeLeft() }
        unheard.tap()
        XCTAssertTrue(unheard.isSelected)
        XCTAssertTrue(eventually(timeout: 5) { row.label == "Composers, never heard" }, row.label)
        snap(app, "02x-library-row-never-heard-filter")
        app.buttons["filter-back"].tap()
        closeLibraryEdit(app, edited: "library-composers")

        openComposerList(app, toward: .top)
        let summary = app.staticTexts["list-summary"]
        XCTAssertTrue(summary.waitUntilExists(timeout: 10))
        XCTAssertTrue(summary.label.contains("filtered by never heard"), summary.label)
        snap(app, "02zc-composers-never-heard")
        app.links["reset filters"].tap()
        let marked = composer(app, starred)
        XCTAssertTrue(waitUntilStill(marked, timeout: 10))
        marked.press(forDuration: 1.2)
        XCTAssertEqual(menuFavourite(app).label, "Unfavourite")
        menuFavourite(app).tap()
        XCTAssertTrue(eventually(timeout: 5) { !app.buttons["favourite-action"].exists }, "The menu stays open")
    }

    /// The Page line of a row sets the form that its title opens. A form change in Filters lasts for the visit.
    @MainActor
    func testLibraryRowSetsTheFormOfItsPage() throws {
        let app = try launchAndConnect(openComposers: false)
        let edit = app.buttons["library-edit"]
        XCTAssertTrue(edit.waitUntilExists(timeout: 10))
        edit.tap()
        XCTAssertTrue(waitUntilStill(app.buttons["edit-done"], timeout: 10))
        app.buttons["library-row-composers"].tap()
        let page = app.buttons["edit-field-page"]
        XCTAssertTrue(page.waitUntilExists(timeout: 5), "The row settings show no Page line")
        bring(page) { app.otherElements["edit-sheet"].swipeUp() }
        XCTAssertTrue(page.label.contains("Rich list"), page.label)
        page.tap()
        XCTAssertTrue(app.buttons["edit-choice-grid"].waitUntilExists(timeout: 5))
        app.buttons["edit-choice-grid"].tap()
        XCTAssertTrue(page.waitUntilExists(timeout: 5))
        XCTAssertTrue(page.label.contains("Grid"), page.label)
        snap(app, "02zm-library-row-page")
        closeLibraryEdit(app, edited: "library-composers")
        // The heading loses its hit point in only some closings, so this walk closes the sheet four more times. The
        // last round ends on the grid again.
        for form in ["rich", "grid", "rich", "grid"] {
            edit.tap()
            XCTAssertTrue(waitUntilStill(app.buttons["edit-done"], timeout: 10))
            app.buttons["library-row-composers"].tap()
            XCTAssertTrue(page.waitUntilExists(timeout: 5), "The row settings show no Page line")
            bring(page) { app.otherElements["edit-sheet"].swipeUp() }
            page.tap()
            let choice = app.buttons["edit-choice-\(form)"]
            XCTAssertTrue(choice.waitUntilExists(timeout: 5))
            choice.tap()
            XCTAssertTrue(page.waitUntilExists(timeout: 5))
            closeLibraryEdit(app, edited: "library-composers")
        }

        let faces = app.buttons.matching(identifier: "composer")
        openComposerList(app, toward: .top)
        XCTAssertTrue(app.textFields["list-find"].waitUntilExists(timeout: 10))
        XCTAssertGreaterThanOrEqual(faces.count, 3)
        XCTAssertEqual(faces.element(boundBy: 0).frame.minY, faces.element(boundBy: 2).frame.minY, accuracy: 1)
        snap(app, "02zn-composers-grid-from-row")
        app.buttons["search-filters"].tap()
        app.buttons["list-setting-form"].tap()
        app.buttons["Compact list"].tap()
        app.buttons["list-filter-done"].tap()
        back(app)
        openComposerList(app)
        XCTAssertTrue(app.textFields["list-find"].waitUntilExists(timeout: 10))
        app.buttons["search-filters"].tap()
        app.buttons["list-setting-form"].tap()
        XCTAssertTrue(app.buttons["Grid"].isSelected, "The next visit kept the form of the last visit")
    }

    /// Each row title of the default tab opens the page of its kind in the row's settings. A change on the page
    /// lasts for the visit: Back finds the row as it was, and the next entry starts from the row again.
    @MainActor
    func testEveryRowTitleOpensItsPageAndBackKeepsTheRow() throws {
        try scrobble("Nocturne No. 4 in F major, Op. 15 No. 1", minutesAgo: 30)
        let app = try launchAndConnect(openComposers: false)
        let summary = app.staticTexts["list-summary"]
        // The row's sort, then another sort of the page that the visit picks.
        let entries: [(row: String, summary: String, sort: String, sorted: String, snap: String?)] = [
            // The fixture row shows every composer, so its Today is the whole page and the page names no section.
            (
                "library-composers", "Composers; sorted by name", "Last heard", "sorted by last heard",
                "02zc-composers-from-random-row"
            ),
            ("library-added", "Albums; sorted by date added", "A to Z", "sorted by title", nil),
            ("library-heard", "Recordings; sorted by last heard", "A to Z", "sorted by work", nil),
        ]
        for entry in entries {
            let row = reveal(app.buttons[entry.row], in: app)
            XCTAssertTrue(row.exists && row.isHittable, "No row \(entry.row): \(visibleTexts(app))")
            let title = row.label
            row.tap()
            XCTAssertTrue(summary.waitUntilExists(timeout: 10), "\(entry.row) opens no list page")
            XCTAssertTrue(summary.label.contains(entry.summary), "\(entry.row): \(summary.label)")
            XCTAssertFalse(summary.label.contains(entry.sorted), "\(entry.row): \(summary.label)")
            if let name = entry.snap { snap(app, name) }
            app.buttons["search-filters"].tap()
            app.buttons["list-setting-sort"].tap()
            app.buttons[entry.sort].tap()
            app.buttons["list-filter-done"].tap()
            XCTAssertTrue(summary.label.contains(entry.sorted), "\(entry.row): \(summary.label)")
            back(app)
            XCTAssertTrue(summary.waitUntilGone(timeout: 10))
            let again = reveal(app.buttons[entry.row], in: app)
            XCTAssertTrue(again.exists && again.isHittable)
            XCTAssertEqual(again.label, title, "The visit changed the row title")
            again.tap()
            XCTAssertTrue(summary.waitUntilExists(timeout: 10))
            XCTAssertTrue(summary.label.contains(entry.summary), "\(entry.row): \(summary.label)")
            XCTAssertFalse(summary.label.contains(entry.sorted), "The next visit kept the sort: \(summary.label)")
            back(app)
            XCTAssertTrue(app.buttons["library-edit"].waitUntilExists(timeout: 10))
        }
    }

    /// With a long tab and a large text size, the tab scrolls its last row above the edit sheet, and the sheet
    /// scrolls its last line above the home indicator, where a tap edits it and a swipe deletes it.
    @MainActor
    func testLibraryEditReachesTheLastRow() throws {
        // The home indicator area of an iPhone without a Home button.
        let homeIndicator: CGFloat = 34
        let app = try launchAndConnect(
            openComposers: false,
            arguments: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"])
        let edit = app.buttons["library-edit"]
        XCTAssertTrue(edit.waitUntilExists(timeout: 10))
        edit.tap()
        let sheet = app.otherElements["edit-sheet"]
        XCTAssertTrue(waitUntilStill(sheet, timeout: 10), "The edit sheet does not show")
        // Two more rows make the tab and the sheet longer. Each new row opens its settings.
        for _ in 0..<2 {
            app.buttons["edit-add"].tap()
            XCTAssertTrue(app.buttons["edit-kind-composers"].waitUntilExists(timeout: 5))
            app.buttons["edit-kind-composers"].tap()
            XCTAssertTrue(app.buttons["edit-back"].waitUntilExists(timeout: 5))
            app.buttons["edit-back"].tap()
            XCTAssertTrue(app.buttons["edit-add"].waitUntilExists(timeout: 5))
        }

        // The tab scrolls to its end, and its last row ends above the sheet.
        let tabRows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "library-row-"))
        func tabBottom() -> CGFloat { tabRows.allElementsBoundByIndex.map(\.frame.maxY).max() ?? 0 }
        let top = app.navigationBars["Library"].frame.maxY
        var bottom = tabBottom()
        var moves: [CGFloat] = [bottom]
        var still = 0
        for _ in 0..<16 where still < 2 {
            let origin = app.coordinate(withNormalizedOffset: .zero)
            // Only a narrow strip of the tab shows above the sheet at this size, so the drag ends over the bar.
            let from = origin.withOffset(CGVector(dx: app.frame.midX, dy: (top + sheet.frame.minY) / 2))
            from.press(forDuration: 0.05, thenDragTo: origin.withOffset(CGVector(dx: app.frame.midX, dy: 20)))
            let now = tabBottom()
            still = abs(now - bottom) < 1 ? still + 1 : 0
            bottom = now
            moves.append(now)
        }
        XCTAssertLessThanOrEqual(
            tabBottom(), sheet.frame.minY + 1,
            "The last row of the tab stays under the sheet at \(sheet.frame); row bottoms by drag \(moves)")
        snap(app, "02y-library-edit-tab-end")

        // The sheet scrolls to its last line. A drag that starts on a line scrolls the sheet.
        let count = sheetCount(app, "edit").label
        let total = Int(count.prefix(while: \.isNumber)) ?? 0
        XCTAssertGreaterThanOrEqual(total, 8, count)
        let lines = app.buttons.matching(identifier: "edit-line")
        let floor = app.frame.maxY - homeIndicator
        // The system list draws only the lines near the screen, so the last line is the lowest one once the sheet
        // stops scrolling.
        func lowest() -> XCUIElement? {
            lines.allElementsBoundByIndex.filter(\.exists).max { $0.frame.maxY < $1.frame.maxY }
        }
        func scrollToLast() -> XCUIElement {
            var before: CGFloat?
            for _ in 0..<12 {
                let now = lowest()?.frame.maxY
                if let now, now <= floor, now == before { break }
                before = now
                let from = sheet.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.85))
                from.press(
                    forDuration: 0.05, thenDragTo: sheet.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.3)))
            }
            return lowest() ?? lines.firstMatch
        }
        var last = scrollToLast()
        XCTAssertTrue(last.exists, "The sheet shows no last line")
        XCTAssertLessThanOrEqual(last.frame.maxY, floor, "The last line stays under the home indicator")
        XCTAssertTrue(last.isHittable, "The last line is covered")
        snap(app, "02z-library-edit-sheet-end")

        // A tap on the last line opens its settings. A row that the tab shows is above the sheet.
        let shown = !last.label.contains("Nothing to show yet")
        last.tap()
        XCTAssertTrue(app.buttons["edit-back"].waitUntilExists(timeout: 5), "The last line opens no settings")
        if shown {
            let selected = tabRows.matching(NSPredicate(format: "selected == true")).firstMatch
            XCTAssertTrue(waitUntilStill(selected, timeout: 5), "The tab shows no selected row")
            XCTAssertLessThan(selected.frame.minY, sheet.frame.minY, "The selected row is under the sheet")
        }
        app.buttons["edit-back"].tap()

        // A swipe to the left on the last line shows Delete, and Delete removes the row.
        XCTAssertTrue(app.buttons["edit-add"].waitUntilExists(timeout: 5))
        last = scrollToLast()
        XCTAssertLessThanOrEqual(last.frame.maxY, floor, "Back left the last line under the home indicator")
        let delete = app.buttons["Delete"].firstMatch
        swipeLeft(last, until: delete, "A swipe on the last line shows no Delete")
        delete.tap()
        let removed = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label BEGINSWITH %@", "\(total - 1)"), object: sheetCount(app, "edit")
        )
        XCTAssertEqual(XCTWaiter.wait(for: [removed], timeout: 5), .completed, "Delete left the last line")
    }

    @MainActor
    func testThreeTabs() throws {
        let app = try launchAndConnect(openComposers: false)
        for name in ["Library", "Chronology", "Search"] {
            XCTAssertTrue(tab(app, name).exists, "No tab \(name)")
        }
        expectDimmedWay(app)
        snap(app, "02za-way-root-light")

        openTab(app, "Chronology")
        expectBackArrow(app, to: "Library")
        snap(app, "02f-chronology")

        openTab(app, "Search")
        expectBackArrow(app, to: "Chronology")
        snap(app, "02g-search")

        XCTAssertFalse(tab(app, "Settings").exists)
        app.buttons["place-back"].tap()
        XCTAssertTrue(app.navigationBars["Chronology"].waitUntilExists(timeout: 10))
        expectBackArrow(app, to: "Library")

        // Library reached from another tab shows the arrow too.
        openTab(app, "Library")
        expectBackArrow(app, to: "Chronology")
        snap(app, "02l-library-back-arrow")
    }

    @MainActor
    func testTabOpenedFromAPageGoesBackToThatPage() throws {
        let app = try launchAndConnect()
        composer(app, "Frédéric Chopin").tap()
        XCTAssertTrue(app.navigationBars["Frédéric Chopin"].waitUntilExists(timeout: 10))
        openTab(app, "Search")
        expectBackArrow(app, to: "Chopin")
        snap(app, "02i-back-arrow-to-page")
        app.buttons["place-back"].tap()
        XCTAssertTrue(app.navigationBars["Frédéric Chopin"].waitUntilExists(timeout: 10))
        openTab(app, "Search")
        expectBackArrow(app, to: "Chopin")
        // Search focuses its field on arrival, and a drag that starts while the keyboard rises can be lost.
        swipeBack(app, to: "Frédéric Chopin")
        XCTAssertTrue(app.navigationBars.buttons["BackButton"].exists)
    }

    /// Back leaves a work, and Forward opens it again, also after a visit to another tab. Another page ends that.
    @MainActor
    func testForwardOpensThePageThatBackLeft() throws {
        let app = try launchAndConnect()
        let forward = app.buttons["page-forward"].firstMatch
        composer(app, "Felix Mendelssohn").tap()
        XCTAssertTrue(app.navigationBars["Felix Mendelssohn"].waitUntilExists(timeout: 10))
        let work = app.buttons.matching(identifier: "work").firstMatch
        XCTAssertTrue(work.waitUntilExists(timeout: 10))
        work.tap()
        XCTAssertTrue(app.buttons["work-composer"].waitUntilExists(timeout: 10))
        let title = app.navigationBars.firstMatch.identifier
        expectDimmedForward(app)
        snap(app, "02zb-way-pushed-dimmed")

        back(app)
        XCTAssertTrue(app.navigationBars["Felix Mendelssohn"].waitUntilExists(timeout: 10))
        expectForward(app, to: title, "Back shows no Forward to the work")
        let systemBack = app.navigationBars.buttons["BackButton"].firstMatch
        XCTAssertTrue(systemBack.exists, "Forward replaced the back button")
        XCTAssertGreaterThanOrEqual(forward.frame.minX, systemBack.frame.maxX, "Forward does not stand after Back")
        snap(app, "02zu-forward-beside-back")

        // The tap on the current tab leaves the composer and the list. Forward brings all three pages in their order.
        tab(app, "Library").tap()
        XCTAssertTrue(app.buttons["library-composers"].waitUntilExists(timeout: 10))
        expectForward(app, to: "Composers", "The first page shows no Forward")
        XCTAssertTrue(app.buttons["no-back"].exists, "No Back holds the place before Forward")
        XCTAssertFalse(app.buttons["no-back"].isEnabled, "Back works on the first page")
        snap(app, "02zv-forward-on-the-first-page")
        openTab(app, "Search")
        openTab(app, "Library")
        expectForward(app, to: "Composers", "The other tab ended Forward")
        expectBackArrow(app, to: "Search")
        snap(app, "02zw-forward-after-another-tab")
        forward.tap()
        expectForward(app, to: "Felix Mendelssohn", "Forward did not open the list")
        forward.tap()
        expectForward(app, to: title, "Forward did not open the composer")
        forward.tap()
        XCTAssertTrue(app.buttons["work-composer"].waitUntilExists(timeout: 10), "Forward did not open the work")
        XCTAssertEqual(app.navigationBars.firstMatch.identifier, title)
        expectDimmedForward(app)

        back(app)
        expectForward(app, to: title, "The second Back shows no Forward")
        back(app)
        expectForward(app, to: "Felix Mendelssohn", "Back to the list shows no Forward")
        composer(app, "Frédéric Chopin").tap()
        XCTAssertTrue(app.navigationBars["Frédéric Chopin"].waitUntilExists(timeout: 10))
        expectDimmedForward(app)
        back(app)
        expectForward(app, to: "Frédéric Chopin", "Forward kept the pages from before the other page")

        let dark = try launchAndConnect(openComposers: false, arguments: ["-darkRoom"])
        expectDimmedWay(dark)
        snap(dark, "02zc-way-root-dark")
    }

    /// The ways back that the system draws, a swipe and a hold on Back, keep the pages for Forward in their order. Each
    /// page that Forward opens is a new visit: the find text, the tab and the scroll of the last one are gone.
    @MainActor
    func testForwardAfterASwipeAndAJumpOpensFreshPages() throws {
        let app = try launchAndConnect()
        let name = "Felix Mendelssohn"
        let forward = app.buttons["page-forward"].firstMatch
        let find = app.textFields["list-find"]
        XCTAssertTrue(find.waitUntilExists(timeout: 10))
        find.tap()
        find.typeText("mendelssohn\n")
        XCTAssertTrue(composer(app, "Frédéric Chopin").waitUntilGone(timeout: 5), "Find kept Chopin")
        composer(app, name).tap()
        XCTAssertTrue(app.navigationBars[name].waitUntilExists(timeout: 10))
        // The picture sets the place of the name below it.
        XCTAssertTrue(app.descendants(matching: .any)["composer-picture"].waitUntilExists(timeout: 30))
        let heading = app.buttons["favourite-composer"]
        XCTAssertTrue(waitUntilStill(heading))
        let top = heading.frame.minY
        expectDimmedForward(app)
        let systemBack = app.navigationBars.buttons["BackButton"].firstMatch
        XCTAssertTrue(systemBack.exists)
        let description = app.staticTexts["composer-description"]
        XCTAssertTrue(description.exists)
        for button in [systemBack, forward] {
            XCTAssertFalse(button.frame.intersects(heading.frame), "A glass disc covers the name")
            XCTAssertFalse(button.frame.intersects(description.frame), "A glass disc covers the description")
        }
        snap(app, "02zd-way-person-picture")
        let work = app.buttons.matching(identifier: "work").firstMatch
        XCTAssertTrue(work.waitUntilExists(timeout: 10))
        work.tap()
        XCTAssertTrue(app.buttons["work-composer"].waitUntilExists(timeout: 10))
        let title = app.navigationBars.firstMatch.identifier

        // The second swipe starts on a page that has Forward beside Back.
        swipeBack(app, to: name)
        expectForward(app, to: title, "The swipe shows no Forward to the work")
        swipeBack(app, to: "Composers")
        expectForward(app, to: name, "The second swipe shows no Forward to the composer")
        forward.tap()
        XCTAssertTrue(app.navigationBars[name].waitUntilExists(timeout: 10), "Forward did not open the composer")
        expectForward(app, to: title, "Forward lost the work after the swipes")
        forward.tap()
        XCTAssertTrue(app.navigationBars[title].waitUntilExists(timeout: 10), "Forward did not open the work")
        expectDimmedForward(app)

        // The menu of Back jumps over the composer.
        jumpWithBackMenu(app)
        XCTAssertTrue(
            app.navigationBars["Composers"].waitUntilExists(timeout: 10),
            "The jump did not reach the list, but \(app.navigationBars.firstMatch.identifier)")
        XCTAssertEqual(find.value as? String, "mendelssohn", "Back lost the visit of the list")
        expectForward(app, to: name, "The jump shows no Forward to the composer")
        forward.tap()
        XCTAssertTrue(app.navigationBars[name].waitUntilExists(timeout: 10), "Forward jumped over the composer")
        expectForward(app, to: title, "Forward lost the work after the jump")

        // Another tab and a scroll change this visit of the composer.
        let tabs = app.descendants(matching: .any)["composer-tabs"].firstMatch
        XCTAssertTrue(tabs.waitUntilExists(timeout: 10))
        tabs.buttons["About"].tap()
        XCTAssertTrue(reveal(app.descendants(matching: .any)["credit-picture"].firstMatch, in: app).exists)
        XCTAssertFalse(heading.exists && abs(heading.frame.minY - top) < 1, "The page did not scroll")
        back(app)
        XCTAssertTrue(app.navigationBars["Composers"].waitUntilExists(timeout: 10))
        expectForward(app, to: name, "Back shows no Forward to the composer")
        forward.tap()
        XCTAssertTrue(app.navigationBars[name].waitUntilExists(timeout: 10))
        XCTAssertTrue(
            eventually(timeout: 10) { heading.exists && abs(heading.frame.minY - top) < 1 },
            "Forward did not open the composer at its top")
        XCTAssertTrue(tabs.buttons["Works"].isSelected, "Forward kept the tab of the last visit")
        snap(app, "02zx-forward-opens-a-fresh-page")

        // The tab tap leaves the list with its find text.
        tab(app, "Library").tap()
        XCTAssertTrue(app.buttons["library-composers"].waitUntilExists(timeout: 10))
        expectForward(app, to: "Composers", "The first page shows no Forward")
        forward.tap()
        XCTAssertTrue(find.waitUntilExists(timeout: 10), "Forward did not open the list")
        expectForward(app, to: name, "Forward lost the composer")
        XCTAssertNotEqual(find.value as? String, "mendelssohn", "Forward kept the find text of the last visit")
        XCTAssertTrue(composer(app, "Frédéric Chopin").waitUntilExists(timeout: 10), "Forward kept the filtered list")
    }

    /// Holds Back, slides to the second page of its menu and lifts there, which skips the previous page.
    /// The menu opens over Back, with the previous page under the finger. A lift in place picks that page, so it lands
    /// where a plain tap lands. The button of the next page then has the label that a menu item would have.
    @MainActor
    private func jumpWithBackMenu(_ app: XCUIApplication) {
        let back = app.navigationBars.buttons["BackButton"].firstMatch
        XCTAssertTrue(waitUntilStill(back), "Back kept moving")
        // iOS starts a bar menu at the top of its button: 10 points of margin, then rows of 42 points.
        let secondRow = back.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 66, dy: 10 + 42 * 1.5))
        back.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 1.2, thenDragTo: secondRow, withVelocity: .slow, thenHoldForDuration: 1)
    }

    /// Waits until the forward button stands still and reads the title of the page that it opens.
    @MainActor
    private func expectForward(_ app: XCUIApplication, to name: String, _ message: String) {
        let forward = app.buttons["page-forward"].firstMatch
        XCTAssertTrue(
            eventually(timeout: 10) { forward.exists && forward.isEnabled && forward.label == "Forward, \(name)" },
            message)
        XCTAssertTrue(waitUntilStill(forward), message)
    }

    @MainActor
    private func expectDimmedForward(_ app: XCUIApplication) {
        let forward = app.buttons["page-forward"].firstMatch
        XCTAssertTrue(eventually(timeout: 10) { forward.exists && !forward.isEnabled && forward.label == "Forward" })
        XCTAssertTrue(waitUntilStill(forward))
    }

    @MainActor
    private func expectDimmedWay(_ app: XCUIApplication) {
        let back = app.buttons["no-back"]
        XCTAssertTrue(eventually(timeout: 10) { back.exists && !back.isEnabled && back.label == "Back" })
        XCTAssertTrue(waitUntilStill(back))
        expectDimmedForward(app)
    }

    @MainActor
    func testSecondTabTapReturnsToRoot() throws {
        let app = try launchAndConnect()
        composer(app, "Felix Mendelssohn").tap()
        XCTAssertTrue(app.navigationBars["Felix Mendelssohn"].waitUntilExists(timeout: 10))
        openTab(app, "Search")
        openTab(app, "Library")
        XCTAssertTrue(app.navigationBars["Felix Mendelssohn"].waitUntilExists(timeout: 10))
        tab(app, "Library").tap()
        XCTAssertTrue(app.buttons["library-composers"].waitUntilExists(timeout: 10))
        snap(app, "02n-tab-root")
    }

    /// A swipe from the left edge of a root with an arrow does what the arrow does.
    @MainActor
    func testEdgeSwipeGoesBack() throws {
        let app = try launchAndConnect(openComposers: false, arguments: [backSlideArgument])
        openTab(app, "Chronology")
        expectBackArrow(app, to: "Library")
        let summary = swipeBackBetweenTabs(app)
        XCTAssertTrue(
            summary.hasPrefix("slide") || summary.hasPrefix("replace"), "The full swipe did not go back: \(summary)")
        expectDimmedWay(app)
        XCTAssertTrue(tab(app, "Library").isSelected)
        XCTAssertTrue(app.buttons["library-composers"].exists)
    }

    @MainActor
    func testRepeatedEdgeBackFromRows() throws {
        let app = try launchAndConnect()
        for _ in 0..<3 {
            let row = composer(app, "Felix Mendelssohn")
            XCTAssertTrue(row.waitUntilExists(timeout: 10))
            row.tap()
            XCTAssertTrue(app.navigationBars["Felix Mendelssohn"].waitUntilExists(timeout: 10))
            let work = app.buttons.matching(identifier: "work").firstMatch
            XCTAssertTrue(work.waitUntilExists(timeout: 10))
            let y = work.frame.midY / app.frame.height
            let left = app.navigationBars["Felix Mendelssohn"]
            // Only a drag that left the page as it was is made again. One that opened the row must fail.
            drag(until: !left.exists) { swipeFromLeftEdge(app, y: y) }
            XCTAssertFalse(app.buttons["play-work"].exists, "The edge drag opened the work row")
            XCTAssertTrue(app.navigationBars["Composers"].waitUntilExists(timeout: 10), "The edge drag did not go back")
            openTab(app, "Search")
            // Search focuses its field on arrival, and a drag that starts while the keyboard rises can be lost.
            swipeBack(app, to: "Composers")
            XCTAssertTrue(composer(app, "Felix Mendelssohn").waitUntilExists(timeout: 10))
        }
    }

    /// Back through the stack of a tab and on from its root: the last swipe slides the page away and shows the page
    /// that the listener left in the previous tab. The arrow slides it too. The landing checks above cannot tell a
    /// slide from a plain tab change, so the walk-only probe reports how the page moved.
    @MainActor
    func testSwipeThroughTheStackSlidesToThePreviousTab() throws {
        let app = try launchAndConnect(arguments: [backSlideArgument])
        composer(app, "Felix Mendelssohn").tap()
        XCTAssertTrue(app.navigationBars["Felix Mendelssohn"].waitUntilExists(timeout: 10))
        openTab(app, "Search")
        let field = app.textFields["search-field"]
        XCTAssertTrue(field.waitUntilExists(timeout: 10))
        field.tap()
        field.typeText("chopin\n")
        XCTAssertTrue(app.keyboards.firstMatch.waitUntilGone(timeout: 5), "Search keeps the keyboard up")
        let person = app.buttons.matching(identifier: "search-person").firstMatch
        XCTAssertTrue(person.waitUntilExists(timeout: 10))
        reveal(person, in: app).tap()
        XCTAssertTrue(app.navigationBars["Frédéric Chopin"].waitUntilExists(timeout: 10))
        // The system pop inside Search, then the swipe on from its root.
        var popped = false
        for _ in 0..<3 where !popped {
            swipeFromLeftEdge(app)
            popped = field.waitUntilExists(timeout: 4)
        }
        XCTAssertTrue(popped, "Three edge swipes did not leave the Chopin page")
        let swipe = backSlideNumber(app)
        // A slow drag gives the probe multiple finger positions before the settling animation begins.
        swipeFromLeftEdge(app, velocity: .slow, hold: 0.5)
        XCTAssertTrue(app.navigationBars["Felix Mendelssohn"].waitUntilExists(timeout: 10))
        XCTAssertTrue(tab(app, "Library").isSelected)
        expectSlide(app, after: swipe, following: true)
        snap(app, "02zd-swipe-through-the-stack")

        openTab(app, "Chronology")
        expectBackArrow(app, to: "Mendelssohn")
        let arrow = backSlideNumber(app)
        app.buttons["place-back"].tap()
        XCTAssertTrue(app.navigationBars["Felix Mendelssohn"].waitUntilExists(timeout: 10))
        expectSlide(app, after: arrow, following: false)
    }

    @MainActor
    func testWorkComposerLinkKeepsEachPageInTheStack() throws {
        let app = try launchAndConnect()
        composer(app, "Felix Mendelssohn").tap()
        let bar = app.navigationBars["Felix Mendelssohn"]
        XCTAssertTrue(bar.waitUntilExists(timeout: 10))
        XCTAssertFalse(bar.staticTexts["Felix Mendelssohn"].exists, "The bar shows the page title")
        let work = app.buttons.matching(identifier: "work").firstMatch
        XCTAssertTrue(work.waitUntilExists(timeout: 10))
        work.tap()
        let systemBack = app.navigationBars.buttons["BackButton"].firstMatch
        XCTAssertTrue(waitUntilStill(systemBack, timeout: 10))
        snap(app, "02j-back-names-page")
        XCTAssertTrue(systemBack.label.contains("Mendelssohn"), "The back button reads \"\(systemBack.label)\"")
        let title = app.navigationBars.firstMatch.identifier
        app.buttons["work-composer"].tap()
        XCTAssertTrue(app.navigationBars["Felix Mendelssohn"].waitUntilExists(timeout: 10))
        app.buttons.matching(identifier: "work").firstMatch.tap()
        XCTAssertTrue(app.navigationBars[title].waitUntilExists(timeout: 10))
        back(app)
        XCTAssertTrue(app.navigationBars["Felix Mendelssohn"].waitUntilExists(timeout: 10))
        back(app)
        XCTAssertTrue(app.navigationBars[title].waitUntilExists(timeout: 10))
        snap(app, "02m-work-composer-back")
    }

    /// The tip comes on the third page of the tab and moves no row.
    @MainActor
    func testBackTip() throws {
        let app = try launchAndConnect(arguments: ["-showTips"])
        XCTAssertFalse(bubble(app, "back").waitUntilExists(timeout: 2), "Back shows on the second page")
        composer(app, "Felix Mendelssohn").tap()
        let row = app.buttons["composer-chronology"]
        XCTAssertTrue(row.waitUntilExists(timeout: 10))
        let before = row.frame
        XCTAssertFalse(bubble(app, "back").exists, "The tip opened before the row could be measured")
        try expectBackTipPlace(app)
        XCTAssertEqual(row.frame, before, "The bubble moved the row")
        snap(app, "02k-back-tip")
        let systemBack = app.navigationBars.buttons["BackButton"].firstMatch
        systemBack.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(bubble(app, "back").waitUntilGone(timeout: 10))
        XCTAssertTrue(app.navigationBars["Felix Mendelssohn"].exists, "The tap on Back left the page")
        XCTAssertEqual(row.frame, before)

        // Library lies behind the list, so only the menu of Back reaches it in one step.
        jumpWithBackMenu(app)
        XCTAssertTrue(
            app.buttons["library-composers"].waitUntilExists(timeout: 10),
            "The hold on Back did not reach Library, but \(app.navigationBars.firstMatch.identifier)")
        let forward = app.buttons["page-forward"].firstMatch
        expectForward(app, to: "Composers", "The jump shows no Forward to the list")
        forward.tap()
        expectForward(app, to: "Felix Mendelssohn", "The jump lost Forward to the composer")
        forward.tap()
        try expectBackTipPlace(app)
        closeTip(app, "back")

        reveal(app.buttons.matching(identifier: "work").firstMatch, in: app).tap()
        try expectBackTipPlace(app)
        let title = app.navigationBars.firstMatch.identifier
        closeTip(app, "back")
        swipeBack(app, to: "Felix Mendelssohn")
        try expectBackTipPlace(app)
        XCTAssertTrue(forward.exists)
        snap(app, "02k-back-tip-forward")
        forward.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(bubble(app, "back").waitUntilGone(timeout: 10))
        XCTAssertTrue(app.navigationBars["Felix Mendelssohn"].exists, "The tap on Forward left the page")
        expectForward(app, to: title, "The tip lost Forward to the work")
        forward.tap()
        XCTAssertTrue(app.navigationBars[title].waitUntilExists(timeout: 10))
        try expectBackTipPlace(app)

        tab(app, "Chronology").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(bubble(app, "back").waitUntilGone(timeout: 10))
        XCTAssertTrue(app.navigationBars[title].exists, "The tap on the tab left the page")
        openTab(app, "Chronology")
        XCTAssertTrue(eventually(timeout: 10) { tab(app, "Chronology").isSelected })
        XCTAssertFalse(bubble(app, "back").exists)
    }

    @MainActor
    func testBackTipAtLargestText() throws {
        let app = try launchAndConnect(
            openComposers: false,
            arguments: ["-showTips", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        openComposerList(app)
        XCTAssertTrue(app.navigationBars["Composers"].waitUntilExists(timeout: 10))
        reveal(composer(app, "Felix Mendelssohn"), in: app).tap()
        try expectBackTipPlace(app)
        XCTAssertTrue(app.frame.contains(app.buttons["tip-close"].frame))
        snap(app, "02k-back-tip-largest")
        closeTip(app, "back")
    }

    @MainActor
    func testBackTipWithTimelineOnTheLeft() throws {
        let app = try launchAndConnect()
        _ = pausedPlayerInLibrary(app)
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 10) || app.state == .runningBackgroundSuspended)
        app.terminate()
        app.launchArguments = ["-hideTips", "-showTips", "-\(timelineSideKey)", "left"] + Self.settledLookups
        app.launch()
        waitForLibrary(app, openComposers: true, timeout: 90)
        let line = timeline(app)
        XCTAssertTrue(line.waitUntilExists(timeout: 10))
        XCTAssertLessThan(line.frame.midX, app.frame.midX)
        composer(app, "Felix Mendelssohn").tap()
        try expectBackTipPlace(app)
        snap(app, "02k-back-tip-left")
        let cover = app.buttons["mini-player-cover"]
        cover.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(bubble(app, "back").waitUntilGone(timeout: 10))
        XCTAssertFalse(app.buttons["player-handle"].exists, "The tap on the cover opened the player")
        openPlayer(app)
        XCTAssertFalse(bubble(app, "back").exists)
    }

    @MainActor
    private func expectBackTipPlace(_ app: XCUIApplication) throws {
        let tip = bubble(app, "back")
        XCTAssertTrue(tip.waitUntilExists(timeout: 10))
        XCTAssertTrue(tip.label.contains("Hold Back to Go Further"))
        XCTAssertTrue(tip.label.contains("Touch and hold the back button to jump to any page behind this one."))
        let close = app.buttons["tip-close"]
        XCTAssertTrue(waitUntilStill(close))
        XCTAssertTrue(app.frame.contains(close.frame), "The close button leaves the screen")
        XCTAssertTrue(close.isHittable, "The close button cannot be tapped")
        let back = app.navigationBars.buttons["BackButton"].firstMatch
        XCTAssertTrue(back.exists)
        let source = NSCoder.cgRect(for: try XCTUnwrap(tip.value as? String))
        XCTAssertTrue(
            back.frame.contains(CGPoint(x: source.midX, y: source.midY)),
            "Back is at \(back.frame), source at \(source)")
        let words = app.scrollViews["tip-words"]
        let content = (words.exists ? words.frame : tip.frame).union(close.frame)
        XCTAssertGreaterThanOrEqual(content.minY, back.frame.maxY, "The tip covers Back")
        let forward = app.buttons["page-forward"].firstMatch
        if forward.exists {
            XCTAssertGreaterThanOrEqual(content.minY, forward.frame.maxY, "The tip covers Forward")
        }
    }

    /// The tip keeps its rule: it shows once, and a later page does not show it again.
    @MainActor
    func testBackTipShowsOnce() throws {
        let app = try launchAndConnect(arguments: ["-tipRules"])
        let tip = bubble(app, "back")
        composer(app, "Felix Mendelssohn").tap()
        XCTAssertTrue(tip.waitUntilExists(timeout: 10), "The tip does not show the first time")
        closeTip(app, "back")
        back(app)
        XCTAssertTrue(composer(app, "Frédéric Chopin").waitUntilExists(timeout: 10))
        composer(app, "Frédéric Chopin").tap()
        XCTAssertTrue(app.navigationBars["Frédéric Chopin"].waitUntilExists(timeout: 10))
        XCTAssertFalse(tip.waitUntilExists(timeout: 3), "The tip shows a second time")
        back(app)
        composer(app, "Felix Mendelssohn").tap()
        XCTAssertTrue(app.navigationBars["Felix Mendelssohn"].waitUntilExists(timeout: 10))
        XCTAssertFalse(tip.waitUntilExists(timeout: 3), "The first page shows the tip again")
    }

    /// Starts the connected app again as a listener has it, with only these tips still to come.
    @MainActor
    private func launchWithTips(_ app: XCUIApplication, only wanted: [String], arguments: [String] = []) {
        let shown = Self.tips.filter { !wanted.contains($0) }
        app.terminate()
        app.launchArguments = ["-tips.shown", "(\(shown.joined(separator: ",")))"] + Self.settledLookups + arguments
        app.launch()
    }

    /// Each page shows the tip of its control once, at its first opening.
    @MainActor
    func testTipsOfThePages() throws {
        let app = try launchAndConnect()
        launchWithTips(app, only: ["favourite", "recordings", "lines", "rows", "filters"])

        expectTip(app, "rows", title: "Make the Library Your Own")
        let edit = app.buttons["library-edit"]
        XCTAssertTrue(edit.exists, "The tip took the place of Edit")
        let tipContent = bubble(app, "rows").frame.union(app.buttons["tip-close"].frame)
        XCTAssertFalse(tipContent.intersects(edit.frame), "The tip covers Edit")
        snap(app, "50a-tip-library")
        closeTip(app, "rows")

        openComposerList(app)
        XCTAssertTrue(composer(app, "Felix Mendelssohn").waitUntilExists(timeout: 30))
        composer(app, "Felix Mendelssohn").tap()
        expectTip(app, "favourite", title: "A Fermata for Your Favourites")
        snap(app, "50b-tip-favourite")
        // The page waits: a tap on the list closes the tip and opens nothing.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.8)).tap()
        XCTAssertTrue(bubble(app, "favourite").waitUntilGone(timeout: 10), "A tap outside did not close the tip")
        XCTAssertTrue(app.navigationBars["Felix Mendelssohn"].exists, "The tap that closed the tip opened a page")

        let work = reveal(app.buttons.matching(identifier: "work").firstMatch, in: app)
        work.tap()
        expectTip(app, "recordings", title: "Put Your Recording First")
        let recordingTip = bubble(app, "recordings").frame.union(app.buttons["tip-close"].frame)
        XCTAssertFalse(recordingTip.intersects(app.buttons["play-work"].frame), "The tip covers Play")
        snap(app, "50c-tip-recording")
        closeTip(app, "recordings")

        openTab(app, "Chronology")
        expectTip(app, "lines", title: "Each Line Is a Life")
        let chronologyTip = bubble(app, "lines").frame.union(app.buttons["tip-close"].frame)
        let chart = app.descendants(matching: .any)["chronology-chart"]
        XCTAssertTrue(chart.exists)
        XCTAssertGreaterThanOrEqual(chronologyTip.minY, chart.frame.minY, "The tip covers the heading or Back")
        snap(app, "50d-tip-chronology")
        closeTip(app, "lines")

        openTab(app, "Search")
        expectTip(app, "filters", title: "Find the One You Have in Mind")
        snap(app, "50e-tip-search")
        closeTip(app, "filters")

        // The Library has shown its tip. A new opening shows none.
        openSettings(app)
        back(app)
        XCTAssertTrue(app.buttons["library-settings"].waitUntilExists(timeout: 10))
        XCTAssertFalse(bubble(app, "rows").waitUntilExists(timeout: 4), "The Library shows its tip twice")
    }

    /// The timeline tip comes with the first timeline, on any page. The note tip stands in the player.
    /// Show Tips Again starts over.
    @MainActor
    func testTipsOfTheMusic() throws {
        let app = try launchAndConnect()
        openRecording(app)
        playPaused(app)
        // The server keeps the queue, so the next launch opens the Library with a paused player. A test movement lasts
        // seconds, and a queue that ends would take the timeline away. In the background the app saves the queue.
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 10) || app.state == .runningBackgroundSuspended)
        launchWithTips(app, only: ["timeline", "note"])
        expectTip(app, "timeline", title: "The Music at Your Fingertips")
        XCTAssertLessThan(
            bubble(app, "timeline").frame.maxX, timeline(app).frame.maxX, "The tip does not stand beside the timeline")
        snap(app, "50f-tip-timeline")
        closeTip(app, "timeline")

        openPlayer(app)
        // The player brings the playing row, and with it the button, onto the screen after a quiet spell.
        expectTip(app, "note", title: "Add a Listening Note")
        XCTAssertLessThan(
            app.sliders["position"].frame.maxY, bubble(app, "note").frame.minY, "The tip covers the playback bar")
        snap(app, "50g-tip-note")
        closeTip(app, "note")

        openSettings(app)
        reveal(app.buttons["show-tips-again"], in: app).tap()
        // The timeline is on the screen, so its tip is the first to come again.
        expectTip(app, "timeline", title: "The Music at Your Fingertips")
        closeTip(app, "timeline")
        back(app)
        expectTip(app, "rows", title: "Make the Library Your Own")
        let content = bubble(app, "rows").frame.union(app.buttons["tip-close"].frame)
        let forward = app.buttons["page-forward"].firstMatch
        XCTAssertTrue(forward.exists, "The tip took the place of Forward")
        XCTAssertFalse(content.intersects(forward.frame), "The tip covers Forward")
        for identifier in ["place-back", "no-back", "library-edit"] {
            let button = app.buttons[identifier].firstMatch
            if button.exists {
                XCTAssertFalse(content.intersects(button.frame), "The tip covers \(identifier)")
            }
        }
        snap(app, "50k-tip-library-forward")
        closeTip(app, "rows")
    }

    /// The largest text in the dark: the text of a tip scrolls, and its close button stays in reach.
    @MainActor
    func testTipsAtTheLargestTextInTheDark() throws {
        // The Chronology opens on the overview only while nothing plays.
        try clearFixtureQueue()
        let app = try launchAndConnect()
        launchWithTips(
            app, only: ["rows", "lines"],
            arguments: [
                "-darkRoom", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
            ])
        expectCloseInReach(app, "rows")
        snap(app, "50h-tip-library-largest-dark")
        closeTip(app, "rows")
        openTab(app, "Chronology")
        expectCloseInReach(app, "lines")
        snap(app, "50i-tip-chronology-largest-dark")
        let words = app.scrollViews["tip-words"]
        XCTAssertTrue(words.exists, "The largest tip needs a scroll")
        // UIKit puts a view without a size around the content of a popover. XCTest then sees no visible part of the
        // scroll view and refuses to swipe it, so a finger drags at its place on the screen.
        let low = words.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.8))
        let high = words.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2))
        for _ in 0..<6 where bubble(app, "lines").frame.maxY > words.frame.maxY + 1 {
            low.press(forDuration: 0.05, thenDragTo: high)
        }
        XCTAssertTrue(
            eventually(timeout: 5) { bubble(app, "lines").frame.maxY <= words.frame.maxY + 1 },
            "The last words cannot be reached")
        snap(app, "50j-tip-chronology-largest-dark-end")
        expectCloseInReach(app, "lines")
        closeTip(app, "lines")
    }

    @MainActor
    private func expectCloseInReach(_ app: XCUIApplication, _ id: String) {
        XCTAssertTrue(bubble(app, id).waitUntilExists(timeout: 30), "The tip \(id) does not show")
        let close = app.buttons["tip-close"]
        XCTAssertTrue(waitUntilStill(close), "The tip \(id) kept moving")
        XCTAssertTrue(app.frame.contains(close.frame), "The close button of \(id) leaves the screen")
        let words = app.scrollViews["tip-words"]
        let content = words.exists ? words.frame : bubble(app, id).frame
        let tabBar = app.tabBars["tab-row"]
        XCTAssertTrue(tabBar.exists)
        XCTAssertLessThanOrEqual(
            content.union(close.frame).maxY, tabBar.frame.minY, "The tip covers the bottom controls")
    }

    /// Every tab stays in the bar when the Search keyboard closes on the Search page before the listener leaves it:
    /// through a recent search and through Enter.
    @MainActor
    func testTabsStayAfterTheSearchKeyboard() throws {
        try expectTabsAfterTheSearchKeyboard(playing: false)
    }

    /// The mini player narrows the bar, so the three tabs have less room.
    @MainActor
    func testTabsStayAfterTheSearchKeyboardWhilePlaying() throws {
        try expectTabsAfterTheSearchKeyboard(playing: true)
    }

    /// A composer filter on the Search page, then two taps on Library: the three tabs must stay in the bar.
    @MainActor
    func testSearchTabStaysAfterAFilterAndTwoLibraryTaps() throws {
        let app = try launchAndConnect(openComposers: false)
        openTab(app, "Library")
        openComposerList(app)
        _ = pausedPlayerInLibrary(app)
        openTab(app, "Library")
        let names = ["Library", "Chronology", "Search"]
        XCTAssertTrue(tab(app, "Search").waitUntilExists(timeout: 10))
        let frames = names.map { tab(app, $0).frame }
        openTab(app, "Search")
        let field = app.textFields["search-field"]
        XCTAssertTrue(field.waitUntilExists(timeout: 10))
        field.tap()
        field.typeText("chopin\n")
        XCTAssertTrue(app.keyboards.firstMatch.waitUntilGone(timeout: 5))
        app.buttons["search-filters"].tap()
        let term = app.buttons.matching(identifier: "filter-term").firstMatch
        XCTAssertTrue(term.waitUntilExists(timeout: 10))
        term.tap()
        app.buttons["filter-done"].tap()
        XCTAssertTrue(app.buttons["filter-done"].waitUntilGone(timeout: 5))
        tab(app, "Library").tap()
        tab(app, "Library").tap()
        XCTAssertTrue(app.buttons["library-composers"].waitUntilExists(timeout: 10))
        XCTAssertTrue(
            eventually(timeout: 5) { names.map { tab(app, $0) }.allSatisfy { $0.exists && $0.isHittable } },
            "A tab is gone")
        XCTAssertTrue(
            eventually(timeout: 5) { names.map { tab(app, $0).frame } == frames },
            "The tabs moved: \(names.map { tab(app, $0).frame }) instead of \(frames)")
        snap(app, "02t-search-tab-after-filter-and-two-taps")
    }

    @MainActor
    private func expectTabsAfterTheSearchKeyboard(playing: Bool) throws {
        let app = try launchAndConnect(openComposers: false)
        if playing {
            openTab(app, "Library")
            openComposerList(app)
            _ = pausedPlayerInLibrary(app)
        }
        // A second tap on Library returns to its root, so the page behind the bar is the same at each check.
        func libraryRoot() {
            openTab(app, "Library")
            if !app.buttons["library-composers"].waitUntilExists(timeout: 3) { tab(app, "Library").tap() }
            XCTAssertTrue(app.buttons["library-composers"].waitUntilExists(timeout: 10))
        }
        libraryRoot()
        let names = ["Library", "Chronology", "Search"]
        XCTAssertTrue(tab(app, "Search").waitUntilExists(timeout: 10))
        let frames = names.map { tab(app, $0).frame }
        let bar = app.tabBars["tab-row"]
        let barFrame = bar.frame
        func expectTabs(_ step: String) {
            // Loaded covers tint the glass, so pixel equality does not measure tab visibility or position.
            for name in names {
                let item = tab(app, name)
                XCTAssertTrue(item.waitUntilExists(timeout: 5), "\(step): no tab \(name)")
                XCTAssertEqual(item.label, name, "\(step): tab \(name) lost its label")
                XCTAssertTrue(item.isHittable, "\(step): tab \(name) is not hittable")
            }
            XCTAssertEqual(names.map { tab(app, $0).frame }, frames, "\(step): a tab moved")
            XCTAssertTrue(bar.exists, "\(step): no tab bar")
            XCTAssertEqual(bar.frame, barFrame, "\(step): the tab bar moved")
        }
        let field = app.textFields["search-field"]
        let recent = app.buttons.matching(identifier: "search-recent")

        // Enter closes the keyboard on the Search page.
        openTab(app, "Search")
        XCTAssertTrue(field.waitUntilExists(timeout: 10))
        field.tap()
        field.typeText("chopin\n")
        XCTAssertTrue(app.keyboards.firstMatch.waitUntilGone(timeout: 5))
        libraryRoot()
        expectTabs("Enter, then Library")
        if !playing { snap(app, "02o-tabs-after-enter") }

        // The tab opens Search with the keyboard up; a recent search closes it.
        openTab(app, "Search")
        XCTAssertTrue(recent.firstMatch.waitUntilExists(timeout: 10))
        XCTAssertTrue(app.keyboards.firstMatch.waitUntilExists(timeout: 5), "The Search tab opens no keyboard")
        recent.firstMatch.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitUntilGone(timeout: 5))
        libraryRoot()
        expectTabs("Recent search, then Library")
        if playing { snap(app, "02q-tabs-after-recent-playing") } else { snap(app, "02p-tabs-after-recent") }
    }
}

/// The pages that the lookup fills.
final class BrowseScreens: ScreensTestCase {
    @MainActor
    func testOnThisIPhoneFilter() throws {
        let app = try launchAndConnect(openComposers: false)
        reveal(app.buttons["library-iphone"], in: app)
        XCTAssertTrue(app.staticTexts["library-iphone-hint"].exists)
        snap(app, "19-local-empty-library")
        openLibraryRow(app, "library-iphone")
        XCTAssertTrue(app.staticTexts["list-summary"].label.contains("; on this iPhone"))
        XCTAssertTrue(waitUntilStill(app.staticTexts["list-summary"]), "The page kept moving")
        snap(app, "19-local-recordings")
        openTab(app, "Search")
        app.buttons["search-filters"].tap()
        let strip = app.descendants(matching: .any)["filter-scopes"].firstMatch
        let local = app.buttons["filter-iphone"]
        bring(local) { strip.swipeLeft() }
        XCTAssertTrue(local.isHittable)
        local.tap()
        XCTAssertTrue(local.isSelected)
        XCTAssertTrue(app.buttons.matching(identifier: "filter-or").firstMatch.exists)
        snap(app, "19-local-chip")
        local.tap()
        XCTAssertFalse(local.isSelected)
        XCTAssertFalse(app.buttons.matching(identifier: "filter-or").firstMatch.exists)
    }

    /// The field at the top finds works, people and albums in sections. Back from a result keeps the search; a tab
    /// opens Search empty.
    @MainActor
    func testSearch() throws {
        let app = try launchAndConnect(openComposers: false)
        openTab(app, "Search")
        let field = app.textFields["search-field"]
        XCTAssertTrue(field.waitUntilExists(timeout: 10))
        XCTAssertTrue(app.staticTexts["search-hint"].waitUntilExists(timeout: 10))
        XCTAssertFalse(app.staticTexts["page-heading"].exists, "Search shows a large title")
        let arrow = app.buttons["place-back"]
        XCTAssertTrue(arrow.exists)
        XCTAssertGreaterThanOrEqual(field.frame.minY, arrow.frame.maxY - 1, "The field is not under the back arrow")
        XCTAssertLessThan(field.frame.maxY, app.frame.midY, "The field is not at the top")
        XCTAssertLessThan(field.frame.maxY, app.staticTexts["search-hint"].frame.minY, "The hint is above the field")
        snap(app, "19a-search-empty")

        field.tap()
        field.typeText("chopin")
        let works = app.buttons.matching(identifier: "search-work")
        // The results arrive from a search off the main actor, so the rows of a shorter text can show first.
        let four = expectation(for: NSPredicate(format: "count == 4"), evaluatedWith: works)
        XCTAssertEqual(
            XCTWaiter.wait(for: [four], timeout: 10), .completed,
            "\(works.count) works, not the four Chopin nocturnes")
        XCTAssertTrue(app.buttons.matching(identifier: "search-person").firstMatch.exists)
        XCTAssertTrue(app.buttons.matching(identifier: "search-album").firstMatch.exists)
        field.typeText("\n")
        XCTAssertTrue(app.keyboards.firstMatch.waitUntilGone(timeout: 5), "Search does not close the keyboard")
        let composerRow = app.buttons.matching(identifier: "search-person").firstMatch
        XCTAssertLessThan(composerRow.frame.minY, works.firstMatch.frame.minY, "Works precede composers")
        XCTAssertTrue(
            app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Composers (")).firstMatch.exists)
        XCTAssertFalse(
            app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Composers and performers")).firstMatch
                .exists)
        snap(app, "19b-search-results")
        let fieldTop = field.frame.minY
        app.swipeUp()
        XCTAssertEqual(field.frame.minY, fieldTop, accuracy: 1, "The field scrolls with the results")
        app.swipeDown()

        reveal(works.firstMatch, in: app).tap()
        XCTAssertTrue(app.buttons.matching(identifier: "recording").firstMatch.waitUntilExists(timeout: 10))
        back(app)
        XCTAssertTrue(works.firstMatch.waitUntilExists(timeout: 10), "Back from a result lost the search")
        XCTAssertEqual(field.value as? String, "chopin")

        reveal(app.buttons.matching(identifier: "search-person").firstMatch, in: app).tap()
        XCTAssertTrue(app.navigationBars["Frédéric Chopin"].waitUntilExists(timeout: 10))
        back(app)
        XCTAssertTrue(works.firstMatch.waitUntilExists(timeout: 10))

        field.tap()
        field.typeText("zzz\n")
        XCTAssertTrue(app.staticTexts["search-no-match"].waitUntilExists(timeout: 10))
        XCTAssertTrue(app.keyboards.firstMatch.waitUntilGone(timeout: 5), "Search keeps the keyboard up")
        snap(app, "19c-search-no-match")

        app.buttons["search-clear"].tap()
        field.tap()
        field.typeText("s\n")
        let people = app.buttons.matching(identifier: "search-person")
        XCTAssertTrue(eventually(timeout: 10) { people.count >= 1 })
        XCTAssertTrue(people.element(boundBy: 0).label.contains("Johann Sebastian Bach"))
        XCTAssertLessThan(
            people.element(boundBy: 0).frame.minY, works.firstMatch.frame.minY, "Works precede composers")
        // Performers come last, below the works and albums. The list builds a row only near the screen.
        let performer = reveal(
            people.matching(NSPredicate(format: "label CONTAINS %@", "Sine Wave Chamber Orchestra")).firstMatch,
            in: app)
        XCTAssertTrue(performer.exists, "The performer is not in the results")
        if works.firstMatch.exists {
            XCTAssertLessThan(works.firstMatch.frame.minY, performer.frame.minY, "Performers precede works")
        }

        openTab(app, "Library")
        openTab(app, "Search")
        XCTAssertTrue(
            app.buttons.matching(identifier: "search-recent").firstMatch.waitUntilExists(timeout: 10),
            "A tab kept the old search")
        XCTAssertFalse(app.buttons["search-clear"].exists)
    }

    /// Filters opens the conditions in the half-height sheet frame and closes the keyboard. The count under the
    /// title counts the result rows. A pick clears the narrowing field. The badge counts the conditions; the x in the field clears the text only, the x pill clears
    /// the text and the conditions.
    @MainActor
    func testSearchFilters() throws {
        let app = try launchAndConnect(openComposers: false)
        openTab(app, "Search")
        let field = app.textFields["search-field"]
        XCTAssertTrue(field.waitUntilExists(timeout: 10))
        field.tap()
        field.typeText("chopin")
        let works = app.buttons.matching(identifier: "search-work")
        XCTAssertTrue(works.firstMatch.waitUntilExists(timeout: 10))
        XCTAssertEqual(works.count, 4)
        let people = app.buttons.matching(identifier: "search-person")
        let albums = app.buttons.matching(identifier: "search-album")
        XCTAssertTrue(albums.firstMatch.waitUntilExists(timeout: 10), "No album for Chopin")
        let rows = { works.count + people.count + albums.count }
        let found = rows()

        let filters = app.buttons["search-filters"]
        filters.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitUntilGone(timeout: 5), "Filters keeps the keyboard up")
        let done = app.buttons["filter-done"]
        XCTAssertTrue(waitUntilStill(done, timeout: 10))
        XCTAssertGreaterThan(done.frame.minY, app.frame.height / 3, "The sheet is not at half height")
        // The sheet shows no count until the terms of the library are built.
        let count = sheetCount(app, "filter")
        XCTAssertTrue(count.waitUntilExists(timeout: 10), "The sheet shows no count")
        XCTAssertEqual(count.label, "\(found)\u{00A0}results", "The count is not the number of result rows")
        // The first level has no Back. The kinds reach the scroll inset.
        XCTAssertFalse(app.buttons["filter-back"].exists, "The first level shows Back")
        let kinds = app.descendants(matching: .any)["filter-scopes"]
        let sheet = app.otherElements["filter-sheet"]
        XCTAssertEqual(
            kinds.frame.maxX, sheet.frame.maxX - Layout.frameScrollTrailing, accuracy: 2,
            "The kinds end before the sheet inset")
        expectSheetBar(app, "filter")
        snap(app, "19d-search-filter-sheet")

        // The text found only Chopin, so other composers leave nothing and do not show.
        let terms = app.buttons.matching(identifier: "filter-term")
        XCTAssertTrue(terms.firstMatch.waitUntilExists(timeout: 5))
        XCTAssertEqual(terms.count, 1, "A composer that leaves nothing shows")
        app.buttons["Genres"].tap()
        let romantic = terms.matching(NSPredicate(format: "label CONTAINS %@", "Romantic")).firstMatch
        XCTAssertTrue(romantic.waitUntilExists(timeout: 5))
        // A term counts the result rows that a tap on it leaves: the count under the title after the tap.
        let promised = romantic.label.split(separator: ",").last?.trimmingCharacters(in: .whitespaces) ?? ""
        romantic.tap()
        // Each condition ends with its "+ or" button.
        let conditions = app.buttons.matching(identifier: "filter-or")
        XCTAssertTrue(conditions.firstMatch.waitUntilExists(timeout: 5))
        XCTAssertEqual(conditions.count, 1)
        let left = promised == "1" ? "1\u{00A0}result" : "\(promised)\u{00A0}results"
        XCTAssertNotEqual(left, "\(found)\u{00A0}results", "Romantic narrows nothing")
        // The sheet counts the result rows that the tap on Romantic leaves.
        expectSheetCount(app, "filter") { $0 == left }
        let solo = terms.matching(NSPredicate(format: "label CONTAINS %@", "Solo")).firstMatch
        XCTAssertTrue(solo.waitUntilExists(timeout: 5))
        XCTAssertFalse(solo.isSelected, "A term not in use shows a check")

        // With "or" on, the next term joins the condition and its own term shows a check. The checked term sorts
        // first, so only the row under it is sure to be inside the half-height frame; the lazy list loads no more.
        app.buttons["filter-or"].tap()
        XCTAssertFalse(terms.matching(NSPredicate(format: "label CONTAINS %@", "Baroque")).firstMatch.exists)
        XCTAssertTrue(romantic.waitUntilExists(timeout: 5))
        XCTAssertTrue(romantic.isSelected, "The term of the open condition shows no check")
        let offered = terms.matching(NSPredicate(format: "NOT (label CONTAINS %@)", "Romantic")).firstMatch
        XCTAssertTrue(offered.waitUntilExists(timeout: 5))
        XCTAssertFalse(offered.isSelected, "A term not in use shows a check")
        app.buttons["filter-or"].tap()

        // A pick clears the narrowing field.
        let performers = app.descendants(matching: .any)["filter-scopes"].buttons["Performers"]
        bring(performers) { app.descendants(matching: .any)["filter-scopes"].swipeLeft() }
        performers.tap()
        let narrow = app.textFields["filter-narrow"]
        narrow.tap()
        narrow.typeText("pia")
        let pia = terms.matching(NSPredicate(format: "label CONTAINS %@", "Pia Nissimo")).firstMatch
        XCTAssertTrue(pia.waitUntilExists(timeout: 5))
        pia.tap()
        XCTAssertTrue(eventually(timeout: 5) { (narrow.value as? String) != "pia" }, "A pick kept the narrowing text")
        XCTAssertEqual(conditions.count, 2)
        snap(app, "19e-search-filter-conditions")
        let counted = count.label

        done.tap()
        XCTAssertTrue(done.waitUntilGone(timeout: 5))
        XCTAssertEqual(filters.value as? String, "2\u{00A0}conditions", "The badge does not count the conditions")
        XCTAssertTrue(eventually(timeout: 5) { works.count == 2 }, "The conditions do not narrow the works")
        XCTAssertFalse(app.staticTexts["search-hidden"].exists, "Search shows a hidden-work count")
        XCTAssertEqual(counted, "\(rows())\u{00A0}results", "The count is not the rows that Search shows")
        snap(app, "19f-search-filtered")

        // The x in the field clears the text only; the conditions stay and still find works.
        app.buttons["search-clear"].tap()
        XCTAssertTrue(eventually(timeout: 5) { works.count == 2 }, "The x in the field cleared the conditions")
        XCTAssertEqual(filters.value as? String, "2\u{00A0}conditions")
        // Conditions without a text find people as a text does.
        XCTAssertTrue(
            people.matching(NSPredicate(format: "label CONTAINS %@", "Chopin")).firstMatch.waitUntilExists(timeout: 5),
            "A search of conditions only does not show the composer")
        snap(app, "19f-search-conditions-only")

        // The x pill clears the text and every condition, and keeps the search of conditions as a recent search.
        app.buttons["search-reset"].tap()
        let recent = app.buttons.matching(identifier: "search-recent")
        XCTAssertTrue(recent.firstMatch.waitUntilExists(timeout: 5), "The empty page does not show")
        XCTAssertNotEqual(filters.value as? String, "2\u{00A0}conditions")
        XCTAssertFalse(app.buttons["search-reset"].isEnabled, "The x pill is on with nothing to clear")
    }

    /// Search offers the switches of a Library row. Each tests the result itself, and the count under the title is the
    /// number of results. The test takes the star away again, because the fixture server keeps it for later tests.
    @MainActor
    func testSearchFiltersByFavouritesAndNeverHeard() throws {
        let app = try launchAndConnect()
        let starred = "Felix Mendelssohn"
        let person = composer(app, starred)
        XCTAssertTrue(waitUntilStill(person, timeout: 30))
        pressForMenu(person, in: app, until: app.buttons["favourite-action"], "No menu on the composer")
        if menuFavourite(app).label == "Favourite" {
            menuFavourite(app).tap()
        } else {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08)).tap()
        }
        XCTAssertTrue(eventually(timeout: 5) { !app.buttons["favourite-action"].exists }, "The menu stays open")

        openTab(app, "Search")
        app.buttons["search-filters"].tap()
        let done = app.buttons["filter-done"]
        XCTAssertTrue(waitUntilStill(done, timeout: 10))
        let strip = app.descendants(matching: .any)["filter-scopes"].firstMatch
        let favourites = app.buttons["filter-favourites"]
        XCTAssertTrue(favourites.waitUntilExists(timeout: 5), "Search has no Favourites switch")
        bring(favourites) { strip.swipeLeft() }
        favourites.tap()
        XCTAssertTrue(favourites.isSelected)
        let count = sheetCount(app, "filter")
        XCTAssertTrue(count.waitUntilExists(timeout: 10), "The sheet shows no count")
        let counted = count.label
        snap(app, "19y-search-favourites-filter")
        done.tap()
        XCTAssertTrue(done.waitUntilGone(timeout: 5))
        let people = app.buttons.matching(identifier: "search-person")
        XCTAssertTrue(
            people.matching(NSPredicate(format: "label CONTAINS %@", starred)).firstMatch.waitUntilExists(timeout: 10),
            "Search does not show the favourite composer")
        let summary = app.staticTexts["search-summary"]
        let shown = summary.label.replacingOccurrences(of: "\u{00A0}", with: " ")
        let promised = counted.replacingOccurrences(of: "\u{00A0}", with: " ")
        XCTAssertTrue(shown.hasPrefix(promised), "\(promised) in the sheet, \(shown) on the page")
        snap(app, "19y-search-favourites")

        app.buttons["search-filters"].tap()
        XCTAssertTrue(waitUntilStill(done, timeout: 10))
        bring(favourites) { strip.swipeLeft() }
        favourites.tap()
        XCTAssertFalse(favourites.isSelected)
        let unheard = app.buttons["filter-unheard"]
        bring(unheard) { strip.swipeLeft() }
        unheard.tap()
        XCTAssertTrue(unheard.isSelected)
        XCTAssertTrue(app.buttons["filter-chip"].firstMatch.exists)
        snap(app, "19z-search-never-heard-filter")
        done.tap()
        XCTAssertTrue(done.waitUntilGone(timeout: 5))
        XCTAssertTrue(summary.waitUntilExists(timeout: 10))

        openTab(app, "Library")
        let marked = composer(app, starred)
        XCTAssertTrue(waitUntilStill(marked, timeout: 10))
        pressForMenu(marked, in: app, until: app.buttons["favourite-action"], "No menu on the composer")
        XCTAssertEqual(menuFavourite(app).label, "Unfavourite")
        menuFavourite(app).tap()
        XCTAssertTrue(eventually(timeout: 5) { !app.buttons["favourite-action"].exists }, "The menu stays open")
    }

    /// The Roles scope of the filter sheet comes after Performers and lists the tagged subRoles only. A role keeps the
    /// recordings on which a performer holds it, and a performer only where they hold it themselves.
    @MainActor
    func testSearchRolesScope() throws {
        let app = try launchAndConnect(openComposers: false)
        openTab(app, "Search")
        let filters = app.buttons["search-filters"]
        XCTAssertTrue(filters.waitUntilExists(timeout: 10))
        filters.tap()
        let done = app.buttons["filter-done"]
        XCTAssertTrue(waitUntilStill(done, timeout: 10))
        let kinds = app.descendants(matching: .any)["filter-scopes"]
        let roles = kinds.buttons["Roles"]
        XCTAssertTrue(roles.waitUntilExists(timeout: 5), "The sheet has no Roles scope")
        XCTAssertGreaterThan(roles.frame.minX, kinds.buttons["Performers"].frame.minX, "Roles is not after Performers")
        XCTAssertLessThan(
            roles.frame.width, kinds.buttons["Performers"].frame.width, "The kinds share one width, not their own")
        bring(roles) { kinds.swipeLeft() }
        roles.tap()
        let terms = app.buttons.matching(identifier: "filter-term")
        let piano = terms.matching(NSPredicate(format: "label BEGINSWITH %@", "Piano")).firstMatch
        XCTAssertTrue(piano.waitUntilExists(timeout: 10), "The Roles scope lists no Piano")
        XCTAssertFalse(
            terms.matching(NSPredicate(format: "label BEGINSWITH[c] %@", "conductor")).firstMatch.exists,
            "The Roles scope lists a main role")
        snap(app, "19w-search-roles-scope")
        piano.tap()
        done.tap()
        XCTAssertTrue(done.waitUntilGone(timeout: 5))
        // The two pianists are the only performers; the conductor and the orchestras of their recordings are not.
        let summary = app.staticTexts["search-summary"]
        XCTAssertTrue(summary.waitUntilExists(timeout: 10))
        XCTAssertTrue(
            eventually(timeout: 10) {
                summary.label.replacingOccurrences(of: "\u{00A0}", with: " ").contains("2 Performers")
            }, "Performers: \(summary.label)")
        snap(app, "19x-search-role-filtered")
    }

    /// At a large text size a name chip breaks across lines. Its broken ends are square and padded like its round
    /// ends; the screen shows that.
    @MainActor
    func testSearchFilterChipBreaksAtLargeText() throws {
        let app = try launchAndConnect(
            openComposers: false,
            arguments: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXL"])
        openTab(app, "Search")
        let field = app.textFields["search-field"]
        XCTAssertTrue(field.waitUntilExists(timeout: 10))
        field.tap()
        field.typeText("bach")
        app.buttons["search-filters"].tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitUntilGone(timeout: 5), "Filters keeps the keyboard up")
        XCTAssertTrue(waitUntilStill(app.buttons["filter-done"], timeout: 10))
        // The text found only Bach, so his is the only composer term.
        let bach = app.buttons.matching(identifier: "filter-term")
            .matching(NSPredicate(format: "label CONTAINS %@", "Johann Sebastian Bach")).firstMatch
        XCTAssertTrue(bach.waitUntilExists(timeout: 10), "No Bach term")
        bring(bach) { app.descendants(matching: .any)["filter-scopes"].swipeUp() }
        XCTAssertTrue(eventually(timeout: 5) { bach.isHittable }, "The Bach term is out of reach")
        bach.tap()
        let chip = app.buttons["filter-chip"]
        let plus = app.buttons["filter-or"]
        XCTAssertTrue(chip.waitUntilExists(timeout: 5))
        XCTAssertTrue(plus.waitUntilExists(timeout: 5))
        // The frame of a chip spans every line it is on; the "+ or" button stays on one line.
        XCTAssertGreaterThan(chip.frame.height, plus.frame.height * 1.5, "The Bach chip does not break")
        snap(app, "19v-search-filter-chip-broken")
    }

    /// A modal sheet dims its page without exposing controls behind the sheet. It has Done and no Back, and
    /// Done leaves Search where it was.
    @MainActor
    func testSearchSheetDimming() throws {
        let app = try launchAndConnect(openComposers: false)
        openTab(app, "Search")
        let field = app.textFields["search-field"]
        XCTAssertTrue(field.waitUntilExists(timeout: 10))
        field.tap()
        field.typeText("chopin\n")
        XCTAssertTrue(app.keyboards.firstMatch.waitUntilGone(timeout: 5))
        XCTAssertTrue(app.buttons.matching(identifier: "search-work").firstMatch.waitUntilExists(timeout: 10))
        let before = try XCTUnwrap(ScreenPixels(app))
        app.buttons["search-filters"].tap()
        XCTAssertTrue(app.buttons["filter-done"].waitUntilExists(timeout: 10))
        XCTAssertFalse(app.buttons["filter-back"].exists, "The sheet shows Back beside Done")
        let sample = CGRect(x: 8, y: field.frame.maxY + 10, width: 12, height: 60)
        XCTAssertTrue(
            eventually(timeout: 5) {
                guard let after = ScreenPixels(app) else { return false }
                return after.differingShare(in: sample, from: before) > 0.9
            }, "Filters does not dim the page")
        snap(app, "19i-search-modal")
        app.buttons["filter-done"].tap()
        XCTAssertTrue(app.buttons["filter-done"].waitUntilGone(timeout: 5))
        XCTAssertTrue(field.isHittable, "Done left Search")

        app.buttons["search-filters"].tap()
        let term = app.buttons.matching(identifier: "filter-term").firstMatch
        XCTAssertTrue(term.waitUntilExists(timeout: 10))
        swipeSheetDown(from: term, in: app)
        XCTAssertTrue(app.buttons["filter-done"].waitUntilGone(timeout: 5), "A swipe down left Filters open")
        XCTAssertTrue(field.isHittable)
    }

    /// The sheets lie above the page in the dark room too: the live edit sheet, its row kinds, and the dimmed
    /// filter sheet with a chip.
    @MainActor
    func testSheetsInTheDarkRoom() throws {
        let app = try launchAndConnect(openComposers: false, arguments: ["-darkRoom"])
        let edit = app.buttons["library-edit"]
        XCTAssertTrue(edit.waitUntilExists(timeout: 10))
        edit.tap()
        let done = app.buttons["edit-done"]
        XCTAssertTrue(waitUntilStill(done, timeout: 10), "The edit sheet does not show")
        expectSheetBar(app, "edit")
        snap(app, "02u-library-edit-list-dark")
        let composers = app.buttons.matching(identifier: "edit-line")
            .matching(NSPredicate(format: "label CONTAINS %@", "Composers")).firstMatch
        XCTAssertTrue(composers.waitUntilExists(timeout: 5))
        composers.tap()
        let back = app.buttons["edit-back"]
        XCTAssertTrue(back.waitUntilExists(timeout: 5))
        back.tap()
        XCTAssertTrue(composers.waitUntilExists(timeout: 5))
        XCTAssertTrue(composers.isSelected)
        snap(app, "02u-library-edit-selected-dark")
        app.buttons["edit-add"].tap()
        XCTAssertTrue(app.buttons["edit-back"].waitUntilExists(timeout: 5), "Add row does not open")
        snap(app, "02u-library-edit-add-dark")
        closeLibraryEdit(app, edited: "library-composers")

        openTab(app, "Search")
        let field = app.textFields["search-field"]
        XCTAssertTrue(field.waitUntilExists(timeout: 10))
        field.tap()
        field.typeText("chopin\n")
        XCTAssertTrue(app.buttons.matching(identifier: "search-work").firstMatch.waitUntilExists(timeout: 10))
        app.buttons["search-filters"].tap()
        let term = app.buttons.matching(identifier: "filter-term").firstMatch
        XCTAssertTrue(term.waitUntilExists(timeout: 10), "The filter sheet shows no term")
        term.tap()
        XCTAssertTrue(
            app.buttons.matching(identifier: "filter-chip").firstMatch.waitUntilExists(timeout: 5),
            "A tap on a term adds no chip")
        expectSheetBar(app, "filter")
        snap(app, "19d-search-filter-sheet-dark")
    }

    /// Search shows its results in typed sections: Composers, Works, Albums, then Performers. Albums holds only
    /// albums, and a recording shows only inside its work. A track title finds its work and the row names that
    /// track. A count in the sentence opens its section at the top.
    @MainActor
    func testSearchSections() throws {
        let app = try launchAndConnect(openComposers: false)
        openTab(app, "Search")
        let field = app.textFields["search-field"]
        XCTAssertTrue(field.waitUntilExists(timeout: 10))
        field.tap()
        field.typeText("chopin\n")
        let works = app.buttons.matching(identifier: "search-work")
        let albums = app.buttons.matching(identifier: "search-album")
        let four = expectation(for: NSPredicate(format: "count == 4"), evaluatedWith: works)
        XCTAssertEqual(XCTWaiter.wait(for: [four], timeout: 10), .completed, "\(works.count) works, not four")
        XCTAssertTrue(albums.firstMatch.exists, "No album for Chopin")
        XCTAssertFalse(app.buttons["search-recording"].exists, "Search lists a recording apart from its work")
        let heading = { (title: String) in
            app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "\(title) (")).firstMatch
        }
        XCTAssertEqual(heading("Albums").label, "Albums (\(albums.count))", "Albums counts more than its albums")
        XCTAssertLessThan(heading("Works").frame.minY, heading("Albums").frame.minY, "Albums precede works")
        XCTAssertLessThan(works.element(boundBy: 3).frame.minY, albums.firstMatch.frame.minY)
        XCTAssertLessThan(heading("Composers").frame.minY, heading("Works").frame.minY, "Works precede composers")
        // Performers come last. The fixture may hold none for this text, so the check runs only when they show.
        if heading("Performers").exists {
            XCTAssertLessThan(
                heading("Albums").frame.minY, heading("Performers").frame.minY, "Performers precede albums")
        }
        snap(app, "19j-search-sections")

        // A tap on a section title folds the section away and keeps the title; a second tap opens it.
        let worksTitle = heading("Works")
        worksTitle.tap()
        XCTAssertEqual(works.count, 0, "Works stay after the fold")
        XCTAssertTrue(albums.firstMatch.exists, "Folding Works folds Albums too")
        XCTAssertEqual(heading("Works").value as? String, "Folded")
        snap(app, "19j2-search-section-folded")
        heading("Works").tap()
        XCTAssertEqual(works.count, 4, "Works do not return after the second tap")
        XCTAssertEqual(heading("Works").value as? String, "Open")

        // A movement title finds the work, not the album, and the row says which track matched.
        app.buttons["search-clear"].tap()
        field.tap()
        field.typeText("sarabande\n")
        XCTAssertTrue(works.firstMatch.waitUntilExists(timeout: 10), "A track title finds no work")
        XCTAssertEqual(works.count, 1)
        // A line is one element: its name is the label, and its facts and the track are the value.
        let spoken = "\(works.firstMatch.label), \(works.firstMatch.value as? String ?? "")"
        XCTAssertTrue(spoken.contains("Cello Suite No. 1"), spoken)
        XCTAssertTrue(spoken.contains("Track: "), "The row does not name the track: \(spoken)")
        XCTAssertTrue(spoken.contains("Sarabande"), spoken)
        XCTAssertFalse(albums.firstMatch.exists, "A tagged track title finds its album")
        snap(app, "19k-search-track-match")

        // A tap on a count in the sentence opens its folded section and scrolls the heading under the find row. This
        // text finds more rows below Works than a screen holds, so the list can scroll that far.
        app.buttons["search-clear"].tap()
        field.tap()
        field.typeText("c\n")
        let count = app.links["8 Works"]
        XCTAssertTrue(count.waitUntilExists(timeout: 10), app.staticTexts["search-summary"].label)
        XCTAssertTrue(app.keyboards.firstMatch.waitUntilGone(timeout: 5), "Search does not close the keyboard")
        heading("Works").tap()
        XCTAssertTrue(eventually(timeout: 5) { heading("Works").value as? String == "Folded" }, "Works does not fold")
        XCTAssertEqual(works.count, 0, "Works stay after the fold")
        XCTAssertTrue(waitUntilStill(heading("Works")), "The folded list does not settle")
        // The frame of the heading can hold the row inset above its text.
        let top = app.buttons["search-filters"].frame.maxY + Layout.searchRowBottom
        let lowest = top + Layout.sectionTop + 1.5
        XCTAssertGreaterThan(heading("Works").frame.minY, lowest, "Works is at the top before the tap")
        count.tap()
        XCTAssertTrue(
            eventually(timeout: 5) { heading("Works").value as? String == "Open" }, "The count does not open Works")
        XCTAssertTrue(works.firstMatch.waitUntilExists(timeout: 5), "The opened section shows no work")
        XCTAssertTrue(waitUntilStill(heading("Works")), "The scroll does not settle")
        let opened = heading("Works").frame.minY
        XCTAssertGreaterThanOrEqual(opened, top - 1.5, "The heading is under the find row")
        XCTAssertLessThanOrEqual(opened, lowest, "The count does not scroll the heading to the top")
        snap(app, "19k2-search-count-link")
    }

    /// A work result and an album result have the long-press menu and the swipes of their list rows.
    @MainActor
    func testSearchRowActions() throws {
        let app = try launchAndConnect(openComposers: false)
        openTab(app, "Search")
        let field = app.textFields["search-field"]
        XCTAssertTrue(field.waitUntilExists(timeout: 10))
        field.tap()
        field.typeText("chopin\n")
        XCTAssertTrue(app.keyboards.firstMatch.waitUntilGone(timeout: 5), "Search does not close the keyboard")
        let works = app.buttons.matching(identifier: "search-work")
        let four = expectation(for: NSPredicate(format: "count == 4"), evaluatedWith: works)
        XCTAssertEqual(XCTWaiter.wait(for: [four], timeout: 10), .completed, "\(works.count) works, not four")

        let work = reveal(works.firstMatch, in: app)
        let queue = menuItem(app, "Play Next")
        pressForMenu(work, in: app, until: queue, "A long press on a work result shows no menu")
        XCTAssertTrue(menuItem(app, "Play").exists, "The work menu has no Play")
        XCTAssertTrue(menuItem(app, "Add to Queue").exists, "The work menu has no Add to Queue")
        XCTAssertTrue(menuFavourite(app).exists, "The work menu has no favourite")
        XCTAssertFalse(menuItem(app, "Download").exists, "The work menu offers a download")
        snap(app, "19l-search-work-menu")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08)).tap()
        XCTAssertTrue(eventually(timeout: 5) { !queue.exists }, "The work menu stays open")

        let album = reveal(app.buttons.matching(identifier: "search-album").firstMatch, in: app)
        let tags = menuItem(app, "Tags and Grouping")
        pressForMenu(album, in: app, until: tags, "A long press on an album result shows no menu")
        for title in ["Play", "Play Next", "Add to Queue", "Download"] {
            XCTAssertTrue(menuItem(app, title).exists, "The album menu has no \(title)")
        }
        XCTAssertTrue(menuFavourite(app).exists, "The album menu has no favourite")
        snap(app, "19m-search-album-menu")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08)).tap()
        XCTAssertTrue(eventually(timeout: 5) { !tags.exists }, "The album menu stays open")

        let download = app.buttons["Download"].firstMatch
        swipePartly(album, from: 0.15, to: 0.65, until: download)
        XCTAssertTrue(download.waitUntilExists(timeout: 5), "A swipe right on an album result shows no Download")
        XCTAssertTrue(app.buttons["favourite-action"].firstMatch.exists, "The album swipe has no favourite")
        snap(app, "19n-search-album-swipe")

        // The last work stays on screen above the album. Its swipe closes the album swipe. The list can drop the
        // rows above the screen, so the index counts from the rows that remain.
        let add = app.buttons["Add to Queue"].firstMatch
        swipePartly(works.element(boundBy: works.count - 1), from: 0.85, to: 0.35, until: add)
        XCTAssertTrue(add.waitUntilExists(timeout: 5), "A swipe left on a work result shows no Add to Queue")
        XCTAssertTrue(app.buttons["Play Next"].firstMatch.exists, "The work swipe has no Play Next")
        XCTAssertTrue(eventually(timeout: 5) { !download.exists }, "The album swipe stays open")
        snap(app, "19o-search-work-swipe")
    }

    /// A person row holds Favourite only: on the leading swipe and in the long-press menu, on the list page and in
    /// Search. The test takes the star away again, because the fixture server keeps it for later tests.
    @MainActor
    func testPersonRowActions() throws {
        let app = try launchAndConnect()
        let row = composer(app, "Felix Mendelssohn")
        XCTAssertTrue(waitUntilStill(row, timeout: 30))
        row.press(forDuration: 1.2)
        let favourite = menuFavourite(app)
        XCTAssertTrue(favourite.exists, "A long press on a composer row shows no Favourite")
        XCTAssertFalse(menuItem(app, "Play Next").exists, "The person menu offers a queue action")
        snap(app, "02y-composer-row-menu")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08)).tap()
        XCTAssertTrue(eventually(timeout: 5) { !favourite.exists }, "The person menu stays open")

        let swiped = app.buttons["favourite-action"].firstMatch
        swipePartly(row, from: 0.15, to: 0.65, until: swiped)
        XCTAssertTrue(swiped.waitUntilExists(timeout: 5), "A swipe right on a composer row shows no Favourite")
        snap(app, "02z-composer-row-swipe")
        swiped.tap()
        row.press(forDuration: 1.2)
        XCTAssertEqual(menuFavourite(app).label, "Unfavourite", "The swipe does not favourite the composer")
        menuFavourite(app).tap()
        XCTAssertTrue(eventually(timeout: 5) { !app.buttons["favourite-action"].exists }, "The menu stays open")
        row.press(forDuration: 1.2)
        XCTAssertEqual(menuFavourite(app).label, "Favourite", "The menu does not take the favourite away")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08)).tap()

        openTab(app, "Search")
        let field = app.textFields["search-field"]
        XCTAssertTrue(field.waitUntilExists(timeout: 10))
        field.tap()
        field.typeText("chopin\n")
        XCTAssertTrue(app.keyboards.firstMatch.waitUntilGone(timeout: 5), "Search does not close the keyboard")
        let person = reveal(app.buttons.matching(identifier: "search-person").firstMatch, in: app)
        person.press(forDuration: 1.2)
        XCTAssertTrue(menuFavourite(app).exists, "A long press on a person result shows no Favourite")
        XCTAssertFalse(menuItem(app, "Play Next").exists, "The person result menu offers a queue action")
        snap(app, "19p-search-person-menu")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08)).tap()
        XCTAssertTrue(eventually(timeout: 5) { !app.buttons["favourite-action"].exists }, "The menu stays open")
        swipePartly(person, from: 0.15, to: 0.65, until: app.buttons["favourite-action"].firstMatch)
        XCTAssertTrue(
            app.buttons["favourite-action"].firstMatch.waitUntilExists(timeout: 5),
            "A swipe right on a person result shows no Favourite")
        snap(app, "19q-search-person-swipe")
    }

    @MainActor
    func testPersonGridAndFavouritesActions() throws {
        let app = try launchAndConnect()
        app.buttons["search-filters"].tap()
        app.buttons["list-setting-form"].tap()
        app.buttons["Grid"].tap()
        app.buttons["list-filter-done"].tap()
        // The last face of the first grid row, never the first: the faces of a row share one list row, and a row
        // menu would act on the first. The list builds only the rows near the screen.
        let faces = app.buttons.matching(identifier: "composer")
        XCTAssertTrue(waitUntilStill(faces.firstMatch, timeout: 10))
        XCTAssertGreaterThan(faces.count, 1)
        let first = composer(app, faces.element(boundBy: 0).label)
        let name = faces.element(boundBy: min(Layout.listFaceColumns, faces.count) - 1).label
        let face = composer(app, name)
        face.press(forDuration: 1.2)
        XCTAssertTrue(menuFavourite(app).waitUntilExists(timeout: 5))
        if menuFavourite(app).label == "Unfavourite" {
            menuFavourite(app).tap()
            XCTAssertTrue(eventually(timeout: 5) { !app.buttons["favourite-action"].exists })
            XCTAssertTrue(waitForFixtureArtist(name, isSet: false), "The server clears the initial star")
            face.press(forDuration: 1.2)
        }
        XCTAssertEqual(menuFavourite(app).label, "Favourite")
        XCTAssertFalse(menuItem(app, "Play Next").exists)
        snap(app, "02za-composer-grid-menu")
        menuFavourite(app).tap()
        XCTAssertTrue(eventually(timeout: 5) { !app.buttons["favourite-action"].exists })
        XCTAssertTrue(
            eventually(timeout: 5) { (face.value as? String)?.hasPrefix("Favourite") == true },
            "The menu of \(name) favourites \(name)")
        XCTAssertEqual(first.value as? String, "Not a favourite", "The menu of \(name) favourites the first face")
        XCTAssertTrue(waitForFixtureArtist(name, isSet: true), "The server stars \(name)")
        XCTAssertTrue(app.textFields["list-find"].waitUntilExists(timeout: 5))
        app.buttons["search-filters"].tap()
        app.buttons["list-setting-form"].tap()
        app.buttons["Rich list"].tap()
        app.buttons["list-filter-done"].tap()
        XCTAssertTrue(waitUntilStill(face, timeout: 10))
        back(app)
        openLibraryRow(app, "library-favourites", shows: app.navigationBars["Favourites"])
        let row = app.buttons.matching(identifier: "favourite-composer-row").matching(
            NSPredicate(format: "label CONTAINS %@", name)
        ).firstMatch
        let visible = reveal(row, in: app)
        visible.press(forDuration: 1.2)
        XCTAssertTrue(menuFavourite(app).waitUntilExists(timeout: 5))
        XCTAssertEqual(menuFavourite(app).label, "Unfavourite")
        XCTAssertFalse(menuItem(app, "Play Next").exists)
        snap(app, "02zb-favourite-composer-menu")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08)).tap()
        XCTAssertTrue(eventually(timeout: 5) { !app.buttons["favourite-action"].exists })
        let action = app.buttons["favourite-action"].firstMatch
        swipePartly(visible, from: 0.15, to: 0.65, until: action)
        XCTAssertTrue(action.waitUntilExists(timeout: 5))
        XCTAssertEqual(action.label, "Unfavourite")
        snap(app, "02zc-favourite-composer-swipe")
        action.tap()
        XCTAssertTrue(row.waitUntilGone(timeout: 5), "Unfavourite leaves the composer row")
        XCTAssertTrue(waitForFixtureArtist(name, isSet: false), "The server unstars \(name)")
    }

    @MainActor
    func testPerformerRowActions() throws {
        let app = try launchAndConnect(openComposers: false)
        openTab(app, "Search")
        let field = app.textFields["search-field"]
        XCTAssertTrue(field.waitUntilExists(timeout: 10))
        field.tap()
        field.typeText("Sine Wave Chamber Orchestra\n")
        XCTAssertTrue(app.keyboards.firstMatch.waitUntilGone(timeout: 5))
        let row = reveal(app.buttons.matching(identifier: "search-person").firstMatch, in: app)
        XCTAssertTrue(row.label.contains("Sine Wave Chamber Orchestra"))
        row.press(forDuration: 1.2)
        XCTAssertTrue(menuFavourite(app).waitUntilExists(timeout: 5))
        if menuFavourite(app).label == "Unfavourite" {
            menuFavourite(app).tap()
            XCTAssertTrue(eventually(timeout: 5) { !app.buttons["favourite-action"].exists })
            row.press(forDuration: 1.2)
        }
        XCTAssertEqual(menuFavourite(app).label, "Favourite")
        XCTAssertFalse(menuItem(app, "Play Next").exists)
        snap(app, "19r-performer-row-menu")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08)).tap()
        XCTAssertTrue(eventually(timeout: 5) { !app.buttons["favourite-action"].exists })
        let action = app.buttons["favourite-action"].firstMatch
        swipePartly(row, from: 0.15, to: 0.65, until: action)
        XCTAssertTrue(action.waitUntilExists(timeout: 5))
        XCTAssertEqual(action.label, "Favourite")
        snap(app, "19s-performer-row-swipe")
        action.tap()
        openTab(app, "Library")
        openLibraryRow(app, "library-favourites", shows: app.navigationBars["Favourites"])
        let favourite = app.buttons.matching(identifier: "favourite-performer-row").matching(
            NSPredicate(format: "label CONTAINS %@", "Sine Wave Chamber Orchestra")
        ).firstMatch
        let visible = reveal(favourite, in: app)
        visible.press(forDuration: 1.2)
        XCTAssertTrue(menuFavourite(app).waitUntilExists(timeout: 5))
        XCTAssertEqual(menuFavourite(app).label, "Unfavourite")
        XCTAssertFalse(menuItem(app, "Play Next").exists)
        snap(app, "19t-favourite-performer-menu")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08)).tap()
        XCTAssertTrue(eventually(timeout: 5) { !app.buttons["favourite-action"].exists })
        swipePartly(visible, from: 0.15, to: 0.65, until: action)
        XCTAssertTrue(action.waitUntilExists(timeout: 5))
        XCTAssertEqual(action.label, "Unfavourite")
        snap(app, "19u-favourite-performer-swipe")
        action.tap()
        XCTAssertTrue(favourite.waitUntilGone(timeout: 5), "Unfavourite leaves the performer row")
    }

    /// A swipe down on the rows of a sheet with a grabber closes it, as on every system sheet.
    @MainActor
    func testSwipeDownClosesTheChronologyWorks() throws {
        let app = try launchAndConnect()
        openTab(app, "Chronology")
        let brahms = app.buttons.matching(identifier: "chronology-line")
            .matching(NSPredicate(format: "label == 'Johannes Brahms'")).firstMatch
        XCTAssertTrue(brahms.waitUntilExists(timeout: 30), "The overview shows no line for Brahms")
        brahms.tap()
        let undated = app.buttons.matching(identifier: "chronology-works").firstMatch
        XCTAssertTrue(undated.waitUntilExists(timeout: 30), "Brahms shows no counted row")
        waitForTheChart()
        undated.tap()
        let listed = app.buttons.matching(identifier: "chronology-listed-work").firstMatch
        XCTAssertTrue(listed.waitUntilExists(timeout: 10))
        swipeSheetDown(from: listed, in: app)
        XCTAssertTrue(listed.waitUntilGone(timeout: 5), "A swipe down left the works sheet open")
        XCTAssertTrue(app.buttons["chronology-name"].isHittable)
    }

    /// The overview of the composers with life dates, then one composer among the contemporaries, the scrub, the
    /// name link and the way back to the overview. Bach has no Wikidata answer, so he stays
    /// off the chart.
    @MainActor
    func testChronology() throws {
        let app = try launchAndConnect()
        openTab(app, "Chronology")
        let lines = app.buttons.matching(identifier: "chronology-line")
        let chopin = lines.matching(NSPredicate(format: "label == 'Frédéric Chopin'")).firstMatch
        XCTAssertTrue(chopin.waitUntilExists(timeout: 30), "The overview shows no line for Chopin")
        XCTAssertTrue(app.staticTexts["All composers"].exists, "The Chronology does not open on the overview")
        let five = expectation(for: NSPredicate(format: "count == 5"), evaluatedWith: lines)
        XCTAssertEqual(
            XCTWaiter.wait(for: [five], timeout: 30), .completed,
            "The overview holds \(lines.count) lines, not the five composers with life dates")
        XCTAssertFalse(lines.matching(NSPredicate(format: "label CONTAINS 'Bach'")).firstMatch.exists)
        snap(app, "02b-chronology-overview")

        chopin.tap()
        let name = app.buttons["chronology-name"]
        XCTAssertTrue(name.waitUntilExists(timeout: 10), "A tap on a line does not open the composer")
        XCTAssertEqual(name.label, "Frédéric Chopin")
        XCTAssertTrue(
            app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH '1810–1849'")).firstMatch.exists,
            "The facts line does not give the life")
        // Mendelssohn, Beethoven and Brahms were active in Chopin's window: their lines stand beside his.
        for other in ["Felix Mendelssohn", "Ludwig van Beethoven", "Johannes Brahms"] {
            XCTAssertTrue(
                lines.matching(NSPredicate(format: "label == %@", other)).firstMatch.exists, "No lane for \(other)")
        }
        // Each of the four nocturnes has its own row while the rows fit, also the two of 1830.
        let singles = app.buttons.matching(identifier: "chronology-work")
        let four = expectation(for: NSPredicate(format: "count == 4"), evaluatedWith: singles)
        XCTAssertEqual(
            XCTWaiter.wait(for: [four], timeout: 30), .completed, "Chopin shows \(singles.count) single rows, not 4")
        XCTAssertEqual(singles.matching(NSPredicate(format: "label BEGINSWITH '1830, '")).count, 2)
        XCTAssertFalse(app.buttons.matching(identifier: "chronology-works").firstMatch.exists)
        waitForTheChart()
        snap(app, "02c-chronology-composer")

        // The way of the finger picks the composer: 18 points are one line, to the left and to the right.
        let chart = app.descendants(matching: .any)["chronology-chart"]
        XCTAssertTrue(chart.exists)
        let start = chart.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5))
        for (way, neighbour) in [(-18, "Felix Mendelssohn"), (18, "Frédéric Chopin")] {
            // A drag that moved to another composer is an answer, so only one that moved nothing is made again.
            let before = name.label
            drag(until: name.label != before) {
                start.press(
                    forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: way, dy: 0)), withVelocity: .slow,
                    thenHoldForDuration: 0.3)
            }
            XCTAssertTrue(
                eventually(timeout: 10) { name.label == neighbour }, "\(way) points moved to \(name.label)")
            waitForTheChart()
        }

        // A longer drag ends at the last line on the screen; on release the chart moves to that composer, Brahms.
        start.press(
            forDuration: 0.1, thenDragTo: chart.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.5)),
            withVelocity: .slow, thenHoldForDuration: 0.3)
        let brahms = expectation(for: NSPredicate(format: "label == 'Johannes Brahms'"), evaluatedWith: name)
        XCTAssertEqual(XCTWaiter.wait(for: [brahms], timeout: 10), .completed, "The scrub did not move: \(name.label)")
        waitForTheChart()
        snap(app, "02e-chronology-scrubbed")

        let undated = app.buttons.matching(identifier: "chronology-works").firstMatch
        XCTAssertTrue(undated.exists, "The single undated work needs a counted list row")
        XCTAssertEqual(undated.label, "No date, 1 work")
        undated.tap()
        let undatedWork = app.buttons.matching(identifier: "chronology-listed-work").firstMatch
        XCTAssertTrue(undatedWork.waitUntilExists(timeout: 10), "The single undated work did not open a list")
        let title = sheetTitle(app, "sheet")
        expectSheetBar(app, "sheet")
        snap(app, "02f-chronology-undated")
        expectWorkActions(on: undatedWork, in: app, "02j-chronology-listed-actions")
        drag(until: title.frame.minY < app.frame.minY + 100) {
            title.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                .press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.05)))
        }
        XCTAssertTrue(waitUntilStill(title), "The sheet kept moving")
        XCTAssertTrue(undatedWork.isHittable)
        XCTAssertLessThan(title.frame.minY, app.frame.minY + 100)
        expectSheetBar(app, "sheet")
        snap(app, "02g-chronology-listed-full")
        // A work in the list opens its work page.
        undatedWork.tap()
        XCTAssertTrue(app.buttons.matching(identifier: "recording").firstMatch.waitUntilExists(timeout: 10))
        back(app)
        XCTAssertTrue(name.waitUntilExists(timeout: 10))

        // The name opens the composer page.
        name.tap()
        XCTAssertTrue(app.navigationBars["Johannes Brahms"].waitUntilExists(timeout: 10))
        let returnToChart = app.buttons["composer-chronology"]
        XCTAssertTrue(waitUntilStill(returnToChart, timeout: 10))
        XCTAssertEqual(returnToChart.label, "Back to Chronology")
        snap(app, "02j-composer-back-to-chronology")
        returnToChart.tap()
        XCTAssertTrue(name.waitUntilExists(timeout: 10))
        XCTAssertEqual(name.label, "Johannes Brahms")

        // All goes back to the overview, which marks the composer last opened.
        app.buttons["chronology-level"].tap()
        XCTAssertTrue(app.staticTexts["All composers"].waitUntilExists(timeout: 10))
        waitForTheChart()
        snap(app, "02h-chronology-last-opened")

        // A second tap on the tab returns to the current composer. Nothing plays, so that is Brahms, shown last.
        tab(app, "Chronology").tap()
        XCTAssertTrue(name.waitUntilExists(timeout: 10), "A second tab tap stays on the overview")
        XCTAssertEqual(name.label, "Johannes Brahms")
        waitForTheChart()
        snap(app, "02k-chronology-tab-again")
        app.buttons["chronology-level"].tap()
        XCTAssertTrue(app.staticTexts["All composers"].waitUntilExists(timeout: 10))

        // Mendelssohn has one dated work, so this check cannot select a grouped row.
        lines.matching(NSPredicate(format: "label == 'Felix Mendelssohn'")).firstMatch.tap()
        XCTAssertTrue(eventually(timeout: 10) { name.label == "Felix Mendelssohn" })
        let single = app.buttons.matching(identifier: "chronology-work").firstMatch
        XCTAssertTrue(single.waitUntilExists(timeout: 30), "Mendelssohn shows no single dated work")
        XCTAssertTrue(single.label.contains("Violin Concerto"), single.label)
        waitForTheChart()
        expectWorkActions(on: single, in: app, "02i-chronology-work-actions")
        // A sideways swipe over the row scrubs the chart: the row shows no swipe actions.
        single.swipeLeft()
        XCTAssertFalse(
            app.buttons["Play Next"].firstMatch.waitUntilExists(timeout: 2), "A single work shows swipe actions")

        // A favourite set on the work page shows as an accent dot at once, on the composer and on All.
        let level = app.buttons["chronology-level"]
        if level.label == "All" { level.tap() }
        XCTAssertTrue(app.staticTexts["All composers"].waitUntilExists(timeout: 10))
        lines.matching(NSPredicate(format: "label == 'Felix Mendelssohn'")).firstMatch.tap()
        XCTAssertTrue(eventually(timeout: 10) { name.label == "Felix Mendelssohn" })
        waitForTheChart()
        single.tap()
        let workMark = app.buttons["favourite-work"]
        XCTAssertTrue(workMark.waitUntilExists(timeout: 10), "The Violin Concerto row opens no work page")
        if workMark.value as? String != "Favourite" { workMark.tap() }
        XCTAssertTrue(eventually(timeout: 10) { workMark.value as? String == "Favourite" })
        back(app)
        XCTAssertTrue(name.waitUntilExists(timeout: 10))
        snap(app, "02l-chronology-favourite")
        level.tap()
        XCTAssertTrue(app.staticTexts["All composers"].waitUntilExists(timeout: 10))
        waitForTheChart()
        snap(app, "02m-chronology-overview-favourite")
        // Work favourites stay on the device: clear this one for the other walks.
        lines.matching(NSPredicate(format: "label == 'Felix Mendelssohn'")).firstMatch.tap()
        XCTAssertTrue(eventually(timeout: 10) { name.label == "Felix Mendelssohn" })
        waitForTheChart()
        single.tap()
        XCTAssertTrue(workMark.waitUntilExists(timeout: 10))
        workMark.tap()
        XCTAssertTrue(eventually(timeout: 10) { workMark.value as? String == "Not a favourite" })
    }

    /// The chart glides for less than a second. Its works fade in last, and a finger stops it on the way.
    @MainActor
    private func waitForTheChart() { RunLoop.current.run(until: Date().addingTimeInterval(1)) }

    @MainActor
    private func expectWorkActions(on row: XCUIElement, in app: XCUIApplication, _ name: String) {
        let label = row.label
        row.press(forDuration: 1.2)
        let queue = app.buttons["Add to Queue"].firstMatch
        XCTAssertTrue(queue.waitUntilExists(timeout: 5), "A long press on \(label) shows no actions")
        XCTAssertTrue(app.buttons["Play Next"].firstMatch.exists, "The actions of \(label) have no Play Next")
        snap(app, name)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08)).tap()
        XCTAssertTrue(eventually(timeout: 5) { !queue.exists }, "The actions of \(label) stay open")
    }

    /// Mendelssohn has a picture in the fixture answers: it shows under the name, and a tap shows it whole with
    /// its credit. Chopin has none, so his page shows the name on the plain ground.
    @MainActor
    func testComposerPicture() throws {
        let app = try launchAndConnect()
        composer(app, "Felix Mendelssohn").tap()
        let picture = app.descendants(matching: .any)["composer-picture"]
        XCTAssertTrue(picture.waitUntilExists(timeout: 30), "The composer page shows no picture")
        // The value gives the picture pixels for each screen pixel at the crop.
        let density = Double(picture.value as? String ?? "") ?? 0
        XCTAssertGreaterThanOrEqual(density, 1, "The hero shows fewer picture pixels than screen pixels")
        snap(app, "03b-composer-picture")

        let mark = app.buttons["favourite-composer"]
        XCTAssertTrue(mark.waitUntilExists(timeout: 10))
        let initial = mark.value as? String
        // This single-line title ends with the favourite mark; the words have no tap action.
        tapVisible(mark, in: app, offset: CGVector(dx: 0.95, dy: 0.5))
        XCTAssertNotEqual(mark.value as? String, initial)
        snap(app, "03m-composer-picture-favourite")
        tapVisible(mark, in: app, offset: CGVector(dx: 0.95, dy: 0.5))
        XCTAssertEqual(mark.value as? String, initial)

        picture.tap()
        let whole = app.descendants(matching: .any)["whole-picture"]
        XCTAssertTrue(whole.waitUntilExists(timeout: 10))
        // The credit ends in the File page link, as in the specimen sheet.
        // Only those words are the link; the author and licence are plain text.
        let credit = app.staticTexts["whole-picture-credit"]
        XCTAssertTrue(credit.exists, "The whole picture shows no credit")
        XCTAssertTrue(credit.label.contains("Public domain"), credit.label)
        XCTAssertTrue(credit.label.hasSuffix("File page"), credit.label)
        XCTAssertTrue(app.links["File page"].exists, "The whole picture credit has no File page link")
        let close = app.buttons["whole-picture-close"]
        XCTAssertTrue(close.exists, "The whole picture shows no close button")
        XCTAssertLessThan(close.frame.maxY, app.frame.height / 4, "The close button is not at the top")
        snap(app, "03c-whole-picture")
        // A swipe down closes the picture, as any full-screen overlay.
        let middle = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4))
        drag(until: !whole.exists) {
            middle.press(
                forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9)))
        }
        XCTAssertTrue(whole.waitUntilGone(timeout: 10), "A swipe down does not close the whole picture")
        XCTAssertTrue(picture.waitUntilExists(timeout: 10))
        picture.tap()
        XCTAssertTrue(whole.waitUntilExists(timeout: 10))
        app.buttons["whole-picture-close"].tap()
        XCTAssertTrue(whole.waitUntilGone(timeout: 10), "The close button does not close the whole picture")
        XCTAssertTrue(picture.waitUntilExists(timeout: 10))
        let tabs = app.descendants(matching: .any)["composer-tabs"].firstMatch
        tabs.buttons["About"].tap()
        let article = app.descendants(matching: .any)["credit-text"].firstMatch
        XCTAssertTrue(reveal(article, in: app).waitUntilExists(timeout: 10))
        XCTAssertTrue(article.label.contains("Wikipedia, CC BY-SA 4.0"))
        XCTAssertTrue(article.label.contains("Article"))
        let commons = app.descendants(matching: .any)["credit-picture"].firstMatch
        XCTAssertTrue(reveal(commons, in: app).exists)
        XCTAssertTrue(commons.label.contains("Wikimedia Commons"), commons.label)
        snap(app, "03g-composer-article")
    }

    /// The picture runs under the status bar and the Dynamic Island, with the back button beside the island.
    /// A light picture, in the light and the dark room.
    @MainActor
    func testLightPictureUnderTheStatusBar() throws {
        snap(try pictureTop(), "03h-picture-top-light-light-room")
        snap(try pictureTop(arguments: ["-darkRoom"]), "03i-picture-top-light-dark-room")
    }

    /// A dark picture under the status bar, in the light and the dark room.
    @MainActor
    func testDarkPictureUnderTheStatusBar() throws {
        snap(try pictureTop(arguments: ["-darkPicture"]), "03j-picture-top-dark-light-room")
        snap(try pictureTop(arguments: ["-darkPicture", "-darkRoom"]), "03k-picture-top-dark-dark-room")
    }

    @MainActor
    private func pictureTop(arguments: [String] = []) throws -> XCUIApplication {
        let app = try launchAndConnect(arguments: arguments)
        composer(app, "Felix Mendelssohn").tap()
        let picture = app.descendants(matching: .any)["composer-picture"]
        XCTAssertTrue(picture.waitUntilExists(timeout: 30), "The composer page shows no picture")
        XCTAssertEqual(picture.frame.minY, 0, accuracy: 1, "The picture does not reach the top edge")
        let back = app.navigationBars.buttons.firstMatch
        XCTAssertTrue(back.exists, "No back button over the picture")
        // The status bar clock over the picture. The band left of the island and above the back button holds only the
        // clock and the picture. At the screenshot scale the glyph cores are solid ink, so the darkest and the
        // lightest pixel of the band are the clock and its ground. The ratio is their WCAG 2 contrast.
        let band = CGRect(x: 0, y: 0, width: app.frame.width * 0.3, height: back.frame.minY - app.frame.minY)
        let contrast = try XCTUnwrap(ScreenPixels(app)?.contrast(in: band), "No status bar pixels")
        print("pictureTop \(arguments): status bar clock contrast \(String(format: "%.1f", contrast)):1")
        XCTAssertGreaterThanOrEqual(contrast, 4.5, "The status bar clock is not legible on the picture \(arguments)")
        return app
    }

    @MainActor
    func testMusicBrainz() throws {
        let app = try launchAndConnect()
        openSettings(app)
        let enrichment = reveal(app.buttons["data-enrichment"], in: app)
        XCTAssertTrue(enrichment.exists)
        enrichment.tap()
        XCTAssertTrue(app.navigationBars["Data Enrichment"].waitUntilExists(timeout: 10))
        let purpose = app.staticTexts["lookup-purpose"]
        XCTAssertTrue(purpose.waitUntilExists(timeout: 10))
        XCTAssertEqual(
            purpose.label,
            "Composition years come from MusicBrainz, missing ones from Wikidata. Chronology and the work pages show them."
        )
        snap(app, "02b-lookup-purpose")
        let toConfirm = app.buttons["to-confirm"]
        XCTAssertTrue(toConfirm.waitUntilExists(timeout: 10))
        // The lookup may still run right after the connect.
        let counted = expectation(for: NSPredicate(format: "label CONTAINS '1'"), evaluatedWith: toConfirm)
        XCTAssertEqual(XCTWaiter.wait(for: [counted], timeout: 30), .completed, toConfirm.label)
        // The fallback language sits on this page, in its own group.
        let fallback = app.descendants(matching: .any)["text-fallback"]
        XCTAssertTrue(reveal(fallback, in: app).exists, "No fallback language on Data Enrichment")
        snap(app, "02c-musicbrainz")
    }

    @MainActor
    func testMusicBrainzFailureUsesPlainText() throws {
        let answers = try JSONDecoder().decode([String: String].self, from: Data(Self.musicBrainz.utf8))
        let failed = String(decoding: try JSONEncoder().encode(answers.mapValues { _ in "{" }), as: UTF8.self)
        let app = try launchAndConnect(works: failed)
        openSettings(app)
        let enrichment = reveal(app.buttons["data-enrichment"], in: app)
        XCTAssertTrue(enrichment.exists)
        enrichment.tap()
        let message = app.staticTexts.matching(
            NSPredicate(format: "label BEGINSWITH %@", "MusicBrainz is unavailable. Klassik tries again at ")
        ).firstMatch
        XCTAssertTrue(message.waitUntilExists(timeout: 10), "The lookup failure has no plain sentence")
        snap(app, "02f-lookup-failure")
    }

    /// The Wikidata pass looks up the people of the fixture library and ends up to date (ADR 0042).
    @MainActor
    func testPeopleFromWikidata() throws {
        let app = try launchAndConnect()
        openSettings(app)
        let enrichment = reveal(app.buttons["data-enrichment"], in: app)
        XCTAssertTrue(enrichment.exists)
        enrichment.tap()
        let status = app.descendants(matching: .any)["people-status"]
        XCTAssertTrue(reveal(status, in: app).waitUntilExists(timeout: 10))
        let done = expectation(for: NSPredicate(format: "label CONTAINS 'Up to date'"), evaluatedWith: status)
        XCTAssertEqual(XCTWaiter.wait(for: [done], timeout: 90), .completed, status.label)
        snap(app, "02e-people-up-to-date")
    }

    /// A set opens in its place, its works open their pages, and it stays open after Back.
    @MainActor
    func testSets() throws {
        let app = try launchAndConnect()
        composer(app, "Frédéric Chopin").tap()
        let set = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Nocturnes, Op. 9'")).firstMatch
        XCTAssertTrue(set.waitUntilExists(timeout: 10))
        XCTAssertTrue(set.label.contains("2 works"), set.label)
        XCTAssertEqual(set.value as? String, "Collapsed")
        let member = app.buttons.matching(
            NSPredicate(format: "identifier == 'work' AND label BEGINSWITH 'Nocturne No. 1 in B-flat minor'")
        ).firstMatch
        XCTAssertFalse(member.exists, "A closed set shows its works")
        tapVisible(set, in: app)
        XCTAssertTrue(member.waitUntilExists(timeout: 10))
        XCTAssertTrue(waitUntilStill(member, timeout: 10), "The works do not come to rest")
        let last = app.buttons.matching(
            NSPredicate(format: "identifier == 'work' AND label BEGINSWITH 'Nocturne No. 2 in E-flat major'")
        ).firstMatch
        XCTAssertTrue(last.exists, "The set does not show its second work")
        XCTAssertTrue(set.exists && set.isHittable, "The title of the open set is gone")
        XCTAssertEqual(set.value as? String, "Expanded")
        XCTAssertGreaterThanOrEqual(member.frame.minY, set.frame.maxY - 1, "The first work is not below its set")
        XCTAssertGreaterThanOrEqual(last.frame.minY, member.frame.maxY - 1, "The works do not stand in a row")
        // A list row's frame spans the whole cell, so the inset shows on the title text.
        let title = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Nocturne No. 1'")).firstMatch
        XCTAssertTrue(title.waitUntilExists(timeout: 10), "The set member title is not exposed")
        XCTAssertGreaterThan(
            title.frame.minX, app.frame.minX + Layout.centredEdge + 1, "Set members lost their leading inset")
        snap(app, "02a-sets")

        tapVisible(member, in: app)
        let recording = app.buttons.matching(identifier: "recording").firstMatch
        XCTAssertTrue(recording.waitUntilExists(timeout: 10), "A work of a set does not open its page")
        back(app)
        XCTAssertTrue(member.waitUntilExists(timeout: 10), "The set closed while its work was open")
        XCTAssertEqual(set.value as? String, "Expanded")

        tapVisible(set, in: app)
        XCTAssertTrue(member.waitUntilGone(timeout: 10), "A closed set still shows its works")
        XCTAssertTrue(set.exists && set.isHittable, "The title of the closed set is gone")
        XCTAssertEqual(set.value as? String, "Collapsed")
    }

    /// Chopin has no picture: his name sits under the back arrow. His works differ in genre, so chips show, and
    /// two chips join with "or".
    @MainActor
    func testComposerWithoutPicture() throws {
        let app = try launchAndConnect()
        composer(app, "Frédéric Chopin").tap()
        let chips = app.buttons.matching(identifier: "genre-chip")
        XCTAssertTrue(chips.firstMatch.waitUntilExists(timeout: 10), "The composer page shows no genre chips")
        XCTAssertFalse(app.descendants(matching: .any)["composer-picture"].exists)
        snap(app, "03d-composer-no-picture")
        checkComposerPage(app)

        app.buttons.matching(NSPredicate(format: "identifier == 'genre-chip' AND label == 'Solo'")).firstMatch.tap()
        XCTAssertTrue(app.buttons.matching(identifier: "work").firstMatch.waitUntilExists(timeout: 10))
        app.buttons.matching(NSPredicate(format: "identifier == 'genre-chip' AND label == 'Romantic'")).firstMatch
            .tap()
        snap(app, "03e-composer-chips")
        checkTabs(app, "composer-tabs", from: "Works", to: "About")
        snap(app, "03f-composer-about")
    }

    @MainActor
    func testOfflineComposerFavourite() throws {
        let app = try launchAndConnect(arguments: ["-offlineFavourites"])
        composer(app, "Frédéric Chopin").tap()
        let mark = app.buttons["favourite-composer"]
        XCTAssertTrue(mark.waitUntilExists(timeout: 10))
        XCTAssertEqual(mark.value as? String, "Not a favourite")
        mark.tap()
        XCTAssertEqual(mark.value as? String, "Favourite")
        snap(app, "03k-composer-favourite")
        back(app, times: 2)
        openLibraryRow(app, "library-favourites", shows: app.navigationBars["Favourites"])
        let row = app.buttons["favourite-composer-row"]
        XCTAssertTrue(row.waitUntilExists(timeout: 10))
        snap(app, "03l-favourite-composer-list")
        row.tap()
        XCTAssertEqual(mark.value as? String, "Favourite")
        mark.tap()
        XCTAssertEqual(mark.value as? String, "Not a favourite")
        openSettings(app)
        reveal(app.buttons["diagnostics"], in: app).tap()
        let pending = app.descendants(matching: .any)["pending-favourite"].firstMatch
        XCTAssertTrue(reveal(pending, in: app).exists)
        XCTAssertTrue(pending.label.contains("Frédéric Chopin"), pending.label)
        snap(app, "11a-pending-favourites")

        // Two choices for one person wait as one: the newest. The offline send of a pull keeps it waiting.
        let rows = app.descendants(matching: .any).matching(identifier: "pending-favourite")
        XCTAssertEqual(rows.count, 1)
        XCTAssertTrue(
            [pending.label, pending.value as? String ?? ""].joined().contains("Not a favourite"), pending.label)
        bring(app.staticTexts["page-heading"].firstMatch) { app.swipeDown() }
        pull(app)
        let checked = app.descendants(matching: .any)["opensubsonic"].firstMatch
        XCTAssertTrue(checked.waitUntilExists(timeout: 20), "Diagnostics lost the server after the pull")
        XCTAssertTrue(reveal(pending, in: app).exists)
        XCTAssertEqual(rows.count, 1)
        snap(app, "11b-pending-after-pull")
    }

    /// Offline, with only the Mendelssohn concerto on this iPhone, every other row dims and says why.
    @MainActor
    func testOfflineRowsDim() throws {
        let app = try launchAndConnect(arguments: ["-foregroundDownloads"])
        composer(app, "Felix Mendelssohn").tap()
        let localWork = app.buttons.matching(identifier: "work").firstMatch
        XCTAssertTrue(localWork.waitUntilExists(timeout: 10))
        tapVisible(localWork, in: app)
        let localRecording = app.buttons.matching(identifier: "recording").firstMatch
        XCTAssertTrue(localRecording.waitUntilExists(timeout: 10))
        // The row menu can prepare the download without the simulator's stalled bar menu animation.
        let download = menuItem(app, "Download")
        pressForMenu(localRecording, in: app, until: download, "The recording row offers no download")
        download.tap()
        XCTAssertTrue(download.waitUntilGone(timeout: 10), "The download choice did not close the menu")
        let tags = menuItem(app, "Tags and Grouping")
        let remove = menuItem(app, "Remove Download")
        let downloaded = eventually(timeout: 30) {
            pressForMenu(localRecording, in: app, until: tags, "The recording row menu did not open")
            let finished = remove.exists
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08)).tap()
            XCTAssertTrue(tags.waitUntilGone(timeout: 5), "The row menu stays open")
            return finished
        }
        XCTAssertTrue(downloaded, "The download did not finish")

        // The defaults read the arguments, so Stay Offline holds for this launch only.
        app.terminate()
        app.launchArguments = ["-hideTips", "-\(Setting.staysOffline.rawValue)", "YES"] + Self.settledLookups
        app.launch()
        let missing = NSPredicate(format: "label CONTAINS %@", "Not on this iPhone")
        let cards = app.descendants(matching: .any).matching(identifier: "library-card")
        XCTAssertTrue(cards.matching(missing).firstMatch.waitUntilExists(timeout: 30), "No card says why it is dim")
        snap(app, "43a-offline-library")

        openComposerList(app)
        let local = composer(app, "Felix Mendelssohn")
        XCTAssertTrue(local.waitUntilExists(timeout: 10))
        XCTAssertTrue(
            eventually(timeout: 10) { !(local.value as? String ?? "").contains("Not on this iPhone") },
            "The composer of the download is dim")
        let beethoven = composer(app, "Ludwig van Beethoven")
        XCTAssertTrue((beethoven.value as? String ?? "").hasSuffix("Not on this iPhone"))
        snap(app, "43b-offline-composers")

        composer(app, "Frédéric Chopin").tap()
        let set = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Nocturnes, Op. 9'")).firstMatch
        XCTAssertTrue(set.waitUntilExists(timeout: 10))
        XCTAssertTrue(set.label.hasSuffix("Not on this iPhone"), set.label)
        XCTAssertTrue(waitUntilStill(set), "The page kept moving")
        snap(app, "43c-offline-set")
        back(app)

        beethoven.tap()
        let work = app.buttons.matching(identifier: "work").firstMatch
        XCTAssertTrue(work.waitUntilExists(timeout: 10))
        XCTAssertTrue(work.label.hasSuffix("Not on this iPhone"), work.label)
        // A dimmed row stays tappable.
        work.tap()
        let recording = app.buttons.matching(identifier: "recording").firstMatch
        XCTAssertTrue(recording.waitUntilExists(timeout: 10))
        XCTAssertTrue(recording.label.hasSuffix("Not on this iPhone"), recording.label)
        XCTAssertFalse(app.buttons["play-work"].isEnabled)
        XCTAssertTrue(app.staticTexts["offline-why"].exists)
        snap(app, "43d-offline-work")
        recording.tap()
        XCTAssertTrue(app.buttons["play-recording"].waitUntilExists(timeout: 10))
        XCTAssertFalse(app.buttons["play-recording"].isEnabled)
        XCTAssertTrue(app.staticTexts["offline-why"].exists)
        let movement = app.staticTexts.matching(
            NSPredicate(format: "label BEGINSWITH 'II. Andante con moto' AND label ENDSWITH 'Not on this iPhone'")
        ).firstMatch
        XCTAssertTrue(reveal(movement, in: app).exists, "The movement does not say why it is dim")
        let playMovement = app.buttons.matching(identifier: "play-movement").firstMatch
        XCTAssertTrue(playMovement.exists)
        XCTAssertFalse(playMovement.isEnabled)
        snap(app, "43e-offline-movements")

        openTab(app, "Search")
        let field = app.textFields["search-field"]
        XCTAssertTrue(field.waitUntilExists(timeout: 10))
        field.tap()
        field.typeText("Nissimo\n")
        XCTAssertTrue(app.keyboards.firstMatch.waitUntilGone(timeout: 5), "Search does not close the keyboard")
        let performer = app.buttons.matching(
            NSPredicate(format: "identifier == 'search-person' AND label == 'Pia Nissimo'")
        ).firstMatch
        XCTAssertTrue(reveal(performer, in: app).exists, "Search finds no Pia Nissimo")
        XCTAssertTrue((performer.value as? String ?? "").hasSuffix("Not on this iPhone"))
        snap(app, "43f-offline-search")
        performer.tap()
        let album = app.buttons.matching(identifier: "performer-album").firstMatch
        XCTAssertTrue(reveal(album, in: app).label.hasSuffix("Not on this iPhone"), album.label)
        snap(app, "43g-offline-performer")
    }

    /// The Fifth has two recordings in the fixture, so a hairline lies between their rows.
    @MainActor
    func testRecordingHairline() throws {
        let app = try launchAndConnect()
        composer(app, "Ludwig van Beethoven").tap()
        let work = app.buttons.matching(identifier: "work").firstMatch
        XCTAssertTrue(work.waitUntilExists(timeout: 10))
        work.tap()
        checkRecordingHairline(app)
    }

    /// The page menu lets the listener replace a namesake while the About tab stays open.
    @MainActor
    func testComposerAmongNamesakes() throws {
        let app = try launchAndConnect()
        composer(app, "Ludwig van Beethoven").tap()
        let tabs = app.descendants(matching: .any)["composer-tabs"].firstMatch
        XCTAssertTrue(tabs.waitUntilExists(timeout: 10))
        tabs.buttons["About"].tap()
        let menu = app.buttons["page-menu"]
        XCTAssertTrue(menu.waitUntilExists(timeout: 10))
        menu.tap()
        let choose = app.buttons["Choose Another Person"]
        XCTAssertTrue(choose.waitUntilExists(timeout: 5))
        XCTAssertEqual(choose.label, "Choose Another Person")
        snap(app, "03m-composer-person-menu")
        choose.tap()
        let namesake = app.buttons["person-match-Q12368917"]
        XCTAssertTrue(namesake.waitUntilExists(timeout: 10))
        XCTAssertTrue(app.buttons["person-match-Q255"].isSelected)
        expectSheetCount(app, "person-match") { $0 == "7 results" }
        expectSheetBar(app, "person-match")
        snap(app, "03n-composer-person-sheet")
        namesake.tap()
        XCTAssertTrue(namesake.isSelected)
        snap(app, "03o-composer-person-selected")
        app.buttons["person-match-done"].tap()
        XCTAssertTrue(namesake.waitUntilGone(timeout: 5))
        XCTAssertTrue(tabs.buttons["About"].isSelected)
        XCTAssertFalse(app.buttons["composer-choose-again"].exists)
        menu.tap()
        app.buttons["Choose Another Person"].tap()
        XCTAssertTrue(namesake.waitUntilExists(timeout: 10))
        XCTAssertTrue(namesake.isSelected)
        reveal(app.buttons["person-match-none"], in: app).tap()
        XCTAssertTrue(app.buttons["person-match-none"].isSelected)
        app.buttons["person-match-done"].tap()
        XCTAssertTrue(app.staticTexts["Wikidata has no facts for this composer. Klassik shows your tags."].exists)
    }

    /// Without a network, Choose Person holds the current match only and says what the search needs.
    @MainActor
    func testChoosePersonWithoutNetwork() throws {
        let app = try launchAndConnect()
        composer(app, "Ludwig van Beethoven").tap()
        XCTAssertTrue(app.buttons["page-menu"].waitUntilExists(timeout: 10))
        app.buttons["page-menu"].tap()
        app.buttons["Choose Another Person"].tap()
        XCTAssertTrue(app.buttons["person-match-Q12368917"].waitUntilExists(timeout: 10))
        XCTAssertTrue(app.buttons["person-match-Q255"].isSelected)
        let hint = app.staticTexts["Looking up more people needs the internet."]
        XCTAssertFalse(hint.exists)

        app.terminate()
        app.launchArguments = ["-hideTips", "-noNetwork"] + Self.settledLookups
        app.launch()
        openComposerList(app)
        XCTAssertTrue(composer(app, "Ludwig van Beethoven").waitUntilExists(timeout: 10))
        composer(app, "Ludwig van Beethoven").tap()
        XCTAssertTrue(app.buttons["page-menu"].waitUntilExists(timeout: 10))
        app.buttons["page-menu"].tap()
        app.buttons["Choose Another Person"].tap()
        XCTAssertTrue(hint.waitUntilExists(timeout: 10))
        XCTAssertTrue(app.buttons["person-match-Q255"].isSelected)
        XCTAssertFalse(app.buttons["person-match-Q12368917"].exists)
        XCTAssertTrue(app.buttons["person-match-none"].exists)
        snap(app, "03p-composer-person-no-network")
    }

    /// A performer can replace a wrong match and clear it without closing the chooser.
    @MainActor
    func testPerformerPersonChoice() throws {
        let app = try launchAndConnect(openComposers: false, people: Self.personChoicePeople)
        openTab(app, "Search")
        let field = app.textFields["search-field"]
        XCTAssertTrue(field.waitUntilExists(timeout: 10))
        field.tap()
        field.typeText("Carl Fixture\n")
        let result = app.buttons.matching(identifier: "search-person").firstMatch
        XCTAssertTrue(result.waitUntilExists(timeout: 10))
        result.tap()
        let tabs = app.descendants(matching: .any)["performer-tabs"].firstMatch
        XCTAssertTrue(tabs.waitUntilExists(timeout: 10))
        tabs.buttons["About"].tap()
        app.buttons["page-menu"].tap()
        app.buttons["Choose Another Person"].tap()
        let match = app.buttons["person-match-Q900000002"]
        XCTAssertTrue(match.waitUntilExists(timeout: 10))
        expectSheetBar(app, "person-match")
        snap(app, "06g-performer-person-sheet")
        match.tap()
        XCTAssertTrue(match.isSelected)
        app.buttons["person-match-done"].tap()
        XCTAssertTrue(match.waitUntilGone(timeout: 5))
        XCTAssertTrue(tabs.buttons["About"].isSelected)
        snap(app, "06h-performer-person-changed")
        app.buttons["page-menu"].tap()
        app.buttons["Choose Another Person"].tap()
        XCTAssertTrue(match.waitUntilExists(timeout: 10))
        XCTAssertTrue(match.isSelected)
        app.buttons["person-match-none"].tap()
        XCTAssertTrue(app.buttons["person-match-none"].isSelected)
        app.buttons["person-match-done"].tap()
        XCTAssertTrue(app.staticTexts["Wikidata has no facts for this performer. Klassik shows your tags."].exists)
    }

    /// The fixture holds only the third movement of Brahms's Fourth, so it shows under "Partial works". With the
    /// setting off, it is one of the works again.
    @MainActor
    func testPartialWorks() throws {
        let app = try launchAndConnect()
        reveal(composer(app, "Johannes Brahms"), in: app).tap()
        let partial = heading(app, "Partial works")
        XCTAssertTrue(partial.waitUntilExists(timeout: 10), "The composer page shows no partial works")
        XCTAssertFalse(heading(app, "Works").exists)
        XCTAssertTrue(app.buttons.matching(identifier: "work").firstMatch.exists)
        snap(app, "03h-composer-partial-works")

        openSettings(app)
        let toggle = reveal(app.switches["partial-works"], in: app)
        XCTAssertTrue(toggle.isHittable)
        XCTAssertEqual(toggle.value as? String, "1", "Separate Partial Works is not on by default")
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        XCTAssertEqual(toggle.value as? String, "0")
        snap(app, "08e-partial-works-setting")

        back(app)
        openComposerList(app)
        reveal(composer(app, "Johannes Brahms"), in: app).tap()
        let works = heading(app, "Works")
        XCTAssertTrue(works.waitUntilExists(timeout: 10), "With the setting off, the page shows no Works heading")
        XCTAssertFalse(partial.exists)
        snap(app, "03i-composer-partial-works-off")

        // A reset app keeps its user defaults, so the next test must find the default again.
        openSettings(app)
        let restore = reveal(app.switches["partial-works"], in: app)
        restore.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        XCTAssertEqual(restore.value as? String, "1")
    }

    @MainActor
    private func heading(_ app: XCUIApplication, _ title: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "section-heading")
            .matching(NSPredicate(format: "label BEGINSWITH %@", title + " (")).firstMatch
    }

    /// The work page offers no MusicBrainz confirmation, and the date is plain text.
    /// Ambiguous matches are picked from the sources page, which the status list opens.
    @MainActor
    func testWorkPageHasNoConfirmButton() throws {
        let app = try launchAndConnect()
        reveal(composer(app, "Wolfgang"), in: app).tap()
        let work = app.buttons.matching(identifier: "work").matching(NSPredicate(format: "label CONTAINS 'K. 467'"))
            .firstMatch
        XCTAssertTrue(work.waitUntilExists(timeout: 10))
        work.tap()
        let composed = app.staticTexts["composed"]
        XCTAssertTrue(composed.waitUntilExists(timeout: 30), "The work page shows no composed date")
        XCTAssertTrue(composed.label.contains("composed"), composed.label)
        XCTAssertFalse(app.buttons["composed"].exists, "The composed date is a button")
        XCTAssertFalse(app.buttons["Confirm the MusicBrainz Work"].exists, "The work page has a Confirm button")
        snap(app, "04b-work-plain-date")
    }

    /// About of a work: not looked up yet, then the article that the next start finds.
    @MainActor
    func testWorkAbout() throws {
        let app = try launchAndConnect(people: Self.workArticle(search: "{}"))
        openWorkAbout(app, composer: "Ludwig van Beethoven", work: "Op. 67")
        expectAboutLine(app, "Klassik has not looked this work up yet.")
        snap(app, "04g-work-about-pending")

        app.terminate()
        app.launchArguments = ["-hideTips"] + Self.settledLookups
        app.launchEnvironment["KLASSIK_PERSON_STUB"] = Self.workArticle(
            lead: "The Fifth is a symphony that the fixture tells in one sentence.")
        app.launch()
        openComposerList(app)
        openWorkAbout(app, composer: "Ludwig van Beethoven", work: "Op. 67")
        let text = app.descendants(matching: .any)["work-about"].firstMatch
        XCTAssertTrue(text.waitUntilExists(timeout: 30), "About shows no article")
        let article = app.descendants(matching: .any)["credit-text"].firstMatch
        XCTAssertEqual(article.label, "Text: Wikipedia, CC BY-SA 4.0. Article")
        let match = app.descendants(matching: .any)["credit-match"].firstMatch
        XCTAssertEqual(match.label, "Match: MusicBrainz, CC0. Work ID")
        snap(app, "04h-work-about")
        app.descendants(matching: .any)["work-tabs"].firstMatch.buttons["Recordings"].tap()
        XCTAssertTrue(app.buttons.matching(identifier: "recording").firstMatch.waitUntilExists(timeout: 5))
        XCTAssertFalse(text.exists)
    }

    /// A long lead shows whole, and the credits follow it.
    @MainActor
    func testWorkAboutWithALongLead() throws {
        let paragraph = String(repeating: "The fixture tells the story of the Fifth in many words. ", count: 14)
        let lead = (1...4).map { "\($0). \(paragraph)" }.joined(separator: "\\n") + "The end."
        let app = try launchAndConnect(people: Self.workArticle(lead: lead))
        openWorkAbout(app, composer: "Ludwig van Beethoven", work: "Op. 67")
        let text = app.descendants(matching: .any)["work-about"].firstMatch
        XCTAssertTrue(text.waitUntilExists(timeout: 30), "About shows no article")
        XCTAssertTrue(text.label.hasSuffix("The end."))
        XCTAssertGreaterThan(text.frame.height, app.frame.height, "The lead is cut")
        snap(app, "04i-work-about-long")
        let match = app.descendants(matching: .any)["credit-match"].firstMatch
        XCTAssertTrue(reveal(match, in: app).exists, "No credits follow the lead")
        snap(app, "04j-work-about-long-end")
    }

    /// The Fifth has a MusicBrainz ID in its tags, and no item has it. The concerto has no ID in its tags.
    @MainActor
    func testWorkAboutWithoutAnArticle() throws {
        let app = try launchAndConnect()
        openWorkAbout(app, composer: "Ludwig van Beethoven", work: "Op. 67")
        expectAboutLine(app, "Klassik found no Wikipedia article for this work.")
        snap(app, "04k-work-about-no-article")
        back(app, times: 2)
        openWorkAbout(app, composer: "Wolfgang", work: "K. 467")
        expectAboutLine(app, "The tags give this work no MusicBrainz ID, so Klassik finds no article.")
        snap(app, "04l-work-about-no-id")
    }

    @MainActor
    private func openWorkAbout(_ app: XCUIApplication, composer name: String, work title: String) {
        let person = composer(app, name)
        // A row below the screen exists only after a scroll.
        _ = person.waitUntilExists(timeout: 10)
        reveal(person, in: app).tap()
        let work = app.buttons.matching(identifier: "work").matching(NSPredicate(format: "label CONTAINS %@", title))
            .firstMatch
        XCTAssertTrue(work.waitUntilExists(timeout: 10), "No work \(title)")
        reveal(work, in: app).tap()
        let tabs = app.descendants(matching: .any)["work-tabs"].firstMatch
        XCTAssertTrue(tabs.waitUntilExists(timeout: 10), "The work page shows no tabs")
        tabs.buttons["About"].tap()
        XCTAssertTrue(tabs.buttons["About"].isSelected)
    }

    @MainActor
    private func expectAboutLine(_ app: XCUIApplication, _ text: String) {
        let line = app.staticTexts["work-about-line"]
        XCTAssertTrue(line.waitUntilExists(timeout: 10), "About shows no line")
        let reads = eventually(timeout: 30) { line.label == text }
        if !reads {
            let steps = (try? String(contentsOfFile: Self.articleTrace, encoding: .utf8)) ?? "none"
            print("Steps of the article lookup until \(Date.now.timeIntervalSince1970):\n\(steps)")
        }
        XCTAssertTrue(reads, "About reads \(line.label)")
    }

    /// The empty Search page lists the recent searches, newest first. One search session is one entry; a tap
    /// restores the search, and Clear empties the list.
    @MainActor
    func testRecentSearches() throws {
        let app = try launchAndConnect(openComposers: false)
        openTab(app, "Search")
        let field = app.textFields["search-field"]
        XCTAssertTrue(field.waitUntilExists(timeout: 10))
        let recent = app.buttons.matching(identifier: "search-recent")
        XCTAssertTrue(app.staticTexts["search-hint"].exists)
        XCTAssertFalse(recent.firstMatch.exists)

        // Two commits of one session: Enter, then opening a result.
        field.tap()
        field.typeText("chopin\n")
        let works = app.buttons.matching(identifier: "search-work")
        let four = expectation(for: NSPredicate(format: "count == 4"), evaluatedWith: works)
        XCTAssertEqual(XCTWaiter.wait(for: [four], timeout: 10), .completed)
        reveal(works.firstMatch, in: app).tap()
        XCTAssertTrue(app.buttons.matching(identifier: "recording").firstMatch.waitUntilExists(timeout: 10))
        back(app)
        XCTAssertTrue(works.firstMatch.waitUntilExists(timeout: 10))

        // Leaving the page commits too; a tab then opens a new session.
        openTab(app, "Library")
        openTab(app, "Search")
        XCTAssertTrue(recent.firstMatch.waitUntilExists(timeout: 10))
        XCTAssertEqual(recent.count, 1, "One search session left more than one entry")
        XCTAssertEqual(recent.firstMatch.label, "chopin")
        XCTAssertFalse(app.staticTexts["search-hint"].exists, "The hint shows beside the recent searches")
        field.tap()
        field.typeText("brahms")
        openTab(app, "Library")
        openTab(app, "Search")
        XCTAssertTrue(recent.firstMatch.waitUntilExists(timeout: 10))
        XCTAssertEqual(recent.allElementsBoundByIndex.map(\.label), ["brahms", "chopin"])
        snap(app, "19g-search-recent")

        // A tap restores the search and puts it on top.
        recent.element(boundBy: 1).tap()
        XCTAssertEqual(field.value as? String, "chopin")
        let again = expectation(for: NSPredicate(format: "count == 4"), evaluatedWith: works)
        XCTAssertEqual(XCTWaiter.wait(for: [again], timeout: 10), .completed, "A tap did not restore the search")
        app.buttons["search-clear"].tap()
        XCTAssertTrue(recent.firstMatch.waitUntilExists(timeout: 10))
        XCTAssertEqual(recent.allElementsBoundByIndex.map(\.label), ["chopin", "brahms"])

        app.buttons["search-recent-clear"].tap()
        XCTAssertTrue(app.staticTexts["search-hint"].waitUntilExists(timeout: 10), "Clear left the list")
        XCTAssertFalse(recent.firstMatch.exists)

        // Done on the filters commits. Closing the sheet with Filters does not, so the entry keeps the Romantic term.
        let filters = app.buttons["search-filters"]
        filters.tap()
        XCTAssertTrue(app.buttons["filter-done"].waitUntilExists(timeout: 10))
        app.buttons["Genres"].tap()
        let narrow = app.textFields["filter-narrow"]
        narrow.tap()
        narrow.typeText("roman")
        let romantic = app.buttons.matching(identifier: "filter-term")
            .matching(NSPredicate(format: "label CONTAINS %@", "Romantic")).firstMatch
        XCTAssertTrue(romantic.waitUntilExists(timeout: 5))
        romantic.tap()
        XCTAssertTrue(app.buttons["filter-chip"].waitUntilExists(timeout: 5))
        app.buttons["filter-done"].tap()
        XCTAssertTrue(app.buttons["filter-done"].waitUntilGone(timeout: 5))
        // A search of conditions only shows results, not the recent list.
        XCTAssertTrue(works.firstMatch.waitUntilExists(timeout: 10), "A search of conditions only shows no works")
        XCTAssertFalse(recent.firstMatch.exists, "A search of conditions only shows the recent list")
        filters.tap()
        XCTAssertTrue(app.buttons["filter-chip"].waitUntilExists(timeout: 10))
        app.buttons["filter-chip"].tap()
        XCTAssertTrue(app.buttons["filter-chip"].waitUntilGone(timeout: 5))
        filters.tap()
        XCTAssertTrue(app.buttons["filter-done"].waitUntilGone(timeout: 5))
        XCTAssertTrue(recent.firstMatch.waitUntilExists(timeout: 10), "Done did not commit the search")
        XCTAssertEqual(recent.count, 1)
        XCTAssertTrue(
            recent.firstMatch.label.hasPrefix("Genre Romantic"),
            "The entry does not show its condition: \(recent.firstMatch.label)")
        snap(app, "19h-search-recent-conditions")

        // A tap restores the conditions.
        recent.firstMatch.tap()
        XCTAssertTrue(
            eventually(timeout: 5) { (filters.value as? String) == "1\u{00A0}condition" },
            "A tap did not restore the conditions")
        XCTAssertTrue(works.firstMatch.waitUntilExists(timeout: 10))
        XCTAssertFalse(app.buttons["search-clear"].exists, "A search of conditions only restored a text")

        // The x pill commits and ends the session, so the next search is a new entry.
        app.buttons["search-reset"].tap()
        XCTAssertTrue(recent.firstMatch.waitUntilExists(timeout: 10))
        XCTAssertEqual(recent.count, 1)
        field.tap()
        field.typeText("brahms\n")
        app.buttons["search-reset"].tap()
        XCTAssertTrue(recent.firstMatch.waitUntilExists(timeout: 10))
        XCTAssertEqual(recent.count, 2, "The search after the x pill replaced the entry before it")
        XCTAssertEqual(recent.firstMatch.label, "brahms")
    }
}

/// A recording, the player, the queue and the downloads.
final class PlaybackScreens: ScreensTestCase {
    @MainActor
    func testOfflineDownloadWaitsAndCanBeCancelled() throws {
        let app = try launchAndConnect()
        app.terminate()
        app.launchArguments = ["-hideTips", "-offline.stay", "YES"] + Self.settledLookups
        app.launch()
        openComposerList(app)
        XCTAssertTrue(composer(app, "Felix Mendelssohn").waitUntilExists(timeout: 10))
        composer(app, "Felix Mendelssohn").tap()
        let work = app.buttons.matching(identifier: "work").firstMatch
        XCTAssertTrue(reveal(work, in: app).isHittable)
        work.tap()
        let recording = app.buttons.matching(identifier: "recording").firstMatch
        XCTAssertTrue(reveal(recording, in: app).isHittable)
        recording.tap()
        XCTAssertTrue(app.buttons["play-recording"].waitUntilExists(timeout: 10))
        let download = pageMenuItem(app, "Download")
        XCTAssertTrue(download.isEnabled)
        XCTAssertTrue(download.label.contains("Starts when connected to the server"))
        snap(app, "05za-offline-download-start")
        download.tap()
        let cancel = pageMenuItem(app, "Cancel Download")
        XCTAssertTrue(cancel.isEnabled)
        XCTAssertTrue(cancel.label.contains("Continues when connected to the server"))
        snap(app, "05zb-offline-download-wait")
        cancel.tap()
        XCTAssertTrue(pageMenuItem(app, "Download").isEnabled)
        closeMenu(app)
    }

    @MainActor
    func testOfflineQueueStopLine() throws {
        let app = try launchAndConnect()
        _ = pausedPlayerInLibrary(app)
        composer(app, "Ludwig van Beethoven").tap()
        let work = app.buttons.matching(identifier: "work").firstMatch
        XCTAssertTrue(work.waitUntilExists(timeout: 10))
        work.tap()
        let recording = app.buttons.matching(identifier: "recording").firstMatch
        XCTAssertTrue(recording.waitUntilExists(timeout: 10))
        recording.tap()
        pageMenuItem(app, "Add to Queue").tap()
        openSettings(app)
        reveal(app.buttons["server-connection"], in: app).tap()
        setStayOffline(app, true)
        openPlayer(app)
        let next = reveal(app.buttons["up-next"], in: app)
        XCTAssertTrue(next.label.contains("Not on this iPhone"), next.label)
        snap(app, "08f-offline-next-dimmed")
        tapUpNext(app)
        let line = reveal(app.staticTexts["slow-connection"], in: app)
        XCTAssertTrue(line.waitUntilExists(timeout: 10))
        XCTAssertEqual(line.label, "Not on this iPhone")
        snap(app, "08g-offline-queue-stop")
    }

    @MainActor
    func testOfflineWorkPlaysFirstRecordingOnThisIPhone() throws {
        let app = try launchAndConnect()
        composer(app, "Ludwig van Beethoven").tap()
        let work = app.buttons.matching(identifier: "work").firstMatch
        XCTAssertTrue(work.waitUntilExists(timeout: 10))
        work.tap()
        let recordings = app.buttons.matching(identifier: "recording")
        XCTAssertTrue(recordings.element(boundBy: 1).waitUntilExists(timeout: 10))
        recordings.element(boundBy: 1).tap()
        pageMenuItem(app, "Download").tap()
        XCTAssertTrue(
            eventually(timeout: 30) {
                if pageMenuItem(app, "Remove Download").exists { return true }
                closeMenu(app)
                return false
            }, "The second recording did not download")
        closeMenu(app)

        app.terminate()
        app.launchArguments = ["-hideTips", "-offline.stay", "YES"] + Self.settledLookups
        app.launch()
        openComposerList(app)
        XCTAssertTrue(composer(app, "Ludwig van Beethoven").waitUntilExists(timeout: 10))
        composer(app, "Ludwig van Beethoven").tap()
        XCTAssertTrue(work.waitUntilExists(timeout: 10))
        tapVisible(work, in: app)
        let play = app.buttons["play-work"]
        XCTAssertTrue(play.waitUntilExists(timeout: 10), "No work page after offline relaunch: \(visibleTexts(app))")
        XCTAssertTrue(play.isEnabled)
        XCTAssertFalse(app.staticTexts["offline-why"].exists)
        snap(app, "05z-offline-work-local-recording")
        play.tap()
        pause(app)
        let slot = recordings.element(boundBy: 1).buttons["recording-slot"]
        XCTAssertTrue(slot.waitUntilExists(timeout: 10), "Play did not select the local recording")
        openPlayer(app)
        let player = app.descendants(matching: .any)["player-overlay"].firstMatch
        let conductor = player.descendants(matching: .any)
            .matching(NSPredicate(format: "label == 'Anna Probe'")).firstMatch
        XCTAssertTrue(conductor.waitUntilExists(timeout: 10))
        snap(app, "05z-offline-player-local-recording")
    }

    @MainActor
    func testWholeCoverOnRecordingAndPlayer() throws {
        let app = try launchAndConnect()
        openRecording(app)
        let cover = app.buttons["hero-cover"].firstMatch
        XCTAssertTrue(cover.waitUntilExists(timeout: 15))
        cover.tap()
        let whole = app.descendants(matching: .any)["whole-picture"].firstMatch
        XCTAssertTrue(whole.waitUntilExists(timeout: 5))
        let image = app.images["Cover"].firstMatch
        XCTAssertTrue(image.exists)
        XCTAssertEqual(image.frame.width, app.frame.width, accuracy: 1)
        snap(app, "05u-recording-whole-cover")
        app.buttons["whole-picture-close"].tap()
        XCTAssertTrue(whole.waitUntilGone(timeout: 5))
        XCTAssertTrue(cover.isHittable)

        playPaused(app)
        openPlayer(app)
        let player = app.descendants(matching: .any)["player-overlay"].firstMatch
        app.buttons["mini-player-pause"].tap()
        XCTAssertEqual(app.buttons["mini-player-pause"].label, "Pause")
        player.buttons["hero-cover"].firstMatch.tap()
        XCTAssertTrue(whole.waitUntilExists(timeout: 5))
        snap(app, "05v-player-whole-cover")
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4))
        drag(until: !whole.exists) {
            from.press(
                forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9)))
        }
        XCTAssertTrue(whole.waitUntilGone(timeout: 5))
        XCTAssertTrue(app.buttons["player-handle"].isHittable)
        XCTAssertEqual(app.buttons["mini-player-pause"].label, "Pause")
    }

    @MainActor
    func testWholeCoverOnAlbum() throws {
        let app = try launchAndConnect()
        openClassicalAlbums(app)
        let album = app.buttons.matching(identifier: "album")
            .matching(NSPredicate(format: "label CONTAINS %@", "Mendelssohn: Violin Concerto")).firstMatch
        XCTAssertTrue(reveal(album, in: app).isHittable)
        album.tap()
        let cover = app.buttons["hero-cover"].firstMatch
        XCTAssertTrue(cover.waitUntilExists(timeout: 15))
        cover.tap()
        let whole = app.descendants(matching: .any)["whole-picture"].firstMatch
        XCTAssertTrue(whole.waitUntilExists(timeout: 5))
        snap(app, "05w-album-whole-cover")
        app.buttons["whole-picture-close"].tap()
        XCTAssertTrue(whole.waitUntilGone(timeout: 5))
        XCTAssertTrue(app.buttons["play-recording"].isHittable)
    }

    @MainActor
    private func seekPopup(_ side: String, _ share: String, dark: Bool = false) throws -> XCUIApplication {
        let arguments = ["-\(timelineSideKey)", side, "-pinScrub", share] + (dark ? ["-darkRoom"] : [])
        let app = try launchAndConnect(arguments: arguments)
        _ = pausedPlayerInLibrary(app)
        XCTAssertTrue(timeline(app).exists)
        return app
    }

    /// Pinned seeks keep the popup visible for captures at both clamps and between them.
    @MainActor
    func testSeekPopupAtTimelineEdgesAndMiddle() throws {
        var app = try seekPopup("right", "0")
        snap(app, "05s-seek-popup-right-top-light")
        app = try seekPopup("right", "0.5")
        snap(app, "05s-seek-popup-right-middle-light")
        app = try seekPopup("right", "1")
        snap(app, "05s-seek-popup-right-bottom-light")
        app = try seekPopup("left", "0")
        snap(app, "05s-seek-popup-left-top-light")
        app = try seekPopup("left", "0.5")
        snap(app, "05s-seek-popup-left-middle-light")
        app = try seekPopup("left", "1")
        snap(app, "05s-seek-popup-left-bottom-light")
        app = try seekPopup("right", "0", dark: true)
        snap(app, "05s-seek-popup-right-top-dark")
        app = try seekPopup("right", "0.5", dark: true)
        snap(app, "05s-seek-popup-right-middle-dark")
        app = try seekPopup("right", "1", dark: true)
        snap(app, "05s-seek-popup-right-bottom-dark")
        app = try seekPopup("left", "0", dark: true)
        snap(app, "05s-seek-popup-left-top-dark")
        app = try seekPopup("left", "0.5", dark: true)
        snap(app, "05s-seek-popup-left-middle-dark")
        app = try seekPopup("left", "1", dark: true)
        snap(app, "05s-seek-popup-left-bottom-dark")
    }

    /// Music that arrives far below its bitrate shows the slow-connection line in place of the times (ADR 0060).
    @MainActor
    func testSlowConnectionLine() throws {
        let app = try launchAndConnect(arguments: ["-slowMusic"])
        openRecording(app)
        startPlaying(app)
        openPlayer(app)
        let line = app.staticTexts["slow-connection"]
        XCTAssertTrue(line.waitUntilExists(timeout: 20), "No slow-connection line while the music trickles in")
        snap(app, "07s-slow-connection")
    }

    /// Show Audio Quality adds one line under the playback bar. Commas separate its fields.
    @MainActor
    func testAudioQualityLine() throws {
        let app = try launchAndConnect()
        openSettings(app)
        let setting = reveal(app.switches["audio-quality-setting"], in: app)
        setting.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        XCTAssertTrue(
            eventually(timeout: 5) { setting.value as? String == "1" }, "Show Audio Quality did not turn on")
        back(app)
        openComposerList(app)
        openRecording(app)
        startPlaying(app)
        openPlayer(app)
        let line = app.staticTexts["audio-quality"]
        XCTAssertTrue(line.waitUntilExists(timeout: 20), "No quality line under the playback bar")
        XCTAssertTrue(
            eventually(timeout: 10) { line.label.contains(", output ") }, "No output rate in the line: \(line.label)")
        XCTAssertFalse(line.label.contains("·"), "The line separates fields with a middle dot: \(line.label)")
        XCTAssertTrue(line.label.contains(" kbit/s"), "No bit rate in the line: \(line.label)")
        snap(app, "07t-audio-quality")
    }

    /// The quiet spell returns to the playing row after the listener scrolls away.
    @MainActor
    func testPlayerFollowsAfterQuietSpell() throws {
        let app = try launchAndConnect()
        openRecording(app)
        playPaused(app)
        openPlayer(app)
        let overlay = app.descendants(matching: .any)["player-overlay"].firstMatch
        let position = overlay.sliders["position"].firstMatch
        let appWidth = app.frame.width
        let appHeight = app.frame.height
        // Opening the overlay shows its hero for eight seconds. A downward drag there only bounces at the top.
        XCTAssertTrue(
            eventually(timeout: 20) {
                position.exists && position.frame.maxY < appHeight * 0.6
            }, "The player did not first follow the playing row")
        XCTAssertTrue(waitUntilStill(position), "The initial follow did not settle")
        // Screen reads avoid accessibility queries that can wait beyond the whole quiet spell.
        let bar = position.frame
        let sample = { (name: String) -> ScreenPixels? in
            let screenshot = XCUIScreen.main.screenshot()
            let attachment = XCTAttachment(screenshot: screenshot)
            attachment.name = name
            attachment.lifetime = .keepAlways
            self.add(attachment)
            return ScreenPixels(screenshot, width: appWidth)
        }
        let reference = try XCTUnwrap(sample("follow-reference"))
        let band = CGRect(x: bar.minX + bar.width * 0.1, y: bar.midY - 12, width: bar.width * 0.8, height: 24)
        let rowY = { () -> CGFloat? in
            sample("follow-sample")?.matchingY(of: band, in: reference)
        }
        // Short slow drags below the hero touch the page without the pull that closes the player, as a system
        // sheet closes. A drag that starts in the hero moves the player instead.
        let row = overlay.descendants(matching: .any)["movement"].firstMatch
        XCTAssertTrue(row.waitUntilExists(timeout: 10), "No row to start the drag on")
        let from = rowTopInset(of: row)
        let to = from.withOffset(CGVector(dx: 0, dy: 0.1 * app.frame.height))
        for _ in 0..<2 { from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.2) }
        let still = Date()
        let low = try XCTUnwrap(rowY(), "Cannot locate the position bar after scrolling")
        XCTAssertGreaterThan(low - band.minY, 40, "The drag did not scroll the page away from the playing row")
        var returnedAt: TimeInterval?
        // A stalled runner can spend the whole window on three screen reads, and the app stalls with it. Wall time
        // alone then says nothing about the app, so the window also needs enough reads, up to a minute.
        let deadline = still.addingTimeInterval(15)
        let limit = still.addingTimeInterval(60)
        var reads = 0
        while Date() < deadline || (reads < 20 && Date() < limit) {
            reads += 1
            let sampledAt = Date().timeIntervalSince(still)
            if let y = rowY(), y < low - 40 {
                returnedAt = sampledAt
                break
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        XCTAssertNotNil(returnedAt, "The player never returned after its quiet spell, in \(reads) screen reads")
        if let returnedAt {
            XCTAssertGreaterThan(returnedAt, 7, "The player followed before eight quiet seconds")
        }
        XCTAssertTrue(app.buttons["player-handle"].exists, "A short drag at the top closed the player")
        snap(app, "05d-player-follow")
    }

    /// A drag up from the cover scrolls the page. It does not move the player.
    @MainActor
    func testUpwardDragOnTheCoverScrolls() throws {
        let app = try launchAndConnect()
        openRecording(app)
        playPaused(app)
        openPlayer(app)
        let cover = app.descendants(matching: .any)["hero-cover"].firstMatch
        XCTAssertTrue(cover.waitUntilExists(timeout: 10))
        let handle = app.buttons["player-handle"]
        let top = cover.frame.minY
        let handleTop = handle.frame.minY
        let from = cover.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        from.press(
            forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: 0, dy: -0.25 * app.frame.height)),
            withVelocity: .slow, thenHoldForDuration: 0.2)
        XCTAssertTrue(
            eventually(timeout: 5) { cover.frame.minY < top - 40 },
            "An upward drag on the cover did not scroll the page: cover at \(cover.frame.minY), was \(top)")
        XCTAssertEqual(handle.frame.minY, handleTop, accuracy: 2, "An upward drag moved the player")
    }

    @MainActor
    func testOverlayOpensAndSlidesDown() throws {
        let app = try launchAndConnect()
        openRecording(app)
        playPaused(app)
        let show = app.buttons["show-player"]
        XCTAssertTrue(show.waitUntilExists(timeout: 10), "The playing page does not offer the player")
        let before = show.frame
        checkTabAndCoverFrames(app, side: .right)
        snap(app, "16-pill-right")
        let pill = app.descendants(matching: .any)["mini-player"].firstMatch
        let pillBefore = pillFrame(pill)
        openPlayer(app)
        XCTAssertEqual(pillFrame(pill), pillBefore, "Opening the overlay moved the pill")
        XCTAssertTrue(app.buttons["mini-player-cover"].isHittable)
        for name in ["Library", "Chronology", "Search"] { XCTAssertTrue(tab(app, name).isHittable) }
        checkTabAndCoverFrames(app, side: .right)
        snap(app, "16a-overlay-right")
        // Where the player stands when it is open. A drag that closed it must not change where it stands next.
        let handle = app.buttons["player-handle"]
        let standing = handle.frame.minY
        dragPlayerDown(app, from: app.buttons["player-handle"])
        XCTAssertTrue(show.waitUntilExists(timeout: 10))
        XCTAssertEqual(show.frame.minY, before.minY, accuracy: 2, "The underlying page scrolled")
        snap(app, "16b-overlay-dismissed")

        // The content at the top also accepts a downward drag, like a system sheet.
        openPlayer(app)
        XCTAssertEqual(handle.frame.minY, standing, accuracy: 1, "The player did not open to its top")
        let overlay = app.descendants(matching: .any)["player-overlay"].firstMatch
        XCTAssertTrue(overlay.exists)
        let start = overlay.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35))
        drag(until: !handle.exists) {
            start.press(
                forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.85)),
                withVelocity: .fast, thenHoldForDuration: 0)
        }
        expectPlayerClosed(app)
        XCTAssertTrue(app.buttons["show-player"].waitUntilExists(timeout: 10))

        openPlayer(app)
        XCTAssertEqual(handle.frame.minY, standing, accuracy: 1, "The player did not open to its top")
        let endsHere = reveal(app.descendants(matching: .any)["up-next-end"].firstMatch, in: app)
        XCTAssertTrue(endsHere.exists, "The player does not say where the queue ends")
        XCTAssertFalse(app.descendants(matching: .any)["up-next"].firstMatch.exists, "A next row without a next item")
        snap(app, "08e-queue-ends-here")
    }

    /// The pixels of the strip above a pulled player, read inside a held drag.
    private final class StripSample: @unchecked Sendable {
        var ink: Int?
        var top: CGFloat = 0
        var screenshot: XCUIScreenshot?
        /// One line per timer tick: the overlay top and what the pixel read returned.
        var ticks: [String] = []
    }

    /// While a finger holds the player pulled down, the page behind shows in the strip above it. An opaque layer
    /// behind the player fills that strip with one colour. The timer fires inside the held drag: the gesture call
    /// spins the main run loop while it waits.
    @MainActor
    func testPulledPlayerShowsThePageBehind() throws {
        let app = try launchAndConnect()
        openRecording(app)
        playPaused(app)
        openPlayer(app)
        let handle = app.buttons["player-handle"]
        XCTAssertTrue(handle.waitUntilExists(timeout: 10))
        pullPlayer(
            app, from: handle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)),
            to: CGVector(dx: 0.5, dy: 0.45), picture: "player-pulled-by-handle")
        expectPlayerClosed(app)
    }

    /// Pulls the player down and holds it there. The page behind must show in the strip above the player. The first
    /// `scrolled` points of the way bring the page to its top.
    @MainActor
    private func pullPlayer(
        _ app: XCUIApplication, from start: XCUICoordinate, to end: CGVector, scrolled: CGFloat = 0, picture: String,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        // The player's top edge follows the finger, and an element query inside a held gesture reads no frame.
        let top = app.frame.height * end.dy - start.screenPoint.y - scrolled
        let width = app.frame.width
        let strip = StripSample()
        let clock = Date()
        let timer = Timer(timeInterval: 0.5, repeats: true) { _ in
            MainActor.assumeIsolated {
                // The drag takes about 1.5 s to reach the finger's end point; the hold lasts 3 s after it.
                let elapsed = Date().timeIntervalSince(clock)
                let screenshot = elapsed > 2.5 && top > 120 && strip.ink == nil ? app.screenshot() : nil
                let pixels = screenshot.flatMap { ScreenPixels($0, width: width) }
                strip.ticks.append("t=\(String(format: "%.1f", elapsed)) top=\(top) pixels=\(pixels != nil)")
                guard strip.ink == nil, let screenshot, let pixels else { return }
                strip.screenshot = screenshot
                // Below the status bar and above the player. Each row's ground is the pixel at the left edge.
                let rows = stride(from: Int(70 * pixels.scale), to: Int((top - 4) * pixels.scale), by: 2)
                let right = Int((width - 8) * pixels.scale)
                let columns = Array(stride(from: Int(8 * pixels.scale), to: right, by: 2))
                var ink = 0
                for y in rows {
                    ink += columns.filter { pixels.differs($0, y, from: 2) }.count
                }
                strip.ink = ink
                strip.top = top
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        start.press(
            forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: end), withVelocity: .slow,
            thenHoldForDuration: 3)
        timer.invalidate()
        // The block of the timer is `@Sendable`, so it cannot use the test case.
        if let screenshot = strip.screenshot {
            let attachment = XCTAttachment(screenshot: screenshot)
            attachment.name = picture
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        XCTAssertNotNil(
            strip.ink,
            "The player was not pulled down while the finger held it. Ticks: \(strip.ticks.joined(separator: "; "))",
            file: file, line: line)
        XCTAssertGreaterThan(
            strip.ink ?? 0, 50,
            "The strip above the pulled player (top at \(strip.top)) is one flat colour, not the page",
            file: file, line: line)
    }

    /// A drag down that starts on a row moves the player with the finger when the page is at its top. The page must
    /// not take the pull and close the player only when the finger lifts.
    @MainActor
    func testPullPastTopFromARowClosesThePlayer() throws {
        let app = try launchAndConnect()
        openRecording(app)
        playPaused(app)
        openPlayer(app)
        // The page below the player has the same cover and rows, and its elements come first in the tree. A drag
        // aimed at them lands on the player's cover, so every lookup stays inside the player.
        let player = app.descendants(matching: .any)["player-overlay"].firstMatch
        let cover = player.descendants(matching: .any)["hero-cover"].firstMatch
        let row = player.descendants(matching: .any)["movement"].firstMatch
        XCTAssertTrue(cover.waitUntilExists(timeout: 10))
        XCTAssertTrue(eventually(timeout: 12) { row.exists && row.isHittable }, "No row to start the drag on")
        XCTAssertGreaterThan(row.frame.minY, cover.frame.maxY, "The row is not below the cover")
        // The player opens with the page scrolled to its playing row, and only a pull that starts at the top closes
        // it. Short slow drags down bring the page to the top. Each one pulls less than the 120 points that close the
        // player, so none of them closes it. The page is at the top when a drag no longer moves the cover.
        let handle = app.buttons["player-handle"]
        var atTop = false
        for _ in 0..<12 where !atTop {
            let before = cover.frame.minY
            let from = rowTopInset(of: row)
            from.press(
                forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: 0, dy: 90)), withVelocity: .slow,
                thenHoldForDuration: 0.2)
            var last = CGFloat.infinity
            XCTAssertTrue(
                eventually(timeout: 8) {
                    defer { last = cover.frame.minY }
                    return abs(cover.frame.minY - last) < 1
                }, "The page did not settle")
            atTop = abs(cover.frame.minY - before) < 1
        }
        XCTAssertTrue(atTop, "The page did not reach its top")
        XCTAssertTrue(handle.exists, "A short drag closed the player")
        XCTAssertGreaterThan(row.frame.minY, cover.frame.maxY, "The row is not below the cover")
        snap(app, "05e-pull-from-row")
        pullPlayer(
            app, from: rowTopInset(of: row), to: CGVector(dx: 0.9, dy: 0.95), picture: "player-pulled-by-row")
        let closed = app.buttons["player-handle"].waitUntilGone(timeout: 10)
        snap(app, "05f-pull-from-row-after")
        XCTAssertTrue(closed, "A pull past the top from a row did not close the player")
        XCTAssertTrue(app.buttons["show-player"].waitUntilExists(timeout: 10))
    }

    /// One drag down from a row of a scrolled page brings the page to its top and then moves the player. XCUITest draws
    /// one line for a touch, so the way back up is in PlayerSheetTests.
    @MainActor
    func testOneDragScrollsThePageAndThenPullsThePlayer() throws {
        let app = try launchAndConnect()
        openRecording(app)
        playPaused(app)
        openPlayer(app)
        let player = app.descendants(matching: .any)["player-overlay"].firstMatch
        let cover = player.descendants(matching: .any)["hero-cover"].firstMatch
        let row = player.descendants(matching: .any)["movement"].firstMatch
        XCTAssertTrue(cover.waitUntilExists(timeout: 10))
        XCTAssertTrue(row.waitUntilExists(timeout: 10), "No row to start the drag on")
        // The player shows its header for one quiet spell, so the page is at its top.
        let top = cover.frame.minY
        let from = rowTopInset(of: row)
        from.press(
            forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: 0, dy: -80)), withVelocity: .slow,
            thenHoldForDuration: 0.2)
        let scrolled = top - cover.frame.minY
        XCTAssertGreaterThan(scrolled, 20, "The drag up did not scroll the page")
        pullPlayer(
            app, from: rowTopInset(of: row), to: CGVector(dx: 0.9, dy: 0.95), scrolled: scrolled,
            picture: "player-pulled-after-scroll")
        expectPlayerClosed(app)
    }

    /// The position bar keeps its touch: a scrub that runs far down at the top of the page moves neither the page nor
    /// the player.
    @MainActor
    func testDownwardScrubKeepsThePlayer() throws {
        let app = try launchAndConnect()
        openRecording(app)
        playPaused(app)
        openPlayer(app)
        let handle = app.buttons["player-handle"]
        let standing = handle.frame.minY
        let position = app.sliders["position"]
        XCTAssertTrue(position.waitUntilExists(timeout: 10))
        let beginning = position.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.5))
        beginning.tap()
        let start = Self.seconds(position.value as? String ?? "")
        // Longer than the 120 points that close the player.
        beginning.press(
            forDuration: 0.05,
            thenDragTo: beginning.withOffset(CGVector(dx: position.frame.width * 0.7, dy: 200)), withVelocity: .slow,
            thenHoldForDuration: 0.2)
        let landed = Self.seconds(position.value as? String ?? "")
        XCTAssertGreaterThan(landed, start, "The scrub did not reach the position bar")
        XCTAssertFalse(handle.waitUntilGone(timeout: 2), "The scrub closed the player")
        XCTAssertEqual(handle.frame.minY, standing, accuracy: 1, "The scrub moved the player")
    }

    /// The top inset of the playing row, above its title and right of centre. The touch area of the position bar
    /// reaches over the whole title line, and a drag there scrubs the position and never scrolls the page. The
    /// inset holds no control, so a drag from here goes to the page scroll.
    @MainActor
    func rowTopInset(of row: XCUIElement) -> XCUICoordinate {
        row.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0)).withOffset(CGVector(dx: 0, dy: -8))
    }

    /// Touches the rows once and waits until the quiet-spell return that follows is over and the bar stands still.
    /// A tap after it cannot meet the return mid-move. The touch is a drag up: a drag down that starts at the top of
    /// the page closes the player by design. The touch fixes when the spell starts, so the wait is the spell
    /// (QuietSpell.length, 8 s), one follow tick of 1 s, and the glide. testPlayerFollowsAfterQuietSpell proves the
    /// follow itself.
    @MainActor
    func awaitQuietSpellReturn(
        _ app: XCUIApplication, bar position: XCUIElement, file: StaticString = #filePath, line: UInt = #line
    ) -> Bool {
        let movement = app.descendants(matching: .any)["player-overlay"].firstMatch
            .descendants(matching: .any)["movement"].firstMatch
        let from = rowTopInset(of: movement)
        from.press(
            forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: 0, dy: -0.1 * app.frame.height)),
            withVelocity: .slow, thenHoldForDuration: 0.2)
        // The spell starts when the rows stand still after the touch.
        guard waitUntilStill(position) else {
            let frame = position.frame
            logPlayerState(app, phase: "after touch")
            XCTFail("The position bar did not settle after the touch: \(frame)", file: file, line: line)
            return false
        }
        let returnOver = Date().addingTimeInterval(10.5)
        _ = eventually(timeout: 12) { Date() >= returnOver }
        guard waitUntilStill(position) else {
            let frame = position.frame
            logPlayerState(app, phase: "after quiet-spell return")
            XCTFail(
                "The position bar did not settle after its quiet-spell return: \(frame)", file: file,
                line: line)
            return false
        }
        return true
    }

    /// Compare the visible page with the accessibility frames, even if the application tree has no children.
    @MainActor
    private func logPlayerState(_ app: XCUIApplication, phase: String) {
        let start = Date()
        snap(app, "Player failure \(phase) before queries")
        print("Player tree \(phase) at \(Date().timeIntervalSince(start))s:\n\(app.debugDescription)")
        for id in ["player-overlay", "movement", "position", "timeline", "mini-player", "tab-row"] {
            let began = Date().timeIntervalSince(start)
            let element = app.descendants(matching: .any)[id].firstMatch
            let state = element.exists ? element.debugDescription : "missing"
            print("Player \(id) at \(began)–\(Date().timeIntervalSince(start))s:\n\(state)")
        }
        print("Player screenshot \(phase) at \(Date().timeIntervalSince(start))s")
        snap(app, "Player failure \(phase) after queries")
    }

    /// Taps the row of the next queue item, which ends the page. The player scrolls back to the playing row after a
    /// quiet spell (QuietSpell.length, 8 s). On a slow runner the checks and the screenshot of the row outlast that
    /// spell. The row then lies under the tab row, or leaves the list when the page is longer. A swipe to the end of
    /// the page starts a new spell, and only one frame read comes between the swipe and the tap.
    @MainActor
    func tapUpNext(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let next = app.descendants(matching: .any).matching(identifier: "up-next").firstMatch
        // The swipe starts below the position bar, where a drag would scrub.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.78))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2)))
        guard next.waitUntilExists(timeout: 3) else {
            return XCTFail("The end of the player shows no next item", file: file, line: line)
        }
        let frame = next.frame
        app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: frame.midX - app.frame.minX, dy: frame.midY - app.frame.minY)).tap()
    }

    /// A drag down from the cover of the player moves the whole player, and a fling closes it.
    @MainActor
    func testHeadingDragClosesThePlayer() throws {
        let app = try launchAndConnect()
        openRecording(app)
        playPaused(app)
        openPlayer(app)
        let cover = app.descendants(matching: .any)["hero-cover"].firstMatch
        XCTAssertTrue(cover.waitUntilExists(timeout: 10))
        dragPlayerDown(app, from: cover)
        XCTAssertTrue(app.buttons["show-player"].waitUntilExists(timeout: 10))
    }

    /// A drag down that starts on the performer names closes the player like a drag from the cover. The names are links,
    /// so the drag starts on them.
    @MainActor
    func testSubtitleDragClosesThePlayer() throws {
        let app = try launchAndConnect()
        openRecording(app)
        playPaused(app)
        openPlayer(app)
        // The page below the player has the same ids and comes first in the tree, so the lookup stays inside the player.
        let player = app.descendants(matching: .any)["player-overlay"].firstMatch
        let cover = player.descendants(matching: .any)["hero-cover"].firstMatch
        let names = player.descendants(matching: .any)["hero-roles"].firstMatch
        XCTAssertTrue(cover.waitUntilExists(timeout: 10))
        XCTAssertTrue(eventually(timeout: 12) { names.exists && names.isHittable }, "The names are not on screen")
        XCTAssertGreaterThan(names.frame.minY, cover.frame.maxY, "The names are not below the cover")
        dragPlayerDown(app, from: names)
        XCTAssertTrue(app.buttons["show-player"].waitUntilExists(timeout: 10))
    }

    /// A short drag down from the cover only pulls the player. It springs back to its place.
    @MainActor
    func testShortHeadingDragSpringsBack() throws {
        let app = try launchAndConnect()
        openRecording(app)
        playPaused(app)
        openPlayer(app)
        let handle = app.buttons["player-handle"]
        let before = handle.frame.minY
        let cover = app.descendants(matching: .any)["hero-cover"].firstMatch
        XCTAssertTrue(cover.waitUntilExists(timeout: 10))
        let from = cover.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        from.press(
            forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: 0, dy: 50)), withVelocity: .slow,
            thenHoldForDuration: 0.2)
        XCTAssertTrue(
            eventually(timeout: 5) { abs(handle.frame.minY - before) < 2 },
            "The player did not spring back: handle at \(handle.frame.minY), was \(before)")
        XCTAssertTrue(handle.exists, "A short drag closed the player")
    }

    @MainActor
    func testOverlayOnTheLeft() throws {
        let app = try launchAndConnect(arguments: ["-\(timelineSideKey)", "left"])
        openRecording(app)
        playPaused(app)
        checkTabAndCoverFrames(app, side: .left)
        snap(app, "16c-pill-left")
        let before = pillFrame(app.descendants(matching: .any)["mini-player"].firstMatch)
        openPlayer(app)
        XCTAssertEqual(pillFrame(app.descendants(matching: .any)["mini-player"].firstMatch), before)
        checkTabAndCoverFrames(app, side: .left)
        snap(app, "16d-overlay-left")
        dragPlayerDown(app, from: app.buttons["player-handle"])
    }

    /// Stop closes the player and leaves no end message. On the walk simulator a natural end of the queue
    /// does not arrive reliably, so the unit tests cover it through the same path.
    @MainActor
    func testStopClosesThePlayer() throws {
        let app = try launchAndConnect()
        openRecording(app)
        startPlaying(app)
        openPlayer(app)
        let player = app.descendants(matching: .any)["player-overlay"].firstMatch
        let stop = reveal(player.buttons["Stop"].firstMatch, in: app)
        XCTAssertTrue(stop.exists, "No Stop button in the player")
        stop.tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["mini-player"].firstMatch.waitUntilGone(timeout: 10),
            "Stop did not end the queue")
        expectPlayerClosed(app)
        XCTAssertFalse(app.staticTexts["player-ended"].exists, "An end message shows")
        snap(app, "16e-stop-closes-player")
    }

    @MainActor
    func testOverlayLinkUsesTheUnderlyingStack() throws {
        let app = try launchAndConnect()
        openRecording(app)
        playPaused(app)
        openPlayer(app)
        // The page below the overlay builds the same header, so the query stays inside the overlay. The player opens
        // at its header, before the quiet spell brings the playing row up.
        let overlay = app.descendants(matching: .any)["player-overlay"].firstMatch
        let composer = overlay.links["Felix Mendelssohn"].firstMatch
        XCTAssertTrue(composer.waitUntilExists(timeout: 5), "The composer in the player header is no link")
        composer.tap()
        expectPlayerClosed(app)
        XCTAssertTrue(app.navigationBars["Felix Mendelssohn"].waitUntilExists(timeout: 10))
        back(app)
        XCTAssertTrue(app.buttons["show-player"].waitUntilExists(timeout: 10))
        XCTAssertTrue(tab(app, "Library").isSelected)
    }

    /// Both the underlying tab and another tab must restore their pushed page.
    @MainActor
    func testOverlayLeavesThroughLibraryAndSearch() throws {
        let app = try launchAndConnect()
        openRecording(app)
        playPaused(app)
        back(app)
        XCTAssertTrue(app.buttons.matching(identifier: "recording").firstMatch.waitUntilExists(timeout: 10))
        let libraryHeading = app.navigationBars.firstMatch.identifier
        openPerformer(app, "Carl Fixture")
        XCTAssertTrue(app.navigationBars["Carl Fixture"].waitUntilExists(timeout: 10))
        checkPlayerTabPaths(app, destination: "Search", heading: "Carl Fixture", other: "Library")
        checkPlayerTabPaths(app, destination: "Library", heading: libraryHeading, other: "Search")
    }

    @MainActor
    func testOverlayLeavesThroughChronology() throws {
        let app = try launchAndConnect()
        openRecording(app)
        playPaused(app)
        back(app)
        XCTAssertTrue(app.buttons.matching(identifier: "recording").firstMatch.waitUntilExists(timeout: 10))
        openTab(app, "Chronology")
        XCTAssertTrue(tab(app, "Chronology").isSelected, "Library to Chronology: wrong starting tab")
        // The Chronology opens on the composer of what plays, with that work marked.
        XCTAssertTrue(app.buttons["chronology-name"].waitUntilExists(timeout: 30))
        XCTAssertEqual(app.buttons["chronology-name"].label, "Felix Mendelssohn")
        let work = app.buttons.matching(identifier: "chronology-work").firstMatch
        XCTAssertTrue(waitUntilStill(work, timeout: 30), "The playing work did not settle")
        XCTAssertTrue(work.isSelected, "The row of the playing work is not marked")
        work.tap()
        XCTAssertTrue(app.buttons.matching(identifier: "recording").firstMatch.waitUntilExists(timeout: 10))
        let chronologyHeading = app.navigationBars.firstMatch.identifier
        checkPlayerTabPaths(app, destination: "Chronology", heading: chronologyHeading, other: "Library")
    }

    @MainActor
    private func checkPlayerTabPaths(
        _ app: XCUIApplication, destination: String, heading: String, other: String
    ) {
        for source in [destination, other] {
            let path = "\(source) to \(destination)"
            if !tab(app, source).isSelected { openTab(app, source) }
            XCTAssertTrue(tab(app, source).isSelected, "\(path): wrong starting tab")
            if source == destination {
                XCTAssertTrue(app.navigationBars[heading].waitUntilExists(timeout: 10), "\(path): wrong starting page")
            }
            openPlayer(app)
            XCTAssertTrue(tab(app, source).isSelected, "\(path): wrong tab with player open")
            tab(app, destination).tap()
            XCTAssertTrue(app.buttons["player-handle"].waitUntilGone(timeout: 10), "\(path): player stayed open")
            XCTAssertTrue(tab(app, destination).isSelected, "\(path): wrong destination tab")
            XCTAssertEqual(app.navigationBars.firstMatch.identifier, heading, "\(path): wrong restored page")
        }
    }

    /// Search is the way to a performer page: the results list every performer whose name matches.
    @MainActor
    private func openPerformer(_ app: XCUIApplication, _ name: String) {
        openTab(app, "Search")
        let field = app.textFields["search-field"]
        XCTAssertTrue(field.waitUntilExists(timeout: 10))
        field.tap()
        field.typeText(name + "\n")
        XCTAssertTrue(app.keyboards.firstMatch.waitUntilGone(timeout: 5), "Search does not close the keyboard")
        let person = app.buttons.matching(identifier: "search-person").firstMatch
        XCTAssertTrue(person.waitUntilExists(timeout: 10), "Search finds no \(name)")
        let page = app.navigationBars[name]
        // A tap while the results still settle does not open the row, so the walk taps again.
        for _ in 0..<3 where !page.exists {
            if person.isHittable { person.tap() }
            _ = page.waitUntilExists(timeout: 5)
        }
        XCTAssertTrue(page.exists, "The result did not open \(name)")
    }

    /// Drags the player down until it closes. A pull of more than 120 points closes it, so the drag is long and does not
    /// rely on a fling estimate.
    @MainActor
    private func dragPlayerDown(_ app: XCUIApplication, from element: XCUIElement) {
        let handle = app.buttons["player-handle"]
        drag(until: !handle.exists) {
            element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(
                forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9)))
        }
        expectPlayerClosed(app)
    }

    @MainActor
    func testRecording() throws {
        let app = try launchAndConnect()
        composer(app, "Felix Mendelssohn").tap()
        let work = app.buttons.matching(identifier: "work").firstMatch
        XCTAssertTrue(work.waitUntilExists(timeout: 10))
        snap(app, "03-composer")

        work.tap()
        let recording = app.buttons.matching(identifier: "recording").firstMatch
        XCTAssertTrue(recording.waitUntilExists(timeout: 10))
        // The MusicBrainz pass may still run right after the connect.
        let composed = app.staticTexts.matching(
            NSPredicate(format: "identifier == 'composed' AND label CONTAINS '1844'"))
        XCTAssertTrue(composed.firstMatch.waitUntilExists(timeout: 30), app.staticTexts["composed"].label)
        XCTAssertFalse(app.buttons["composed"].exists, "The composed date is a button")
        snap(app, "04-work")
        checkWorkPage(app)

        recording.tap()
        XCTAssertTrue(app.buttons["play-recording"].waitUntilExists(timeout: 10))
        playPaused(app)
        snap(app, "05-recording")
        openPlayer(app)

        // A paused player moves to the dragged position and stays paused.
        let position = app.sliders["position"]
        XCTAssertTrue(position.waitUntilExists(timeout: 10))
        let beginning = position.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.5))
        let end = position.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5))
        beginning.tap()
        let start = position.value as? String ?? ""
        beginning.press(forDuration: 0.1, thenDragTo: end)
        // Read at once after the lift: a snap-back shows the start until the player arrives at the new place.
        let landed = position.value as? String ?? ""
        XCTAssertNotEqual(landed, start, "The position bar snapped back to the start")
        XCTAssertGreaterThan(Self.seconds(landed), Self.seconds(start))
        // The bar stays where the finger let go: it does not snap back while the movement starts again.
        XCTAssertFalse(eventually(timeout: 2) { position.value as? String != landed }, "The position bar snapped back")
        XCTAssertTrue(app.buttons["Resume"].firstMatch.exists)
        snap(app, "05c-seek")

        // The movements are below the player, and a list creates a row only near the screen.
        // The mark is an image in the row. Not every system puts its label into the label of the row.
        let playing = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Now playing'"))
            .firstMatch
        XCTAssertTrue(reveal(playing, in: app).exists, "No movement shows the playing mark")
        expectMovementPlayEdge(app)
    }

    /// The recording page matches the specimen: the header with linked names and a facts line, then the
    /// rows with no heading and no settings rows. While it plays, only the overlay is the player; the page offers it.
    @MainActor
    func testRecordingPageAndPlayer() throws {
        let app = try launchAndConnect()
        openRecording(app)
        let facts = app.staticTexts["hero-facts"]
        XCTAssertTrue(facts.waitUntilExists(timeout: 10), "The header has no facts line")
        XCTAssertTrue(facts.label.contains("minute"), facts.label)
        let cover = app.descendants(matching: .any)["hero-cover"].firstMatch
        let play = app.buttons["play-recording"]
        XCTAssertGreaterThan(facts.frame.minY, cover.frame.maxY, "The facts are not under the cover")
        XCTAssertGreaterThan(play.frame.minY, facts.frame.maxY, "Play is not under the facts")
        XCTAssertTrue(app.links["Felix Mendelssohn"].firstMatch.exists, "The composer is no link")
        XCTAssertFalse(app.buttons["raw-tags"].exists, "The page shows a settings row")
        XCTAssertFalse(app.buttons["download"].exists, "The page shows a settings row")
        XCTAssertFalse(
            app.descendants(matching: .any).matching(identifier: "section-heading").firstMatch.exists,
            "The rows have a heading")
        XCTAssertTrue(app.buttons["page-menu"].exists, "The page bar has no menu")
        snap(app, "05h-recording-page")

        startPlaying(app)
        pause(app)
        let show = app.buttons["show-player"]
        XCTAssertTrue(show.waitUntilExists(timeout: 10), "The playing page does not offer the player")
        XCTAssertFalse(play.exists, "The playing page still offers Play")
        XCTAssertFalse(app.sliders["position"].exists, "The page shows the playing row of the player")
        // The movement that plays keeps its tint and a round button that resumes it (paused here).
        // The row may lie below the header, and a list builds only the rows near the screen.
        let slot = reveal(app.buttons["movement-slot"], in: app)
        XCTAssertTrue(slot.exists, "The playing movement has no pause button")
        XCTAssertEqual(slot.label, "Resume", "The paused movement does not offer Resume")
        XCTAssertFalse(app.buttons["add-note"].exists, "The page takes a note")
        // Show the player takes its share of the content width, centred between the margins of the timeline.
        let content = app.frame.width - Layout.edge - Layout.timelineEdge
        XCTAssertEqual(show.frame.width, content * Layout.showPlayerShare, accuracy: 2, "Show the player width")
        XCTAssertEqual(
            show.frame.midX, app.frame.minX + Layout.edge + content / 2, accuracy: 2, "Show the player is off centre")
        snap(app, "05i-recording-playing")
        // Resume from the row: while audio plays the same button reads Pause, with the pause icon.
        slot.tap()
        let reads = NSPredicate(format: "label == 'Pause'")
        XCTAssertEqual(
            XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: reads, object: slot)], timeout: 10), .completed,
            "The playing movement offers \(slot.label), not Pause")

        show.tap()
        let handle = app.buttons["player-handle"]
        XCTAssertTrue(
            eventually(timeout: 10) { handle.exists && handle.isHittable }, "Show the player opened nothing")
        let overlay = app.descendants(matching: .any)["player-overlay"].firstMatch
        XCTAssertTrue(reveal(overlay.sliders["position"], in: app).exists, "The player has no playing row")
        XCTAssertFalse(overlay.buttons["show-player"].exists, "The player offers itself")
        snap(app, "05j-player-playing")
        // specimen menu.html, Player: Download and Tags and Grouping of what plays, no queue items.
        let menu = overlay.buttons["page-menu"].firstMatch
        XCTAssertTrue(menu.waitUntilExists(timeout: 5), "The player has no menu")
        menu.tap()
        let download = menuItem(app, "Download")
        _ = download.waitUntilExists(timeout: 5)
        snap(app, "05o-player-menu")
        XCTAssertTrue(download.exists, "The player menu has no Download")
        XCTAssertTrue(menuItem(app, "Tags and Grouping").exists, "The player menu has no Tags and Grouping")
        XCTAssertFalse(menuItem(app, "Play Next").exists, "The player menu has Play Next")
        XCTAssertFalse(menuItem(app, "Add to Queue").exists, "The player menu has Add to Queue")
        expectOrder(app, ["Download", "Tags and Grouping"], "player menu")
        closeMenu(app)
    }

    /// A listening note is written in the playing row, never in a modal. It stays open while the bar scrubs, "End here"
    /// makes a span, and the saved note opens its row once another movement plays.
    @MainActor
    func testListeningNote() throws {
        let app = try launchAndConnect()
        openRecording(app)
        let credits = app.descendants(matching: .any)["hero-roles"].firstMatch
        XCTAssertTrue(credits.waitUntilExists(timeout: 10), "No credit lines to measure")
        let creditRows = credits.staticTexts.allElementsBoundByIndex.map(\.frame).sorted { $0.minY < $1.minY }
        XCTAssertGreaterThanOrEqual(creditRows.count, 2, "Two credit lines are needed to measure their pitch")
        guard creditRows.count >= 2 else { return }
        let creditPitch = creditRows[1].minY - creditRows[0].minY
        playPaused(app)
        openPlayer(app)
        let add = reveal(app.buttons["add-note"], in: app)
        XCTAssertTrue(add.exists, "The playing row offers no note")
        // The playing movement ends with a hairline above the next movement, as every pair of rows does.
        let next = app.buttons.matching(identifier: "play-movement").firstMatch
        XCTAssertTrue(next.exists, "The player shows no movement after the playing one")
        // The row of the control ends below its frame, so the span runs to the middle of the next row. The next row's
        // own rule lies below that middle.
        expectRule(from: add.frame.midY, to: next.frame.midY, in: app, "Hairline under the playing movement")
        let position = app.sliders["position"]
        XCTAssertTrue(position.exists)
        // The bottom of the bar, from the playing mark next to the row title: the room of the note lanes adds to it.
        let playing = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Now playing'"))
            .firstMatch
        let barDrop = { position.frame.maxY - playing.frame.minY }
        let bare = barDrop()
        add.tap()
        let field = noteField(app)
        XCTAssertTrue(field.waitUntilExists(timeout: 10), "Add a note here opened no field")
        XCTAssertGreaterThan(field.frame.minY, position.frame.maxY, "The note field is not in the playing row")
        XCTAssertTrue(app.keyboards.firstMatch.waitUntilExists(timeout: 10), "Add a note here opened no keyboard")
        expectButtonsAboveKeyboard(app)
        // The empty note has the layout of a note with text: the first character moves nothing.
        let drafted = app.staticTexts["note-draft-time"]
        let save = app.buttons["save-note"]
        let emptyGap = save.frame.minY - drafted.frame.minY
        // The field takes focus by itself; the tap makes the walk independent of keyboard timing.
        field.tap()
        dismissKeyboardTip(app)
        field.typeText("T")
        XCTAssertTrue(waitUntilStill(save), "The note kept moving: \(save.frame)")
        XCTAssertEqual(
            save.frame.minY - drafted.frame.minY, emptyGap, accuracy: 1, "The first character moved the note")
        XCTAssertEqual(field.frame.minY, drafted.frame.minY, accuracy: 2, "The time is not in the line of the field")
        field.typeText("heme in the violins")
        snap(app, "41-note-writing")

        // The note stays open while the listener scrubs to find the end.
        let beginning = position.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.5))
        let end = position.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5))
        beginning.press(forDuration: 0.1, thenDragTo: end)
        XCTAssertTrue(field.exists, "A scrub closed the note")
        XCTAssertTrue(app.buttons["start-note"].exists, "A new note has no Start here")
        let marks = reveal(app.buttons["end-note"], in: app)
        // Start, End, Cancel and Save share one row.
        for id in ["start-note", "cancel-note", "save-note"] {
            XCTAssertEqual(
                app.buttons[id].frame.midY, marks.frame.midY, accuracy: 2, "\(id) is not in the row of End here")
        }
        marks.tap()
        let time = app.staticTexts["note-draft-time"]
        XCTAssertTrue(eventually(timeout: 5) { time.label.contains("–") }, "End here made no span: \(time.label)")
        let spanStart = Self.seconds(String(time.label.split(separator: "–")[0]))
        let spanEnd = Self.seconds(String(time.label.split(separator: "–")[1]))
        snap(app, "41a-note-span")
        reveal(app.buttons["save-note"], in: app).tap()
        let saved = app.buttons["note-text"].firstMatch
        XCTAssertTrue(saved.waitUntilExists(timeout: 10), "The saved note does not show")
        XCTAssertTrue(saved.label.contains("Theme in the violins"), saved.label)
        XCTAssertFalse(field.exists, "Save left the note open")
        // The first lane sits in the gap above the bar, so the first note does not move the bar.
        XCTAssertEqual(barDrop(), bare, accuracy: 0.5, "The first note moved the bar")
        snap(app, "41b-note-saved")

        // Two moments at the end of the span stack in lanes above it. The bar keeps room for them below the names.
        for text in ["Horns", "Oboe"] {
            // Save starts a quiet spell. The return scroll can move Add a note here between lookup and tap.
            XCTAssertTrue(app.keyboards.firstMatch.waitUntilGone(timeout: 10), "The keyboard stayed open")
            guard awaitQuietSpellReturn(app, bar: position) else { return }
            reveal(app.buttons["add-note"], in: app).tap()
            XCTAssertTrue(field.waitUntilExists(timeout: 10), "Add a note here opened no field")
            field.tap()
            field.typeText(text)
            reveal(app.buttons["save-note"], in: app).tap()
            XCTAssertTrue(field.waitUntilGone(timeout: 10), "Save left the note open")
        }
        // The last save closes the keyboard, and the page moves while it goes. A tap on a coordinate of the bar
        // that lands mid-move misses the lane and scrubs to the middle of the movement.
        XCTAssertTrue(app.keyboards.firstMatch.waitUntilGone(timeout: 10), "The keyboard stayed open")
        reveal(position, in: app)
        XCTAssertTrue(waitUntilStill(position), "The position bar kept moving: \(position.frame)")
        // The quiet-spell return must be over before any lane tap.
        guard awaitQuietSpellReturn(app, bar: position) else { return }
        // The notes are list rows: the ones under the keyboard or below the screen are not drawn. The scroll stays
        // put, because the lane taps below use the place of the bar. Two notes show the gap.
        XCTAssertTrue(
            eventually(timeout: 10) { app.buttons.matching(identifier: "note-text").count >= 2 },
            "The page shows \(app.buttons.matching(identifier: "note-text").count) of 3 notes")
        // The short notes have the measured pitch of the credit lines, independent of the note layout constant.
        let texts = app.buttons.matching(identifier: "note-text").allElementsBoundByIndex.map(\.frame)
            .sorted { $0.minY < $1.minY }
        for (upper, lower) in zip(texts, texts.dropFirst()) {
            XCTAssertLessThan(upper.height, creditPitch, "The pitch check needs a single-line note")
            XCTAssertEqual(
                lower.minY - upper.minY, creditPitch, accuracy: 1,
                "Single-line notes do not have the measured credit-line pitch")
        }
        // Each lane above the first adds the pitch of one lane (Layout.noteDotTop).
        let pitch: CGFloat = 9
        XCTAssertEqual(barDrop(), bare + 2 * pitch, accuracy: 0.5, "The bar has no room for the third lane")
        snap(app, "41d-note-lanes")

        // A tap at the height of the third lane picks the note under it, the span, and moves to its start. A scrub
        // there would move to the middle of the movement. The frame of the slider reaches 19 pt below the bar, the
        // touch area (Layout.positionBarInset). The bar is 6 pt high, and a third-lane dot centres 2 lanes and 6 pt
        // above its top.
        let touchBelow: CGFloat = 19
        let thirdLane = -(touchBelow + 6 + 2 * pitch + 6)
        let lane = position.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 1))
            .withOffset(CGVector(dx: 0, dy: thirdLane))
        lane.tap()
        XCTAssertTrue(
            eventually(timeout: 5) { abs(Self.seconds(position.value as? String ?? "") - spanStart) <= 1 },
            "A tap on the third lane did not move to the span: \(position.value ?? "")")

        // Both moments sit at the end of the span, where the scrub let go. There a tap on the third lane picks the top
        // moment, not the span that ends below it, and a tap on the span's own lane picks the span.
        let spanEndOnBar = position.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 1))
        spanEndOnBar.withOffset(CGVector(dx: 0, dy: thirdLane)).tap()
        XCTAssertTrue(
            eventually(timeout: 5) { abs(Self.seconds(position.value as? String ?? "") - spanEnd) <= 1 },
            "A tap on the third lane at the span's end did not move to the moment there: \(position.value ?? "")")
        spanEndOnBar.withOffset(CGVector(dx: 0, dy: -(touchBelow + 6 + 6))).tap()
        XCTAssertTrue(
            eventually(timeout: 5) { abs(Self.seconds(position.value as? String ?? "") - spanStart) <= 1 },
            "A tap on the span's end did not move to the span: \(position.value ?? "")")

        // Another movement plays; the row of the note now opens and shows it.
        reveal(app.buttons["Play from here"].firstMatch, in: app).tap()
        pause(app)
        // The tap on Play from here starts a quiet spell, and its return scrolls the new playing row up. The row tap
        // waits until that return is over, or it lands on the row that moves in under it.
        guard awaitQuietSpellReturn(app, bar: position) else { return }
        XCTAssertFalse(app.buttons["note-text"].exists, "A closed row shows its note")
        let first = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'I. Allegro molto appassionato'"))
            .firstMatch
        tapVisible(first, in: app)
        let note = app.buttons["note-time"].firstMatch
        XCTAssertTrue(note.waitUntilExists(timeout: 5), "The row with a note does not open")
        XCTAssertTrue(app.buttons["Resume"].firstMatch.exists, "Opening the row started playback")
        snap(app, "41c-note-row")

        // One note is open at a time, in any row: a tap on the text of a note in this row keeps the draft that
        // is open in the playing row.
        reveal(app.buttons["add-note"], in: app).tap()
        XCTAssertTrue(field.waitUntilExists(timeout: 10), "Add a note here opened no field")
        field.tap()
        field.typeText("Half")
        reveal(app.buttons["note-text"].firstMatch, in: app).tap()
        XCTAssertEqual(
            noteFields(app).count, 1,
            "A tap on a note in another row opened a second note")
        XCTAssertEqual(field.value as? String, "Half", "A tap on a note in another row replaced the open note")
        reveal(app.buttons["cancel-note"], in: app).tap()
        XCTAssertTrue(field.waitUntilGone(timeout: 10), "Cancel left the note open")
        XCTAssertTrue(app.keyboards.firstMatch.waitUntilGone(timeout: 10), "The keyboard stayed open")

        // A tap on its time jumps there and plays.
        reveal(note, in: app).tap()
        let pill = app.buttons["mini-player-pause"]
        XCTAssertTrue(eventually(timeout: 10) { pill.label == "Pause" }, "The note time did not play: \(pill.label)")
        pause(app)
    }

    /// A note edits in place: a tap on its text opens it with its text, "Start here" and "End here" move its times.
    /// A swipe deletes it, and Undo puts it back.
    @MainActor
    func testEditAndDeleteListeningNote() throws {
        let app = try launchAndConnect(arguments: ["-holdUndo"])
        openRecording(app)
        playPaused(app)
        openPlayer(app)
        let field = noteField(app)
        reveal(app.buttons["add-note"], in: app).tap()
        XCTAssertTrue(field.waitUntilExists(timeout: 10), "Add a note here opened no field")
        field.tap()
        dismissKeyboardTip(app)
        field.typeText("Theme")
        reveal(app.buttons["save-note"], in: app).tap()
        let note = app.buttons["note-text"].firstMatch
        XCTAssertTrue(note.waitUntilExists(timeout: 10), "The saved note does not show")
        // Save closes the keyboard and the page moves while it goes: a tap during the move misses the note.
        XCTAssertTrue(app.keyboards.firstMatch.waitUntilGone(timeout: 10), "The keyboard stayed open")
        XCTAssertTrue(waitUntilStill(note), "The note kept moving: \(note.frame)")

        // A tap on the text opens the note with its text and the buttons for its times.
        reveal(note, in: app).tap()
        XCTAssertTrue(field.waitUntilExists(timeout: 10), "A tap on the note opened no field")
        XCTAssertEqual(field.value as? String, "Theme")
        // The keyboard opens with the note, without a tap on the field.
        XCTAssertTrue(app.keyboards.firstMatch.waitUntilExists(timeout: 10), "Editing a note opened no keyboard")
        XCTAssertTrue(app.buttons["start-note"].exists, "The open note has no Start here")
        XCTAssertTrue(app.buttons["end-note"].exists, "The open note has no End here")
        // The four buttons share one size and one baseline.
        let save = app.buttons["save-note"]
        for id in ["start-note", "end-note", "cancel-note"] {
            XCTAssertEqual(
                app.buttons[id].frame.midY, save.frame.midY, accuracy: 1, "\(id) and Save are not in one row")
            XCTAssertEqual(
                app.buttons[id].frame.height, save.frame.height, accuracy: 0.5, "\(id) and Save differ in size")
        }
        expectButtonsAboveKeyboard(app)
        // The field grows with its lines, and the buttons stay above the keyboard.
        let oneLine = field.frame.height
        field.typeText(" in the violins, while the horns hold a long pedal under the whole of the passage")
        XCTAssertTrue(
            eventually(timeout: 5) { field.frame.height > oneLine * 1.5 }, "The field did not grow: \(field.frame)")
        expectButtonsAboveKeyboard(app)
        snap(app, "41g-note-long")
        save.tap()
        XCTAssertTrue(field.waitUntilGone(timeout: 10), "Save left the note open")
        XCTAssertTrue(
            eventually(timeout: 5) { app.buttons["note-text"].firstMatch.label.contains("Theme in the violins") },
            "The edited text does not show")
        XCTAssertEqual(app.buttons.matching(identifier: "note-text").count, 1, "An edit made a second note")
        XCTAssertTrue(app.keyboards.firstMatch.waitUntilGone(timeout: 10), "The keyboard stayed open")
        XCTAssertTrue(waitUntilStill(app.buttons["note-text"].firstMatch), "The note kept moving")
        snap(app, "41e-note-edited")

        // A swipe deletes the note; Undo brings it back.
        let delete = app.buttons["Delete"].firstMatch
        swipeLeft(reveal(app.buttons["note-text"].firstMatch, in: app), until: delete, "The swipe shows no Delete")
        delete.tap()
        XCTAssertTrue(app.buttons["note-text"].firstMatch.waitUntilGone(timeout: 10), "Delete kept the note")
        let undo = app.buttons["undo-note"]
        XCTAssertTrue(undo.waitUntilExists(timeout: 5), "A deleted note offers no Undo")
        snap(app, "41f-note-deleted")
        undo.tap()
        XCTAssertTrue(
            app.buttons["note-text"].firstMatch.waitUntilExists(timeout: 10), "Undo did not bring the note back")
        XCTAssertTrue(
            eventually(timeout: 5) { app.buttons["note-text"].firstMatch.label.contains("Theme in the violins") },
            "Undo restored another text: \(app.buttons["note-text"].firstMatch.label)")
        XCTAssertFalse(undo.exists, "Undo stayed after it ran")

        // Two deletes in a row keep two Undos, latest first.
        reveal(app.buttons["add-note"], in: app).tap()
        XCTAssertTrue(field.waitUntilExists(timeout: 10), "Add a note here opened no field")
        field.tap()
        field.typeText("Second")
        reveal(app.buttons["save-note"], in: app).tap()
        XCTAssertTrue(field.waitUntilGone(timeout: 10), "Save left the note open")
        XCTAssertTrue(app.keyboards.firstMatch.waitUntilGone(timeout: 10), "The keyboard stayed open")
        XCTAssertTrue(
            eventually(timeout: 10) { app.buttons.matching(identifier: "note-text").count == 2 },
            "The page shows \(app.buttons.matching(identifier: "note-text").count) of 2 notes")
        for _ in 0..<2 {
            XCTAssertTrue(waitUntilStill(app.buttons["note-text"].firstMatch), "The note kept moving")
            swipeLeft(reveal(app.buttons["note-text"].firstMatch, in: app), until: delete, "The swipe shows no Delete")
            delete.tap()
        }
        XCTAssertTrue(app.buttons["note-text"].firstMatch.waitUntilGone(timeout: 10), "Delete kept a note")
        undo.tap()
        XCTAssertTrue(
            eventually(timeout: 10) { app.buttons.matching(identifier: "note-text").count == 1 },
            "The first Undo did not bring back one note")
        XCTAssertTrue(undo.exists, "The banner went after one Undo of two")
        undo.tap()
        XCTAssertTrue(
            eventually(timeout: 10) { app.buttons.matching(identifier: "note-text").count == 2 },
            "The second Undo did not bring back the other note")
        XCTAssertTrue(undo.waitUntilGone(timeout: 5), "Undo stayed after both ran")
    }

    /// The range of the open note shows on the bar while the note is written and while it is edited, as an outline of
    /// the size and place of a saved mark. The screens show a moment, a one-second range and a longer range.
    @MainActor
    func testNoteRangeOnTheTimeline() throws {
        let app = try launchAndConnect()
        openRecording(app)
        playPaused(app)
        openPlayer(app)
        let field = noteField(app)
        let position = app.sliders["position"]
        let time = app.staticTexts["note-draft-time"]
        reveal(app.buttons["add-note"], in: app).tap()
        XCTAssertTrue(field.waitUntilExists(timeout: 10), "Add a note here opened no field")
        field.tap()
        dismissKeyboardTip(app)
        field.typeText("Range")
        snap(app, "42-range-new-moment")

        // A range of one second: its caps keep it visible on the bar.
        XCTAssertTrue(markOneSecond(app, position), "No scrub gave a range of one second")
        XCTAssertTrue(eventually(timeout: 5) { Self.oneSecond(time.label) }, "The draft time is \(time.label)")
        snap(app, "42a-range-new-one-second")

        // A longer range.
        let beginning = position.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.5))
        beginning.tap()
        app.buttons["start-note"].tap()
        position.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5)).tap()
        // End here takes the playing time, so a tap that never moved the bar must fail here and not as a lost range.
        let moved = eventually(timeout: 5) { Self.seconds(position.value as? String ?? "") > 60 }
        snap(app, "42b-range-end-place")
        XCTAssertTrue(moved, "The tap did not move the bar: \(position.value ?? "no value"), \(position.frame)")
        reveal(app.buttons["end-note"], in: app).tap()
        XCTAssertTrue(eventually(timeout: 5) { time.label.contains("–") }, "End here made no range: \(time.label)")
        snap(app, "42b-range-new-long")
        reveal(app.buttons["save-note"], in: app).tap()
        let note = app.buttons["note-text"].firstMatch
        XCTAssertTrue(note.waitUntilExists(timeout: 10), "The saved note does not show")
        XCTAssertTrue(app.keyboards.firstMatch.waitUntilGone(timeout: 10), "The keyboard stayed open")
        XCTAssertTrue(waitUntilStill(note), "The note kept moving: \(note.frame)")
        let saved = app.buttons["note-time"].firstMatch.label

        // The saved note opens: its draft mark replaces its saved mark.
        note.tap()
        XCTAssertTrue(field.waitUntilExists(timeout: 10), "A tap on the note opened no field")
        XCTAssertTrue(eventually(timeout: 5) { time.label.contains("–") }, "The open note shows no range")
        snap(app, "42c-range-edit")
        XCTAssertTrue(markOneSecond(app, position), "No scrub gave a range of one second")
        XCTAssertTrue(eventually(timeout: 5) { Self.oneSecond(time.label) }, "The draft time is \(time.label)")
        snap(app, "42d-range-edit-one-second")

        // Cancel restores the saved range.
        reveal(app.buttons["cancel-note"], in: app).tap()
        XCTAssertTrue(field.waitUntilGone(timeout: 10), "Cancel left the note open")
        XCTAssertTrue(app.keyboards.firstMatch.waitUntilGone(timeout: 10), "The keyboard stayed open")
        XCTAssertEqual(app.buttons["note-time"].firstMatch.label, saved, "Cancel changed the saved range")
        snap(app, "42e-range-cancelled")
    }

    /// Sets the open note to a range of one second: Start here at a whole second, End here one second on. A tap on the
    /// middle of a second of the bar seeks there, and a draft keeps whole seconds, so the walk aims at the middle of
    /// two seconds in a row. The keyboard covers the buttons while the bar shows, and the bar leaves the screen when
    /// the page scrolls to the buttons, so each seek is followed by one button, with a scroll back to the bar between.
    @MainActor
    func markOneSecond(_ app: XCUIApplication, _ position: XCUIElement) -> Bool {
        func bringBar() {
            for _ in 0..<14 {
                if position.exists, position.frame.minY > app.frame.height * 0.15, position.isHittable { return }
                let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35))
                let to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6))
                from.press(forDuration: 0.05, thenDragTo: to)
            }
        }
        let time = app.staticTexts["note-draft-time"]
        bringBar()
        let left = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH '\u{2212}'")).firstMatch
        let duration =
            Self.seconds(position.value as? String ?? "")
            + Self.seconds(left.label.replacingOccurrences(of: "\u{2212}", with: ""))
        guard duration > 30 else { return false }
        for second in [10.0, 20.0, 30.0] {
            bringBar()
            position.coordinate(withNormalizedOffset: CGVector(dx: (second + 0.5) / duration, dy: 0.5)).tap()
            reveal(app.buttons["start-note"], in: app).tap()
            bringBar()
            position.coordinate(withNormalizedOffset: CGVector(dx: (second + 1.5) / duration, dy: 0.5)).tap()
            reveal(app.buttons["end-note"], in: app).tap()
            if eventually(timeout: 3, { Self.oneSecond(time.label) }) { return true }
        }
        return false
    }

    /// True for a draft time such as 0:01–0:02: a range one second long.
    static func oneSecond(_ label: String) -> Bool {
        let parts = label.split(separator: "–").map { seconds(String($0)) }
        return parts.count == 2 && parts[1] - parts[0] == 1
    }

    /// Play on the work page plays the reference recording and the pill shows the playing state (item 25).
    @MainActor
    func testPlayOnTheWorkPage() throws {
        let app = try launchAndConnect()
        composer(app, "Felix Mendelssohn").tap()
        let work = app.buttons.matching(identifier: "work").firstMatch
        XCTAssertTrue(work.waitUntilExists(timeout: 10))
        work.tap()
        let play = app.buttons["play-work"]
        XCTAssertTrue(play.waitUntilExists(timeout: 10))
        XCTAssertEqual(play.label, "Play top recording")
        XCTAssertFalse(app.staticTexts["Plays first"].exists)
        let first = app.buttons.matching(identifier: "recording").firstMatch
        XCTAssertTrue(first.waitUntilExists(timeout: 10))
        let before = first.frame
        let heading = app.buttons["favourite-work"]
        let headingBefore = heading.frame
        let playBefore = play.frame
        play.tap()
        // While a recording of the work plays, the pill pauses it.
        XCTAssertTrue(eventually(timeout: 15) { play.label == "Pause" }, "The pill reads \(play.label) while it plays")
        for (element, original) in [(heading, headingBefore), (play, playBefore), (first, before)] {
            XCTAssertEqual(element.frame.minX - original.minX, -Measure.timeline / 2, accuracy: 1)
            XCTAssertEqual(element.frame.width, original.width, accuracy: 1)
            XCTAssertEqual(element.frame.height, original.height, accuracy: 1)
        }
        // The playing row holds one round button on its top edge, in place of the chevron (specimen `.row.top`).
        let slot = first.buttons["recording-slot"]
        XCTAssertTrue(slot.exists, "The playing row has no round button")
        XCTAssertEqual(slot.label, "Pause", "The playing row offers \(slot.label), not Pause")
        XCTAssertLessThan(slot.frame.midY, first.frame.midY, "The round button sits at the centre of the row")
        XCTAssertLessThanOrEqual(slot.frame.maxX, first.frame.maxX + 1, "The round button leaves the row")
        snap(app, "04c-work-playing")
        play.tap()
        XCTAssertTrue(eventually(timeout: 10) { play.label == "Resume" }, "The pill reads \(play.label) after a pause")
        XCTAssertEqual(app.buttons["mini-player-pause"].label, "Resume", "The pill did not pause the playback")
        // The playing row tints in place. The timeline moves the content sideways only; it keeps its size and height.
        XCTAssertEqual(first.frame.width, before.width, accuracy: 1, "The playing row changed its width")
        XCTAssertEqual(first.frame.height, before.height, accuracy: 1, "The playing row changed its height")
        XCTAssertEqual(first.frame.minY, before.minY, accuracy: 0.5, "The playing row moved up or down")
        snap(app, "04d-work-playing")
    }

    @MainActor
    func testWorkPlayUsesTheContentInsetsOnEitherSide() throws {
        for side in ["right", "left"] {
            let app = try launchAndConnect(arguments: ["-\(timelineSideKey)", side])
            composer(app, "Felix Mendelssohn").tap()
            let work = app.buttons.matching(identifier: "work").firstMatch
            XCTAssertTrue(work.waitUntilExists(timeout: 10))
            work.tap()
            let play = app.buttons["play-work"]
            XCTAssertTrue(play.waitUntilExists(timeout: 10))
            XCTAssertEqual(play.label, "Play top recording")
            let edge: PillEdge = side == "left" ? .left : .right
            // Without a timeline both margins are equal; a shown timeline adds its width on its side only.
            XCTAssertFalse(app.descendants(matching: .any)["timeline"].exists, "A timeline shows before playback")
            let still = drawn(play, in: app, side: edge)
            XCTAssertEqual(still.minX, app.frame.minX + Layout.centredEdge, accuracy: 1)
            XCTAssertEqual(still.maxX, app.frame.maxX - Layout.centredEdge, accuracy: 1)
            expectCapsuleLabelCentered(still, in: app)
            play.tap()
            XCTAssertTrue(app.descendants(matching: .any)["timeline"].waitUntilExists(timeout: 10))
            XCTAssertTrue(eventually(timeout: 15) { play.label == "Pause" }, "Play reads \(play.label) while it plays")
            let frame = drawn(play, in: app, side: edge)
            let leading = side == "left" ? Layout.timelineEdge : Layout.edge
            let trailing = side == "left" ? Layout.edge : Layout.timelineEdge
            XCTAssertEqual(frame.minX, app.frame.minX + leading, accuracy: 1)
            XCTAssertEqual(frame.maxX, app.frame.maxX - trailing, accuracy: 1)
            XCTAssertEqual(frame.midX, app.frame.midX + (leading - trailing) / 2, accuracy: 1)
            XCTAssertEqual(frame.width, still.width, accuracy: 1, "The content width changed with the timeline")
            if side == "right" {
                snap(app, "04e-work-play-right")
            } else {
                snap(app, "04f-work-play-left")
            }
            app.terminate()
        }
    }

    /// Play Album on a recording page starts the album, not only the recording (build 48, item 11).
    /// The Brahms movement lives on a recital disc that holds a second work, so its page offers the whole disc.
    @MainActor
    func testPlayWholeAlbumOnTheRecordingPage() throws {
        let app = try launchAndConnect()
        composer(app, "Johannes Brahms").tap()
        let work = app.buttons.matching(identifier: "work").firstMatch
        XCTAssertTrue(work.waitUntilExists(timeout: 10))
        work.tap()
        let recording = app.buttons.matching(identifier: "recording").firstMatch
        XCTAssertTrue(recording.waitUntilExists(timeout: 10))
        XCTAssertFalse(app.descendants(matching: .any)["work-cover"].exists)
        XCTAssertFalse(app.buttons["play-work-album"].exists)
        let workPlay = app.buttons["play-work"]
        let label = workPlay.staticTexts.firstMatch
        XCTAssertEqual(label.label, "Play top recording")
        // SwiftUI reports the label's whole allocation. Pixels give the inset of the visible icon and text.
        let capsule = drawn(workPlay, in: app)
        let labelBounds = try XCTUnwrap(ScreenPixels(app)?.lightLabelBounds(in: capsule))
        XCTAssertGreaterThanOrEqual(labelBounds.minX - capsule.minX, Layout.capsuleInset - 1)
        XCTAssertGreaterThanOrEqual(capsule.maxX - labelBounds.maxX, Layout.capsuleInset - 1)
        snap(app, "04e-work-album-buttons")
        recording.tap()
        let wholeAlbum = app.buttons["play-album"]
        XCTAssertTrue(wholeAlbum.waitUntilExists(timeout: 10), "The recording page offers no Play Album")
        XCTAssertEqual(wholeAlbum.label, "Play Album")
        // The page shows the cover, and Play and Play Album stand side by side.
        let cover = app.descendants(matching: .any)["hero-cover"].firstMatch
        XCTAssertTrue(cover.exists, "The recording page shows no cover")
        let play = app.buttons["play-recording"]
        XCTAssertEqual(play.frame.midY, wholeAlbum.frame.midY, accuracy: 1, "Play and Play Album are not on one row")
        XCTAssertLessThan(play.frame.maxX, wholeAlbum.frame.minX, "Play does not lead Play Album")
        XCTAssertGreaterThan(play.frame.minY, cover.frame.maxY, "The buttons are not under the cover")
        snap(app, "05f-recording-buttons")
        wholeAlbum.tap()
        pause(app)
        snap(app, "05d-play-whole-album")
    }

    /// Play on an album page starts the album (build 48, item 21).
    @MainActor
    func testPlayOnTheAlbumPage() throws {
        let app = try launchAndConnect()
        openClassicalAlbums(app)
        let encores = app.buttons.matching(identifier: "album")
            .matching(NSPredicate(format: "label CONTAINS 'Romantic Encores'")).firstMatch
        XCTAssertTrue(reveal(encores, in: app).isHittable)
        encores.tap()
        XCTAssertTrue(app.buttons["play-recording"].waitUntilExists(timeout: 10))
        // The album page has the favourite mark after its title. Stars survive launches, so the
        // check sets the mark and takes it away again.
        let mark = app.buttons["favourite-album"]
        XCTAssertTrue(mark.waitUntilExists(timeout: 10), "The album page has no favourite mark")
        assertTitleWraps(app, "on the album page")
        let before = mark.value as? String
        mark.tap()
        XCTAssertTrue(eventually(timeout: 2) { mark.value as? String != before }, "The album mark did not change")
        snap(app, "05e-album-favourite")
        mark.tap()
        XCTAssertTrue(eventually(timeout: 10) { mark.value as? String == before })
        startPlaying(app)
        pause(app)
        snap(app, "05e-play-album")
        openPlayer(app)
        assertTitleWraps(app, "in the player")
        snap(app, "05e-album-player-title")
    }

    /// The album title is longer than one line. A title that keeps one line is cut with an ellipsis.
    @MainActor
    private func assertTitleWraps(_ app: XCUIApplication, _ place: String) {
        let line = TypeStyle.pageTitle.size * TypeStyle.pageTitle.lineHeight
        // The page under the player keeps its own title, so only a title on screen counts.
        let titles = app.buttons.matching(identifier: "favourite-album").allElementsBoundByIndex.filter(\.isHittable)
        XCTAssertFalse(titles.isEmpty, "No album title \(place)")
        for title in titles {
            XCTAssertGreaterThan(title.frame.height, line * 1.5, "The album title keeps one line \(place)")
        }
    }

    /// An opened row links the names that differ from the header, as the header does. On an album of two composers, each row names its composer.
    @MainActor
    func testMovementNamesAreLinks() throws {
        let app = try launchAndConnect()
        openClassicalAlbums(app)
        let encores = app.buttons.matching(identifier: "album")
            .matching(NSPredicate(format: "label CONTAINS 'Romantic Encores'")).firstMatch
        XCTAssertTrue(reveal(encores, in: app).isHittable)
        encores.tap()
        XCTAssertTrue(app.buttons["play-recording"].waitUntilExists(timeout: 10))
        XCTAssertFalse(app.links["Daniel Keys"].exists, "The soloist of one track shows in the header")
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Andante'")).firstMatch
        XCTAssertTrue(reveal(row, in: app).exists, "The Mozart row does not open")
        row.tap()
        let composer = app.links["Wolfgang Amadeus Mozart"].firstMatch
        XCTAssertTrue(composer.waitUntilExists(timeout: 5), "The composer in the row is no link")
        let soloist = app.links["Daniel Keys"].firstMatch
        XCTAssertTrue(soloist.exists, "The soloist in the row is no link")
        snap(app, "05k-movement-links")
        soloist.tap()
        XCTAssertTrue(app.navigationBars["Daniel Keys"].waitUntilExists(timeout: 10), "The soloist link opens no page")
        back(app)
        XCTAssertTrue(composer.waitUntilExists(timeout: 10))
        composer.tap()
        XCTAssertTrue(
            app.navigationBars["Wolfgang Amadeus Mozart"].waitUntilExists(timeout: 10),
            "The composer link opens no page")
    }

    /// A name in the playing row of the overlay is a link too. It closes the player and opens the page in the tab
    /// below, as a header link does.
    @MainActor
    func testPlayingRowNamesLinkFromTheOverlay() throws {
        let app = try launchAndConnect()
        openClassicalAlbums(app)
        let encores = app.buttons.matching(identifier: "album")
            .matching(NSPredicate(format: "label CONTAINS 'Romantic Encores'")).firstMatch
        XCTAssertTrue(reveal(encores, in: app).isHittable)
        encores.tap()
        XCTAssertTrue(app.buttons["play-recording"].waitUntilExists(timeout: 10))
        startPlaying(app)
        openPlayer(app)
        // The first track is Brahms; Next plays the Mozart Andante, whose soloist differs from the header.
        let next = app.buttons["Next"].firstMatch
        XCTAssertTrue(next.waitUntilExists(timeout: 30), "No Next button")
        next.tap()
        pause(app)
        let overlay = app.descendants(matching: .any)["player-overlay"].firstMatch
        let soloist = overlay.links["Daniel Keys"].firstMatch
        XCTAssertTrue(reveal(soloist, in: app).exists, "The soloist in the playing row is no link")
        // The Next tap starts a quiet spell. A link tap that meets its return scroll is lost.
        guard awaitQuietSpellReturn(app, bar: overlay.sliders["position"].firstMatch) else { return }
        snap(app, "05l-playing-row-links")
        soloist.tap()
        expectPlayerClosed(app)
        XCTAssertTrue(
            app.navigationBars["Daniel Keys"].waitUntilExists(timeout: 10), "The playing row link opens no page")
    }

    @MainActor
    func testAlbumWorkHasOneDisclosureOnThePageAndOverlay() throws {
        let app = try launchAndConnect()
        openClassicalAlbums(app)
        let album = app.buttons.matching(identifier: "album")
            .matching(NSPredicate(format: "label CONTAINS 'Mendelssohn: Violin Concerto'")).firstMatch
        reveal(album, in: app).tap()
        XCTAssertTrue(app.buttons["play-recording"].waitUntilExists(timeout: 10))
        let work = app.buttons.matching(identifier: "album-work").firstMatch
        XCTAssertTrue(reveal(work, in: app).isHittable)
        expectOneElement(work)
        try expectInlineDisclosure(work, in: app)
        // The heading is text, so it draws no accent colour; a control tint on the link would.
        XCTAssertNil(try accentInk(of: work, in: app), "The album work heading is not in text colour")
        snap(app, "05f-album-work")
        let title = work.label
        XCTAssertEqual(title, "Violin Concerto in E minor, Op. 64")
        startPlaying(app)
        pause(app)
        openPlayer(app)
        let overlayWork = app.descendants(matching: .any)["player-overlay"]
            .buttons.matching(identifier: "album-work").firstMatch
        XCTAssertTrue(reveal(overlayWork, in: app).isHittable)
        expectOneElement(overlayWork)
        XCTAssertEqual(overlayWork.label, title)
        try expectInlineDisclosure(overlayWork, in: app)
        XCTAssertNil(try accentInk(of: overlayWork, in: app), "The album work heading is not in text colour")
        snap(app, "05g-album-work-overlay")
        overlayWork.tap()
        XCTAssertTrue(app.buttons["favourite-recording"].waitUntilExists(timeout: 10))
    }

    /// Next has nowhere to go on the last movement of the last item. Next always plays, and a queue that ends
    /// removes the Next button. So the walk pauses as soon as Next turns off, while the last movement plays.
    @MainActor
    func testNextEndsAtTheLastMovement() throws {
        let app = try launchAndConnect()
        openRecording(app)
        startPlaying(app)
        openPlayer(app)
        let next = app.buttons["Next"].firstMatch
        XCTAssertTrue(next.waitUntilExists(timeout: 30), "No Next button")
        // Opening the player and each Next tap start a quiet spell. Its return glides the rows, and a tap that meets
        // the glide misses Next.
        let position = app.descendants(matching: .any)["player-overlay"].firstMatch.sliders["position"].firstMatch
        guard awaitQuietSpellReturn(app, bar: position) else { return }
        tapVisible(next, in: app)
        XCTAssertTrue(
            app.staticTexts["Now playing, II. Andante"].waitUntilExists(timeout: 5),
            "Next did not reach the second movement")
        guard awaitQuietSpellReturn(app, bar: position) else { return }
        tapVisible(next, in: app)
        XCTAssertTrue(
            app.staticTexts["Now playing, III. Allegretto non troppo – Allegro molto vivace"].waitUntilExists(
                timeout: 5),
            "Next did not reach the last movement")
        XCTAssertTrue(eventually(timeout: 10) { !next.isEnabled }, "Next stays on at the last movement")
        pause(app)
        XCTAssertFalse(next.isEnabled, "Next turned on again after the pause")
        snap(app, "05d-next-ends")
    }

    /// The movement numbers of a short work are Roman and stand in a column before the names, on the recording page
    /// and in the player. The playback bar keeps the full width of the row.
    @MainActor
    func testMovementNumbersOfAShortWork() throws {
        for dark in [false, true] {
            let app = try launchAndConnect(arguments: dark ? ["-darkRoom"] : [])
            openRecording(app)
            let last = reveal(app.staticTexts["III. Allegretto non troppo – Allegro molto vivace"], in: app)
            XCTAssertTrue(last.exists, "The last movement has no Roman number")
            XCTAssertTrue(app.staticTexts["II. Andante"].exists, "The second movement has no Roman number")
            snap(app, dark ? "05u-numbers-recording-short-dark" : "05u-numbers-recording-short-light")
            bring(app.buttons["play-recording"]) { app.swipeDown() }
            playPaused(app)
            openPlayer(app)
            let bar = reveal(app.sliders["position"], in: app)
            let playing = app.staticTexts["Now playing, I. Allegro molto appassionato"]
            XCTAssertTrue(playing.exists, "The playing row does not speak its number")
            XCTAssertLessThan(bar.frame.minX, playing.frame.minX + 1, "The number column moves the playback bar")
            snap(app, dark ? "05v-numbers-player-short-dark" : "05v-numbers-player-short-light")
            app.terminate()
        }
    }

    /// Above ten movements the numbers are Arabic. On the album page each work decides for itself: names that bring
    /// their own numbers get none.
    @MainActor
    func testMovementNumbersOfALongWork() throws {
        for dark in [false, true] {
            let app = try launchAndConnect(arguments: dark ? ["-darkRoom"] : [])
            openClassicalAlbums(app)
            let album = app.buttons.matching(identifier: "album")
                .matching(NSPredicate(format: "label CONTAINS 'Bach: Magnificat'")).firstMatch
            reveal(album, in: app).tap()
            XCTAssertTrue(app.buttons["play-recording"].waitUntilExists(timeout: 10))
            // The album has two works, and a query for the first one changes its answer when the page scrolls.
            let work = reveal(
                app.buttons.matching(identifier: "album-work")
                    .matching(NSPredicate(format: "label CONTAINS 'Magnificat'")).firstMatch, in: app)
            XCTAssertTrue(work.isHittable, "The album page has no work heading")
            let own = reveal(app.staticTexts["Nr. 1, Jauchzet, frohlocket"], in: app)
            XCTAssertTrue(own.exists, "A name with its own number got a second one")
            let last = app.staticTexts["12. Gloria Patri"]
            XCTAssertTrue(last.exists, "The last movement has no Arabic number")
            snap(app, dark ? "05w-numbers-album-dark" : "05w-numbers-album-light")

            bring(work) { app.swipeDown() }
            work.tap()
            XCTAssertTrue(app.buttons["favourite-recording"].waitUntilExists(timeout: 10))
            XCTAssertTrue(reveal(app.staticTexts["12. Gloria Patri"], in: app).exists)
            snap(app, dark ? "05x-numbers-recording-long-dark" : "05x-numbers-recording-long-light")
            bring(app.buttons["play-recording"]) { app.swipeDown() }
            playPaused(app)
            openPlayer(app)
            XCTAssertTrue(reveal(app.staticTexts["6. Et misericordia"], in: app).exists)
            snap(app, dark ? "05y-numbers-player-long-dark" : "05y-numbers-player-long-light")
            app.terminate()
        }
    }

    /// The ⋯ menu of the work, recording and album pages and the long-press menu of a recording row keep the order of
    /// The specimen menu: queue, download, tags, notes file. The row menu has Play on top and no notes file.
    @MainActor
    func testPageMenus() throws {
        let app = try launchAndConnect()
        composer(app, "Felix Mendelssohn").tap()
        let work = app.buttons.matching(identifier: "work").firstMatch
        XCTAssertTrue(work.waitUntilExists(timeout: 10))
        tapVisible(work, in: app)
        XCTAssertTrue(app.buttons["play-work"].waitUntilExists(timeout: 10))
        let row = app.buttons.matching(identifier: "recording").firstMatch
        XCTAssertTrue(row.waitUntilExists(timeout: 10))
        XCTAssertTrue(eventually(timeout: 5) { row.isHittable }, "The recording row is not ready for a press")
        row.press(forDuration: 1.2)
        let rowTags = menuItem(app, "Tags and Grouping")
        XCTAssertTrue(rowTags.waitUntilExists(timeout: 5), "The row menu has no Tags and Grouping")
        expectOrder(app, ["Play", "Play Next", "Add to Queue", "Download", "Tags and Grouping"], "row menu")
        XCTAssertFalse(menuItem(app, "Export Notes").exists, "The row menu offers a notes file")
        XCTAssertFalse(menuItem(app, "Import Notes").exists, "The row menu imports a notes file")
        snap(app, "05l-recording-row-menu")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08)).tap()
        XCTAssertTrue(eventually(timeout: 5) { !rowTags.exists }, "The row menu stays open")

        tapVisible(row, in: app)
        XCTAssertTrue(app.buttons["play-recording"].waitUntilExists(timeout: 10))
        XCTAssertTrue(pageMenuItem(app, "Play Next").exists, "The recording menu has no Play Next")
        expectOrder(
            app, ["Play Next", "Add to Queue", "Download", "Tags and Grouping", "Export Notes", "Import Notes"],
            "recording menu")
        snap(app, "05m-recording-menu")
        checkMenuTags(app)
        back(app, times: 3)

        openClassicalAlbums(app)
        let album = app.buttons.matching(identifier: "album").firstMatch
        XCTAssertTrue(reveal(album, in: app).isHittable)
        tapVisible(album, in: app)
        XCTAssertTrue(app.buttons["play-recording"].waitUntilExists(timeout: 10))
        XCTAssertTrue(pageMenuItem(app, "Tags and Grouping").exists, "The album menu has no Tags and Grouping")
        expectOrder(app, ["Play Next", "Add to Queue", "Download", "Tags and Grouping"], "album menu")
        XCTAssertFalse(menuItem(app, "Export Notes").exists, "The album menu offers a notes file")
        XCTAssertFalse(menuItem(app, "Import Notes").exists, "The album menu imports a notes file")
        snap(app, "05n-album-menu")
        checkMenuTags(app)

        // Choose the work's queue action last so playback does not change the menu pictures.
        openLibrary(app)
        waitForLibrary(app, openComposers: true)
        composer(app, "Felix Mendelssohn").tap()
        XCTAssertTrue(work.waitUntilExists(timeout: 10))
        tapVisible(work, in: app)
        XCTAssertTrue(app.buttons["play-work"].waitUntilExists(timeout: 10))
        let cover = app.buttons["mini-player-cover"]
        XCTAssertFalse(cover.exists, "Playback started before the queue action")
        let queue = pageMenuItem(app, "Add to Queue")
        XCTAssertTrue(queue.exists, "The work menu has no Add to Queue")
        XCTAssertTrue(menuItem(app, "Play Next").exists, "The work menu has no Play Next")
        XCTAssertFalse(menuItem(app, "Download").exists, "The work menu offers a download")
        XCTAssertFalse(menuItem(app, "Tags and Grouping").exists, "The work menu offers the tags")
        XCTAssertEqual(menuItem(app, "Play Next").label, "Play Next", "The work menu names the top recording")
        XCTAssertFalse(menuItem(app, "Export Notes").exists, "The work menu offers a notes file")
        XCTAssertFalse(menuItem(app, "Import Notes").exists, "The work menu imports a notes file")
        expectOrder(app, ["Play Next", "Add to Queue"], "work menu")
        snap(app, "05k-work-menu")
        queue.tap()
        XCTAssertTrue(
            eventually(timeout: 5) { !queue.exists && app.buttons["page-menu"].firstMatch.isHittable },
            "The work menu stays open")
        XCTAssertTrue(cover.waitUntilExists(timeout: 10), "Adding the work to an empty queue did not start playback")
        XCTAssertEqual(cover.label, "Violin Concerto in E minor, Op. 64")
        XCTAssertTrue(app.buttons["play-work"].exists, "The queue action left the work page")
        XCTAssertTrue(eventually(timeout: 5) { row.isHittable }, "The recording row is not ready for a press")
        tapVisible(row, in: app)
        XCTAssertTrue(app.buttons["show-player"].waitUntilExists(timeout: 10), "The playing page did not open")
    }

    /// Selecting a toolbar menu item exercises the app action even when the simulator's glass transition stalls.
    @MainActor
    private func checkMenuTags(_ app: XCUIApplication) {
        let tags = menuItem(app, "Tags and Grouping")
        XCTAssertTrue(tags.exists, "The page menu has no Tags and Grouping")
        tags.tap()
        XCTAssertTrue(app.navigationBars["Tags"].waitUntilExists(timeout: 10), "The menu did not open the tags")
        back(app)
        XCTAssertTrue(
            eventually(timeout: 5) { !tags.exists && app.buttons["page-menu"].firstMatch.isHittable },
            "The menu stays open")
        XCTAssertTrue(app.buttons["play-recording"].exists, "Back from the tags did not reach the page")
    }

    /// The first row of a track on the Tags page. An odd track has two, and the first stands above the shared tags.
    @MainActor
    private func tagTrack(_ app: XCUIApplication, _ number: Int, odd: Bool = false) -> XCUIElement {
        let rows = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "\(number). "))
        let marks = NSPredicate(format: "label CONTAINS 'Differs in: ' OR label CONTAINS 'Missing: '")
        return (odd ? rows.matching(marks) : rows).firstMatch
    }

    /// Opens the Tags page from the menu of the page on the screen.
    @MainActor
    private func openTags(_ app: XCUIApplication) {
        pageMenuItem(app, "Tags and Grouping").tap()
        XCTAssertTrue(app.navigationBars["Tags"].waitUntilExists(timeout: 10), "The menu did not open the tags")
        XCTAssertTrue(app.staticTexts["Work key (derived)"].waitUntilExists(timeout: 5), "No grouping stands on top")
    }

    /// The Tags page of an album names its odd tracks first and counts the tracks of a shared tag. On a recording every
    /// track is closed, several open at once, and each closes alone.
    @MainActor
    func testTagsFoldTheTracks() throws {
        let app = try launchAndConnect()
        openClassicalAlbums(app)
        let album = app.buttons.matching(identifier: "album")
            .matching(NSPredicate(format: "label CONTAINS 'Bach: Magnificat'")).firstMatch
        reveal(album, in: app).tap()
        XCTAssertTrue(app.buttons["play-recording"].waitUntilExists(timeout: 10))
        openTags(app)
        XCTAssertTrue(app.staticTexts["Different or Missing Tags (3)"].exists, "The odd tracks do not stand on top")
        let odd = tagTrack(app, 13, odd: true)
        XCTAssertTrue(odd.exists, "The odd track is not listed")
        XCTAssertTrue(odd.label.contains("Work"), "The row does not name the differing tag: \(odd.label)")
        XCTAssertEqual(odd.value as? String, "Collapsed")
        snap(app, "05z-tags-album")
        tapVisible(odd, in: app)
        XCTAssertTrue(
            reveal(app.staticTexts["Missing from this track"].firstMatch, in: app).exists,
            "The odd track does not show the shared value that it lacks")
        snap(app, "05z-tags-album-odd-open")
        XCTAssertTrue(
            reveal(app.staticTexts["12 of 15 tracks"].firstMatch, in: app).exists, "No shared tag counts its tracks")
        snap(app, "05z-tags-album-shared")
        back(app)

        let work = app.buttons.matching(identifier: "album-work")
            .matching(NSPredicate(format: "label CONTAINS 'Magnificat'")).firstMatch
        XCTAssertTrue(work.waitUntilExists(timeout: 10), "Back from the tags did not reach the album")
        reveal(work, in: app).tap()
        XCTAssertTrue(app.buttons["favourite-recording"].waitUntilExists(timeout: 10))
        openTags(app)
        let first = tagTrack(app, 1)
        let second = tagTrack(app, 2)
        let name = app.staticTexts["Movement name"]
        XCTAssertTrue(reveal(second, in: app).exists, "The page does not list its tracks")
        XCTAssertEqual(first.value as? String, "Collapsed")
        XCTAssertEqual(second.value as? String, "Collapsed")
        XCTAssertFalse(name.exists, "A closed track shows its tags")
        snap(app, "05z-tags-recording-closed")
        // The second track opens first, because the rows of an open first track move it down.
        tapVisible(second, in: app)
        XCTAssertTrue(eventually(timeout: 10) { second.value as? String == "Expanded" }, "The track does not open")
        XCTAssertEqual(first.value as? String, "Collapsed", "A tap opened two tracks")
        // The list creates the tag rows only when they come near the screen.
        reveal(name, in: app)
        XCTAssertTrue(name.waitUntilExists(timeout: 10), "The open track shows no movement name")
        snap(app, "05z-tags-recording-one-open")
        reveal(first, in: app, toward: .top)
        tapVisible(first, in: app)
        XCTAssertTrue(eventually(timeout: 10) { first.value as? String == "Expanded" }, "The first track stays closed")
        XCTAssertTrue(reveal(second, in: app).exists)
        XCTAssertEqual(second.value as? String, "Expanded", "The second track closed when the first one opened")
        snap(app, "05z-tags-recording-two-open")
        reveal(first, in: app, toward: .top)
        tapVisible(first, in: app)
        XCTAssertTrue(eventually(timeout: 10) { first.value as? String == "Collapsed" }, "The track does not close")
        XCTAssertEqual(second.value as? String, "Expanded", "The second track closed with the first one")
        snap(app, "05z-tags-recording-first-closed")
        back(app)
        XCTAssertTrue(
            app.buttons["play-recording"].waitUntilExists(timeout: 10), "Back from the tags did not reach the recording"
        )
    }

    /// A page with one track opens that track, and no tag stands above it.
    @MainActor
    func testTagsOfASingleTrackAreOpen() throws {
        let app = try launchAndConnect()
        composer(app, "Frédéric Chopin").tap()
        let work = app.buttons.matching(identifier: "work")
            .matching(NSPredicate(format: "label CONTAINS 'Nocturne No. 20'")).firstMatch
        XCTAssertTrue(app.buttons.matching(identifier: "work").firstMatch.waitUntilExists(timeout: 10))
        reveal(work, in: app).tap()
        let recording = app.buttons.matching(identifier: "recording").firstMatch
        XCTAssertTrue(recording.waitUntilExists(timeout: 10))
        tapVisible(recording, in: app)
        XCTAssertTrue(app.buttons["play-recording"].waitUntilExists(timeout: 10))
        openTags(app)
        XCTAssertFalse(app.staticTexts["Shared Tags"].exists, "A single track shares its tags with no other")
        XCTAssertTrue(app.staticTexts["Title"].waitUntilExists(timeout: 10), "The only track is closed")
        XCTAssertEqual(tagTrack(app, 4).value as? String, "Expanded")
        snap(app, "05z-tags-single")
    }

    /// Long values wrap at a large text, and the tracks open as at the default size.
    @MainActor
    func testTagsAtALargeTextInTheDark() throws {
        let app = try launchAndConnect(
            arguments: [
                "-darkRoom", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL",
            ])
        reveal(composer(app, "Felix Mendelssohn"), in: app).tap()
        for id in ["work", "recording"] {
            let row = app.buttons.matching(identifier: id).firstMatch
            XCTAssertTrue(row.waitUntilExists(timeout: 10), "No \(id) row")
            tapVisible(row, in: app)
        }
        XCTAssertTrue(app.buttons["play-recording"].waitUntilExists(timeout: 10))
        openTags(app)
        snap(app, "05z-tags-large-dark")
        tapVisible(reveal(tagTrack(app, 1), in: app), in: app)
        XCTAssertTrue(reveal(app.staticTexts["Movement name"].firstMatch, in: app).exists, "The track does not open")
        snap(app, "05z-tags-large-dark-open")
    }

    /// Export Notes of the recording page opens the share sheet with the notes file. Import Notes opens the system
    /// dialog that picks a file.
    @MainActor
    func testNotesFileDialogs() throws {
        let app = try launchAndConnect()
        openRecording(app)
        openNotesDialog(app, "Export Notes")
        snap(app, "05x-export-notes")
        closeSystemDialog(systemDialogCancel(app), in: app)
        openNotesDialog(app, "Import Notes")
        snap(app, "05y-import-notes")
        closeSystemDialog(systemDialogCancel(app), in: app)
        XCTAssertTrue(app.buttons["play-recording"].exists, "The dialogs left the recording page")
    }

    /// Picks an item of the notes file in the page menu and waits until its system dialog has settled.
    @MainActor
    private func openNotesDialog(_ app: XCUIApplication, _ title: String) {
        let item = pageMenuItem(app, title)
        XCTAssertTrue(item.exists, "The recording menu has no \(title)")
        item.tap()
        _ = systemDialogCancel(app)
    }

    /// The ⋯ menu of the player opens in every scroll state: at the top, scrolled down and after a bounce. The
    /// button must be hittable and its press must open the menu, never close the player or reach a row below.
    @MainActor
    func testPlayerMenuWorksWhenScrolled() throws {
        let app = try launchAndConnect()
        openRecording(app)
        playPaused(app)
        openPlayer(app)
        let player = app.descendants(matching: .any)["player-overlay"].firstMatch
        let menu = player.buttons["page-menu"].firstMatch
        XCTAssertTrue(menu.waitUntilExists(timeout: 10), "The player has no menu")
        // The page stands still for one quiet spell after the player opens, then glides to the playing row. XCTest
        // fails on a hit test of a moving row, and the first menu can outlast the spell. So this check comes first.
        let row = player.descendants(matching: .any)["movement"].firstMatch
        XCTAssertTrue(eventually(timeout: 5) { row.exists && row.isHittable }, "No row to scroll with")
        let download = NSPredicate(format: "label BEGINSWITH 'Download' OR label BEGINSWITH 'Remove Download'")
        func openAndClose(_ state: String) {
            XCTAssertTrue(eventually(timeout: 5) { menu.isHittable }, "The menu is not hittable \(state)")
            menu.tap()
            let item = app.buttons.matching(download).firstMatch
            XCTAssertTrue(item.waitUntilExists(timeout: 5), "The menu did not open \(state)")
            XCTAssertTrue(
                app.buttons["player-handle"].exists, "The press on the menu closed the player \(state)")
            closeMenu(app)
            XCTAssertTrue(eventually(timeout: 5) { !item.exists }, "The menu stays open \(state)")
        }
        openAndClose("at the start")
        snap(app, "05o-player-menu")
        for round in 1...3 {
            let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.8))
            from.press(
                forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)),
                withVelocity: .fast, thenHoldForDuration: 0)
            // The press follows at once, while the list still decelerates.
            openAndClose("right after scroll \(round)")
        }
        let top = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4))
        top.press(
            forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)),
            withVelocity: .slow, thenHoldForDuration: 0)
        openAndClose("after a short pull")
    }

    /// The items of the open menu run from top to bottom in this order.
    @MainActor
    private func expectOrder(_ app: XCUIApplication, _ titles: [String], _ name: String) {
        let tops = titles.map { menuItem(app, $0).frame.minY }
        for (index, pair) in zip(tops, tops.dropFirst()).enumerated() {
            XCTAssertLessThan(pair.0, pair.1, "In the \(name), \(titles[index + 1]) is above \(titles[index])")
        }
    }

    @MainActor
    func testDownload() throws {
        let app = try launchAndConnect()
        openRecording(app)
        playPaused(app)
        // The download lives in the menu of the page bar, which closes after each choice.
        pageMenuItem(app, "Download").tap()
        let downloaded = eventually(timeout: 30) {
            let remove = pageMenuItem(app, "Remove Download")
            if remove.exists { return true }
            closeMenu(app)
            return false
        }
        XCTAssertTrue(downloaded, "The download did not finish")
        // The state is the line below the item, in the label or as its own text.
        let line = NSPredicate(format: "label CONTAINS 'Downloaded, '")
        XCTAssertTrue(
            app.staticTexts.matching(line).firstMatch.exists || app.buttons.matching(line).firstMatch.exists,
            "Remove Download has no line below it")
        snap(app, "05a-downloaded")
        closeMenu(app)
        back(app, times: 3)

        openSettings(app)
        reveal(app.buttons["local-storage"], in: app).tap()
        XCTAssertTrue(app.navigationBars["Local Storage"].waitUntilExists(timeout: 10))
        // The list builds rows lazily, and the Downloads section starts below the storage sections.
        XCTAssertTrue(reveal(app.descendants(matching: .any)["download"].firstMatch, in: app).exists, "No download row")
        snap(app, "08a-local-storage")
    }

    @MainActor
    func testPerformers() throws {
        let app = try launchAndConnect(arguments: ["-offlineFavourites"])
        // The Library lists a Favourites row only once something is a favourite.
        composer(app, "Frédéric Chopin").tap()
        let composerMark = app.buttons["favourite-composer"]
        XCTAssertTrue(composerMark.waitUntilExists(timeout: 10))
        if composerMark.value as? String != "Favourite" { composerMark.tap() }
        back(app, times: 2)
        // The performer name must sit where a pushed page has its title. The ink of "Favourites" ends on the
        // baseline, as the name does: a descender would move the ink bottom.
        openLibraryRow(app, "library-favourites", shows: app.navigationBars["Favourites"])
        let heading = app.staticTexts["page-heading"].firstMatch
        XCTAssertTrue(heading.waitUntilExists(timeout: 10))
        checkFavouritesFirstGap(app)
        let title = drawn(heading, in: app)
        openPerformer(app, "Carl Fixture")
        let cover = app.buttons.matching(identifier: "performer-album").firstMatch
        XCTAssertTrue(cover.waitUntilExists(timeout: 10))
        snap(app, "06b-performer")
        checkPerformerHead(app, titleBottom: title.maxY)
        let mark = app.buttons["favourite-performer"]
        XCTAssertTrue(mark.waitUntilExists(timeout: 10))
        // The title words must not toggle the favourite.
        let before = mark.value as? String
        // The element extends under Back. Tap the last title line to avoid the navigation target.
        let line = Layout.pageTitle.size * Layout.pageTitle.lineHeight
        app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: mark.frame.minX + line / 2, dy: mark.frame.maxY - line / 2)).tap()
        XCTAssertEqual(mark.value as? String, before, "A tap on the name changed the favourite")
        mark.tap()
        let performerFavourite = expectation(for: NSPredicate(format: "value == 'Favourite'"), evaluatedWith: mark)
        XCTAssertEqual(
            XCTWaiter.wait(for: [performerFavourite], timeout: 5), .completed, "The performer is not a favourite")
        snap(app, "06d-performer-favourite")
        cover.tap()
        let albumMark = app.buttons["favourite-album"]
        XCTAssertTrue(albumMark.waitUntilExists(timeout: 10))
        if albumMark.value as? String != "Favourite" { albumMark.tap() }
        let albumFavourite = expectation(for: NSPredicate(format: "value == 'Favourite'"), evaluatedWith: albumMark)
        XCTAssertEqual(XCTWaiter.wait(for: [albumFavourite], timeout: 5), .completed, "The album is not a favourite")
        pageMenuItem(app, "Tags and Grouping").tap()
        XCTAssertTrue(app.navigationBars["Tags"].waitUntilExists(timeout: 10))
        XCTAssertTrue(
            app.staticTexts["Work key (derived)"].waitUntilExists(timeout: 5), "The derived work key is not marked")
        // The Tags page is a lazy list, and its tracks are closed: a tag of a track exists only after a tap. Open a track
        // first, so the negative check below cannot pass on a list with no movement rows.
        tapVisible(reveal(tagTrack(app, 1), in: app), in: app)
        XCTAssertTrue(reveal(app.staticTexts["Movement name"].firstMatch, in: app).exists, "The Tags show no movement")
        let builtText = NSPredicate(format: "label MATCHES '.*\\\\(\\\\d+ of \\\\d+\\\\).*'")
        let built = app.staticTexts.matching(builtText).firstMatch
        XCTAssertFalse(built.exists, "A movement shows a built string")
        snap(app, "06c-tags")
        // One tap on a cover pushes one album: two steps back reach the performer.
        back(app, times: 2)
        XCTAssertTrue(
            app.descendants(matching: .any)["performer-tabs"].firstMatch.waitUntilExists(timeout: 10),
            "Back from the album did not reach the performer")
        let marked = app.buttons.matching(identifier: "performer-album").firstMatch
        XCTAssertTrue(
            eventually(timeout: 5) { "\(marked.label) \(marked.value ?? "")".contains("Favourite") },
            "The favourite album reads \(marked.label)")
        snap(app, "06f-performer-album-favourite")
    }

    @MainActor
    func testQueue() throws {
        let app = try launchAndConnect()
        let miniPlayer = pausedPlayerInLibrary(app)
        composer(app, "Ludwig").tap()
        let fifth = app.buttons.matching(identifier: "work").firstMatch
        XCTAssertTrue(fifth.waitUntilExists(timeout: 10))
        let add = app.buttons["Add to Queue"].firstMatch
        // On a slow runner a swipe can arrive as a tap and open the work: leave it and swipe again.
        for _ in 0..<3 where !add.exists {
            if app.buttons["BackButton"].exists, !fifth.exists { back(app) }
            if fifth.waitUntilExists(timeout: 10) { fifth.swipeLeft() }
            _ = add.waitUntilExists(timeout: 10)
        }
        XCTAssertTrue(add.exists, "The row swipe did not show Add to Queue")
        add.tap()

        openPlayer(app)
        // The player opens at its header, and the playing movement may lie below the fold.
        XCTAssertTrue(reveal(app.sliders["position"], in: app).exists, "No position slider in the player")
        snap(app, "07-now-playing")
        let queued = reveal(app.descendants(matching: .any).matching(identifier: "up-next").firstMatch, in: app)
        XCTAssertTrue(queued.label.contains("Symphony No. 5"), queued.label)
        snap(app, "08-up-next")
        tapUpNext(app)
        let title = app.buttons.matching(identifier: "favourite-recording")
            .matching(NSPredicate(format: "label CONTAINS 'Symphony No. 5'")).firstMatch
        XCTAssertTrue(title.waitUntilExists(timeout: 15))
        // The player follows the playing row after its quiet spell, so the header shows only for that spell.
        expectWashFromTheTop(app)
        snap(app, "08d-next-player")
        pause(app)
        XCTAssertTrue(app.sliders["position"].waitUntilExists(timeout: 10))
        XCTAssertTrue(miniPlayer.buttons["mini-player-cover"].exists)
        XCTAssertTrue(reveal(app.descendants(matching: .any)["up-next-end"].firstMatch, in: app).exists)
        snap(app, "08e-next-queue-end")
    }

    /// Offline, a favourite changes at the tap and shows no notice. One quiet Server Connection line says why changes wait
    ///.
    @MainActor
    func testOfflineFavouriteKeepsTheMarkAndShowsTheServerStatus() throws {
        let app = try launchAndConnect(arguments: ["-offlineFavourites"])
        composer(app, "Ludwig van Beethoven").tap()
        app.buttons.matching(identifier: "work").firstMatch.tap()
        app.buttons.matching(identifier: "recording").firstMatch.tap()
        let mark = app.buttons["favourite-recording"]
        XCTAssertTrue(mark.waitUntilExists(timeout: 10))
        let initial = mark.value as? String
        let changed = initial == "Favourite" ? "Not a favourite" : "Favourite"
        mark.tap()
        XCTAssertEqual(mark.value as? String, changed)
        snap(app, "05f-offline-favourite-kept")
        mark.tap()
        XCTAssertEqual(mark.value as? String, initial)
        snap(app, "05g-offline-favourite-back")
        let notice = expectation(for: NSPredicate(format: "exists == true"), evaluatedWith: app.alerts.firstMatch)
        notice.isInverted = true
        wait(for: [notice], timeout: 2)
        openSettings(app)
        reveal(app.buttons["server-connection"], in: app).tap()
        let status = app.staticTexts["server-unreachable"]
        XCTAssertTrue(status.waitUntilExists(timeout: 10), "No server status on Server Connection")
        XCTAssertEqual(
            status.label,
            "Klassik keeps playing from the library on this iPhone. Changes wait until the server answers.")
        XCTAssertFalse(app.staticTexts["server-status"].exists, "A second line says that the changes wait")
        snap(app, "05e-offline-server-status")
    }

    @MainActor
    func testOfflineAlbumAppearsInFavourites() throws {
        let app = try launchAndConnect(arguments: ["-offlineFavourites"])
        openClassicalAlbums(app)
        let album = app.buttons.matching(identifier: "album")
            .matching(NSPredicate(format: "label CONTAINS 'Romantic Encores'")).firstMatch
        reveal(album, in: app).tap()
        let mark = app.buttons["favourite-album"]
        XCTAssertTrue(mark.waitUntilExists(timeout: 10))
        mark.tap()
        XCTAssertEqual(mark.value as? String, "Favourite")
        snap(app, "05j-offline-album")
        // The album and Albums lie above Library.
        back(app, times: 2)
        openLibraryRow(app, "library-favourites", shows: app.navigationBars["Favourites"])
        let row = app.buttons["favourite-album-row"]
        XCTAssertTrue(row.waitUntilExists(timeout: 10))
        XCTAssertTrue(row.label.contains("Romantic Encores"))
        checkFavouritesFirstGap(app)
        snap(app, "05k-favourite-albums")
        row.tap()
        XCTAssertEqual(mark.value as? String, "Favourite")
        mark.tap()
        XCTAssertEqual(mark.value as? String, "Not a favourite")
        back(app)
        XCTAssertFalse(row.exists)
    }

    /// A swipe favourite moves ahead of a newer recording, and a press-drag on a row moves nothing.
    @MainActor
    func testFavouriteRecordingOrderIgnoresDrag() throws {
        let app = try launchAndConnect()
        // The Favourites list needs a composer row after the work of another composer, and two works of one composer.
        favouriteComposer(app, "Frédéric Chopin")
        for title in ["Nocturne No. 4", "Nocturne No. 20"] { favouriteWork(app, title) }
        back(app)
        favouriteComposer(app, "Ludwig van Beethoven")
        app.buttons.matching(identifier: "work").firstMatch.tap()
        let rows = app.buttons.matching(identifier: "recording")
        XCTAssertTrue(rows.firstMatch.waitUntilExists(timeout: 10))
        let workMark = app.buttons["favourite-work"]
        workMark.tap()
        XCTAssertEqual(workMark.value as? String, "Favourite")
        snap(app, "05a-work-favourite")

        // Server stars survive UI test launches. Clear both before checking the default order.
        for name in ["Carl Fixture", "Anna Probe"] {
            rows.matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch.tap()
            let mark = app.buttons["favourite-recording"]
            XCTAssertTrue(mark.waitUntilExists(timeout: 10))
            if mark.value as? String == "Favourite" {
                mark.tap()
                XCTAssertTrue(eventually(timeout: 10) { mark.value as? String == "Not a favourite" })
            }
            back(app)
        }
        XCTAssertTrue(rows.firstMatch.label.contains("Carl Fixture"))
        let older = rows.matching(NSPredicate(format: "label CONTAINS 'Anna Probe'")).firstMatch
        let favourite = app.buttons["favourite-action"].firstMatch
        swipePartly(older, from: 0.15, to: 0.65, until: favourite)
        XCTAssertTrue(favourite.waitUntilExists(timeout: 5))
        snap(app, "05a-recording-swipe")
        XCTAssertEqual(favourite.label, "Favourite")
        favourite.tap()
        // The favourite moves up at once; it does not wait for the server.
        let moved = expectation(for: NSPredicate(format: "label CONTAINS 'Anna Probe'"), evaluatedWith: rows.firstMatch)
        XCTAssertEqual(XCTWaiter.wait(for: [moved], timeout: 2), .completed)
        snap(app, "05b-work-reference")
        // The menu of a favourite takes it away.
        rows.firstMatch.press(forDuration: 1.2)
        let unfavourite = menuFavourite(app)
        XCTAssertTrue(unfavourite.exists)
        XCTAssertEqual(unfavourite.label, "Unfavourite")
        snap(app, "05b-unfavourite-menu")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08)).tap()
        XCTAssertTrue(eventually(timeout: 5) { !unfavourite.exists }, "The menu did not close")

        rows.element(boundBy: 1).tap()
        app.buttons["favourite-recording"].tap()
        snap(app, "05c-recording-favourite")
        back(app)
        // Both are favourites now, so the newer one comes first.
        XCTAssertTrue(rows.firstMatch.label.contains("Carl Fixture"))
        // A long press that moves does not reorder: there is no drag of a recording row.
        XCTAssertFalse(app.buttons["Edit"].exists, "A work page has no Edit mode")
        let source = rows.element(boundBy: 1).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let target = rows.element(boundBy: 0).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1))
        source.press(forDuration: 0.6, thenDragTo: target, withVelocity: .slow, thenHoldForDuration: 0.5)
        // The menu closes when the finger lifts after a drag, so the lift cannot be observed here.
        // A drag that never starts is not detected: the order stays then too.
        XCTAssertTrue(rows.firstMatch.label.contains("Carl Fixture"), "A drag changed the order")
        snap(app, "05d-drag-keeps-order")
        app.buttons["play-work"].tap()
        XCTAssertTrue(app.buttons["recording-slot"].waitUntilExists(timeout: 10))
        XCTAssertTrue(rows.firstMatch.buttons["recording-slot"].exists)
        pause(app)
        back(app, times: 3)
        openLibraryRow(app, "library-favourites", shows: app.navigationBars["Favourites"])
        XCTAssertEqual(app.buttons.matching(identifier: "favourite").count, 2)
        XCTAssertTrue(app.buttons.matching(identifier: "work").firstMatch.exists)
        checkFavouritesFirstGap(app)
        checkFavouritesRows(app)
        snap(app, "06d-favourites")
        // A work and its recordings share one list row, and a row menu would act on the work. The second recording
        // line must open the menu of its own recording.
        let lines = app.buttons.matching(identifier: "favourite")
        let second = lines.element(boundBy: 1)
        let name = second.label
        second.press(forDuration: 1.2)
        XCTAssertEqual(menuFavourite(app).label, "Unfavourite")
        snap(app, "06d-favourite-recording-menu")
        menuFavourite(app).tap()
        XCTAssertTrue(eventually(timeout: 5) { !app.buttons["favourite-action"].exists }, "The menu stays open")
        XCTAssertTrue(eventually(timeout: 5) { lines.count == 1 }, "The menu of \(name) acted on another item")
        XCTAssertNotEqual(lines.firstMatch.label, name)
        let work = app.buttons.matching(identifier: "work").firstMatch
        XCTAssertTrue((work.value as? String)?.hasPrefix("Favourite") == true, "The work lost its favourite")
        // The composer page lists the favourite work with the set fermata after its title.
        back(app)
        openComposerList(app, toward: .top)
        composer(app, "Ludwig van Beethoven").tap()
        XCTAssertTrue(app.buttons.matching(identifier: "work").firstMatch.waitUntilExists(timeout: 10))
        snap(app, "06e-favourite-in-composer-works")
    }
}

/// The timeline on the screen edge and the mini player in the tab row.
final class TimelineScreens: ScreensTestCase {
    /// With nothing playing, pages show neither the timeline nor the mini player.
    @MainActor
    func testNothingPlaying() throws {
        let app = try launchAndConnect()
        XCTAssertTrue(tab(app, "Library").isSelected)
        XCTAssertFalse(timeline(app).exists)
        XCTAssertFalse(app.descendants(matching: .any)["mini-player"].exists)
        snap(app, "15-nothing-playing")

        openRecording(app)
        playPaused(app)
        XCTAssertTrue(timeline(app).exists)
        openPlayer(app)
        reveal(app.buttons["Stop"].firstMatch, in: app).tap()
        XCTAssertTrue(timeline(app).waitUntilGone(timeout: 10), "The timeline stays after Stop")
        XCTAssertFalse(app.descendants(matching: .any)["mini-player"].exists)
        snap(app, "15a-stopped")
    }

    /// The timeline runs down the right edge into the pill. The pill sits in the tab row beside the tabs.
    @MainActor
    func testTimelineAndPill() throws {
        let app = try launchAndConnect(arguments: [backSlideArgument])
        let pill = pausedPlayerInLibrary(app)
        let bar = timeline(app)
        XCTAssertTrue(bar.exists)
        XCTAssertEqual(bar.frame.maxX, app.frame.maxX, accuracy: 1, "The timeline is not on the right edge")
        XCTAssertGreaterThan(bar.frame.minY, 40, "The timeline runs into the status bar")
        let frame = pillFrame(pill)
        XCTAssertEqual(frame.maxX, app.frame.maxX, accuracy: 1, "The pill is not flush with the edge")
        XCTAssertEqual(
            pill.buttons["mini-player-cover"].frame.maxX, app.frame.maxX, accuracy: 1,
            "A tap at the screen edge misses the cover")
        XCTAssertLessThan(frame.maxY, app.frame.maxY, "The playback controls have no bottom clearance")
        XCTAssertEqual(bar.frame.maxY, frame.minY, accuracy: 1, "The timeline does not run into the pill")
        XCTAssertEqual(frame.midY, tab(app, "Search").frame.midY, accuracy: 2, "The controls are not in the tab row")
        XCTAssertEqual(
            frame.height, tab(app, "Chronology").frame.height + 8, accuracy: 1,
            "The pill does not match the native capsule height")
        XCTAssertLessThanOrEqual(tab(app, "Search").frame.maxX, frame.minX, "The tabs run under the pill")
        XCTAssertTrue(pill.buttons["mini-player-cover"].exists)
        XCTAssertEqual(pill.buttons["mini-player-pause"].label, "Resume")
        checkTabAndCoverFrames(app, side: .right)
        snap(app, "15b-timeline-right")

        // The cover opens the overlay. The complete pill stays above it.
        openPlayer(app)
        XCTAssertTrue(reveal(app.sliders["position"], in: app).exists, "No position slider in the player")
        XCTAssertTrue(pill.buttons["mini-player-cover"].isHittable)
        snap(app, "15c-player-pill")
        app.buttons["player-handle"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["player-overlay"].firstMatch.waitUntilGone(timeout: 10))
        checkInteractiveBack(app)
        snap(app, "15h-interactive-back-right")
    }

    /// A vertical drag moves the paused music to the place under the finger. A tap plays the movement under it.
    @MainActor
    func testScrubAndTap() throws {
        let app = try launchAndConnect()
        let pill = pausedPlayerInLibrary(app)
        let bar = timeline(app)
        let start = bar.value as? String ?? ""
        let moved = drag(until: bar.value as? String != start) {
            bar.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1))
                .press(forDuration: 0.1, thenDragTo: bar.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95)))
        }
        XCTAssertTrue(moved, "The scrub did not move: \(start)")
        XCTAssertEqual(pill.buttons["mini-player-pause"].label, "Resume", "The scrub started the music")
        snap(app, "15d-scrubbed")

        bar.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.02)).tap()
        let first = expectation(for: NSPredicate(format: "value BEGINSWITH 'Movement 1 of'"), evaluatedWith: bar)
        XCTAssertEqual(XCTWaiter.wait(for: [first], timeout: 5), .completed, bar.value as? String ?? "")
        let pause = pill.buttons["mini-player-pause"]
        if pause.label == "Pause" { pause.tap() }
    }

    /// The scrub label on each edge, beside a scrub pinned in the middle of the bar (specimen .scrub-label).
    @MainActor
    func testScrubLabelOnEitherEdge() throws {
        for side in ["right", "left"] {
            let app = try launchAndConnect(arguments: ["-\(timelineSideKey)", side, "-pinScrub", "0.5"])
            _ = pausedPlayerInLibrary(app)
            let bar = timeline(app)
            XCTAssertTrue(bar.exists)
            XCTAssertEqual(
                side == "right" ? bar.frame.maxX : bar.frame.minX, side == "right" ? app.frame.maxX : 0,
                accuracy: 1, "The timeline is not on the \(side) edge")
            snap(app, side == "right" ? "15j-scrub-label-right" : "15k-scrub-label-left")
            app.terminate()
        }
    }

    /// On the left edge, a swipe from the edge goes back a page or a tab. It never scrubs.
    @MainActor
    func testTimelineOnTheLeft() throws {
        let app = try launchAndConnect(arguments: ["-\(timelineSideKey)", "left", backSlideArgument])
        openRecording(app)
        playPaused(app)
        let bar = timeline(app)
        XCTAssertTrue(bar.exists)
        XCTAssertEqual(bar.frame.minX, 0, accuracy: 1, "The timeline is not on the left edge")
        let pill = app.descendants(matching: .any)["mini-player"].firstMatch
        XCTAssertEqual(pillFrame(pill).minX, 0, accuracy: 1, "The pill is not flush with the left edge")
        checkTabAndCoverFrames(app, side: .left)
        snap(app, "15e-timeline-left")
        expectMovementPlayEdge(app, side: .left)

        let place = bar.value as? String ?? ""
        // The check above scrolls the page. A swipe that starts while the page still moves is no edge swipe.
        XCTAssertTrue(waitUntilStill(app.buttons["Play from here"].firstMatch), "The page kept moving")
        // The title of both pages is the same, so the row of the recording proves the page of the work.
        let recording = app.buttons.matching(identifier: "recording").firstMatch
        // A slow runner can lose a drag.
        for _ in 0..<3 {
            swipeFromLeftEdge(app)
            if recording.waitUntilExists(timeout: 10) { break }
        }
        XCTAssertTrue(recording.exists, "Three swipes did not go back to the work")
        XCTAssertEqual(bar.value as? String, place, "The swipe scrubbed")
        // The timeline side takes the wider inset, so the content keeps clear of the bar.
        let title = drawn(app.buttons["favourite-work"], in: app, side: .left)
        let play = drawn(app.buttons["play-work"], in: app, side: .left)
        expectPageEdges(title, in: app, side: .left, "Work title on the left")
        expectPageEdges(play, in: app, side: .left, trailing: true, "Play on the left")

        back(app, times: 2)
        openTab(app, "Chronology")
        expectBackArrow(app, to: "Composers")
        let summary = swipeBackBetweenTabs(app)
        XCTAssertTrue(
            tab(app, "Library").waitForSelection(timeout: 10), "The swipe did not go back to Library: \(summary)")
        XCTAssertEqual(bar.value as? String, place, "The swipe scrubbed")
        snap(app, "15f-left-back")
        checkInteractiveBack(app)
        snap(app, "15i-interactive-back-left")
    }

    /// A Back swipe under a finger that rests near the middle: the page that leaves stands whole beside the finger,
    /// from the top of the screen to the bottom, over a darker page. The same swipe inside a stack gives the picture of the
    /// system pop, which is the measure of the look.
    @MainActor
    func testBackSwipeHalfWay() throws {
        for (side, dark) in [("right", false), ("left", false), ("right", true), ("left", true)] {
            let look = "half-way-\(side)-\(dark ? "dark" : "light")"
            let app = try launchAndConnect(
                arguments: ["-\(timelineSideKey)", side, backSlideArgument] + (dark ? ["-darkRoom"] : []))
            _ = pausedPlayerInLibrary(app)
            back(app)
            let entry = reveal(app.buttons["library-composers"], in: app)
            XCTAssertTrue(entry.exists && entry.isHittable)
            XCTAssertTrue(waitUntilStill(entry))
            let library = try XCTUnwrap(ScreenPixels(app))
            entry.tap()
            let row = composer(app, "Felix Mendelssohn")
            XCTAssertTrue(waitUntilStill(row))
            let composers = try XCTUnwrap(ScreenPixels(app))
            let system = try heldBackSwipe(app, leaving: composers, picture: "15m-system-pop-\(look)")
            print("System pop, \(look): \(system.measure(over: library))")
            // The finger lifts before the middle, so the page returns.
            if !row.waitUntilExists(timeout: 5) { reveal(entry, in: app).tap() }

            openTab(app, "Chronology")
            expectBackArrow(app, to: "Composers")
            XCTAssertTrue(waitUntilStill(app.buttons["place-back"]))
            let chronology = try XCTUnwrap(ScreenPixels(app))
            let slide = try heldBackSwipe(app, leaving: chronology, picture: "15l-back-\(look)")
            print("Back between tabs, \(look): \(slide.measure(over: composers))")
            XCTAssertEqual(slide.offset, app.frame.width * 0.45, accuracy: 30, "The page is not at the finger, \(look)")
            let systemDimming = system.fullDimming(over: library)
            let slideDimming = slide.fullDimming(over: composers)
            let tolerance = 0.025
            XCTAssertGreaterThan(systemDimming, tolerance, "The system page below is not dimmed, \(look)")
            XCTAssertEqual(slideDimming, systemDimming, accuracy: tolerance, "Back dimming differs from iOS, \(look)")
            // Above the clock and below the home indicator.
            for y in [2, app.frame.height - 3] {
                let below = CGRect(x: app.frame.width * 0.1, y: y, width: app.frame.width * 0.2, height: 1)
                let drop = composers.ground(in: below) - slide.pixels.ground(in: below)
                XCTAssertGreaterThan(drop, 0, "The page below is not dimmed at \(y), \(look)")
                // The corner of the display moves the edge in by its radius at the most.
                let edge = slide.edge(at: y, tolerance: drop / 2)
                XCTAssertGreaterThanOrEqual(edge, slide.offset - 1, "The page passes the finger at \(y), \(look)")
                XCTAssertLessThan(edge, slide.offset + 75, "The page that leaves is cut at \(y), \(look)")
            }
            // The left strip must be the same dimmed page, even beside a timeline on the left.
            let strip = CGRect(x: 12, y: 140, width: 14, height: 300)
            let rest = strip.offsetBy(dx: 0.3 * (slide.width - slide.offset), dy: 0)
            let shade = slideDimming * Double(1 - slide.offset / slide.width)
            let expected = Double(composers.ground(in: rest)) * (1 - shade)
            XCTAssertEqual(Double(slide.pixels.ground(in: strip)), expected, accuracy: 30, "Third page, \(look)")
            // The shadow takes about 1% of the brightness. The dark ground is too dark to show it.
            if !dark {
                XCTAssertLessThan(
                    slide.brightness(before: 3, over: composers), slide.brightness(before: 45, over: composers) - 0.003,
                    "The page that leaves has no shadow")
            }
            if side == "right", !dark {
                XCTAssertTrue(eventually(timeout: 5) { tab(app, "Chronology").isSelected })
                back(app)
                let person = composer(app, "Felix Mendelssohn")
                XCTAssertTrue(waitUntilStill(person))
                person.tap()
                let portrait = app.descendants(matching: .any)["composer-picture"]
                XCTAssertTrue(portrait.waitUntilExists(timeout: 30))
                XCTAssertTrue(waitUntilStill(portrait))
                snap(app, "15l-back-portrait-rest")
                openTab(app, "Chronology")
                expectBackArrow(app, to: "Mendelssohn")
                XCTAssertTrue(waitUntilStill(app.buttons["place-back"]))
                let leaving = try XCTUnwrap(ScreenPixels(app))
                _ = try heldBackSwipe(app, leaving: leaving, picture: "15l-back-portrait-half-way")
            }
            app.terminate()
        }
    }

    /// A favourite that changed after the listener left the Chronology makes its picture old. The swipe must still
    /// show the Chronology under the page, and no empty ground.
    @MainActor
    func testBackSwipeAfterAChangeShowsThePageBelow() throws {
        let app = try launchAndConnect(arguments: [backSlideArgument, "-offlineFavourites"])
        makeChronologyPictureOld(in: app)
        let library = try XCTUnwrap(ScreenPixels(app))
        let slide = try heldBackSwipe(app, leaving: library, picture: "15n-back-after-a-change")
        let below = CGRect(x: 40, y: 120, width: slide.offset - 60, height: 400)
        XCTAssertGreaterThan(slide.pixels.contrast(in: below) ?? 0, 3, "The page below is empty")
        // The finger lifts before the middle, so the page returns.
        XCTAssertTrue(eventually(timeout: 5) { tab(app, "Library").isSelected }, "The cancelled swipe changed the tab")
        XCTAssertTrue(app.buttons["library-composers"].waitUntilExists(timeout: 5))
        app.terminate()

        // A new launch makes the destination picture old again, also for the fast drag.
        let fast = try launchAndConnect(arguments: [backSlideArgument, "-offlineFavourites"])
        makeChronologyPictureOld(in: fast)
        let number = backSlideNumber(fast)
        swipeFromLeftEdge(fast, velocity: .fast)
        XCTAssertTrue(tab(fast, "Chronology").waitForSelection(timeout: 10))
        expectSlide(fast, after: number, following: true)
        snap(fast, "15n-back-after-a-change-fast")
    }

    @MainActor
    private func makeChronologyPictureOld(in app: XCUIApplication) {
        openTab(app, "Chronology")
        expectBackArrow(app, to: "Composers")
        openTab(app, "Library")
        let row = composer(app, "Felix Mendelssohn")
        XCTAssertTrue(waitUntilStill(row))
        row.tap()
        let favourite = app.buttons["favourite-composer"]
        XCTAssertTrue(waitUntilStill(favourite))
        favourite.tap()
        back(app, times: 2)
        expectBackArrow(app, to: "Chronology")
        XCTAssertTrue(waitUntilStill(app.buttons["library-composers"]))
    }

    /// The screen while a finger holds a Back swipe.
    private struct HeldSwipe {
        let pixels: ScreenPixels
        /// The page that leaves, at rest.
        let leaving: ScreenPixels
        /// How far that page has moved, in points.
        let offset: CGFloat
        let width: CGFloat

        /// The first point from which this line shows the page that leaves up to the right edge.
        func edge(at y: CGFloat, tolerance: Int) -> CGFloat {
            pixels.start(of: leaving, movedBy: offset, at: y, tolerance: tolerance)
        }

        /// The brightness of the page below, this far before the edge, as a share of its brightness at rest.
        func brightness(before edge: CGFloat, over below: ScreenPixels) -> Double {
            // The page below has made its part of the 0.3 of the width that it stands to the left at the start.
            pixels.brightness(at: offset - edge, of: below, movedBy: -0.3 * (width - offset), rows: 120...520)
        }

        /// The bright ink or ground gives a measurable shade in either look, clear of the timeline and edge shadow.
        func fullDimming(over below: ScreenPixels) -> Double {
            let rect = CGRect(x: 20, y: 120, width: offset - 65, height: 400)
            let rest = rect.offsetBy(dx: 0.3 * (width - offset), dy: 0)
            let atRest = Double(max(1, below.brightInkOrGround(in: rest)))
            let brightness = Double(pixels.brightInkOrGround(in: rect)) / atRest
            return (1 - brightness) / Double(1 - offset / width)
        }

        func measure(over below: ScreenPixels) -> String {
            let left = Double(1 - offset / width)
            let dimming = (1 - brightness(before: 45, over: below)) / left
            let edge = (1 - brightness(before: 3, over: below)) / left
            return "offset \(offset), full dimming \(dimming), with the shadow at the edge \(edge)"
        }
    }

    private final class HeldScreen: @unchecked Sendable {
        var screenshot: XCUIScreenshot?
    }

    /// Swipes back to just before the middle and takes a picture while the finger rests there. The gesture call spins
    /// the main run loop while it waits, so a timer can take it. The runner can lose a drag, so a swipe that moved
    /// nothing is made again.
    @MainActor
    private func heldBackSwipe(_ app: XCUIApplication, leaving: ScreenPixels, picture: String) throws -> HeldSwipe {
        let width = app.frame.width
        var held: HeldSwipe?
        for _ in 0..<3 where held == nil {
            let screen = HeldScreen()
            let start = Date()
            let timer = Timer(timeInterval: 0.5, repeats: true) { _ in
                MainActor.assumeIsolated {
                    // The drag takes about 1.5 s, and the finger then rests for 3 s.
                    guard screen.screenshot == nil, Date().timeIntervalSince(start) > 2.5 else { return }
                    screen.screenshot = app.screenshot()
                }
            }
            RunLoop.main.add(timer, forMode: .common)
            swipeFromLeftEdge(app, endX: 0.45, velocity: .slow, hold: 3)
            timer.invalidate()
            guard let screenshot = screen.screenshot, let pixels = ScreenPixels(screenshot, width: width) else {
                continue
            }
            let offset = pixels.shift(of: leaving, in: (width * 0.3)...(width * 0.5), right: width - 70)
            if let offset { held = HeldSwipe(pixels: pixels, leaving: leaving, offset: offset, width: width) }
            guard held != nil else { continue }
            let attachment = XCTAttachment(screenshot: screenshot)
            attachment.name = picture
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        return try XCTUnwrap(held, "No picture of three edge swipes shows the page beside the finger: \(picture)")
    }

    /// The first playback enters the timeline from its chosen edge in either look.
    @MainActor
    func testTimelineEntry() throws {
        for (side, dark) in [("right", false), ("left", false), ("right", true), ("left", true)] {
            let look = "\(side)-\(dark ? "dark" : "light")"
            let app = try launchAndConnect(
                arguments: ["-\(timelineSideKey)", side, "-slowTimelineEntry"] + (dark ? ["-darkRoom"] : []))
            openRecording(app)
            let width = app.frame.width
            let start = XCUIScreen.main.screenshot()
            let before = try XCTUnwrap(ScreenPixels(start, width: width))
            let sample = EntryScreens()
            let timer = Timer(timeInterval: 0.1, repeats: true) { _ in
                MainActor.assumeIsolated {
                    if sample.screens.count < 40 { sample.screens.append(XCUIScreen.main.screenshot()) }
                }
            }
            RunLoop.main.add(timer, forMode: .common)
            // The walk slows the same spring so XCTest can see the page between the two ends.
            let deadline = Date().addingTimeInterval(12)
            app.buttons["play-recording"].tap()
            XCTAssertTrue(timeline(app).waitUntilExists(timeout: 10))
            RunLoop.main.run(until: deadline)
            timer.invalidate()
            pause(app)
            let end = XCUIScreen.main.screenshot()
            let after = try XCTUnwrap(ScreenPixels(end, width: width))
            let quarter = Measure.timeline / 4
            let x = side == "left" ? 0 : width - quarter
            let strips = [180.0, 390.0, 600.0].map { y in
                let outer = CGRect(x: x, y: y, width: quarter, height: 100)
                let inner = outer.offsetBy(dx: side == "left" ? 3 * quarter : -3 * quarter, dy: 0)
                return (outer, inner)
            }
            let frames = sample.screens.compactMap { shot -> (XCUIScreenshot, Double)? in
                guard let pixels = ScreenPixels(shot, width: width) else { return nil }
                // Compare colour distances, including the partially transparent pixels during the fade.
                let scores = strips.map { outer, inner in
                    let entered = pixels.entryScore(in: outer, from: before, to: after)
                    let remaining = pixels.entryScore(in: inner, from: after, to: before)
                    return min(entered, remaining)
                }
                return (shot, scores.min() ?? -1)
            }
            let middle = try XCTUnwrap(frames.max { $0.1 < $1.1 }, "No timeline entry frame, \(look)")
            for (shot, name) in [
                (start, "15o-timeline-entry-before-\(look)"),
                (middle.0, "15o-timeline-entry-\(look)"),
                (end, "15o-timeline-entry-after-\(look)"),
            ] {
                let attachment = XCTAttachment(screenshot: shot)
                attachment.name = name
                attachment.lifetime = .keepAlways
                add(attachment)
            }
            XCTAssertGreaterThan(middle.1, 0.01, "No horizontal timeline entry, \(look)")
            app.terminate()
        }
    }

    /// The timer reads and writes these frames on the main actor.
    private final class EntryScreens: @unchecked Sendable {
        var screens: [XCUIScreenshot] = []
    }

    /// The listener picks the edge in Settings.
    @MainActor
    func testTimelineSetting() throws {
        let app = try launchAndConnect(arguments: ["-\(timelineSideKey)", "right"])
        _ = pausedPlayerInLibrary(app)
        openSettings(app)
        XCTAssertTrue(reveal(app.descendants(matching: .any)["timeline-side"].firstMatch, in: app).exists)
        snap(app, "15g-timeline-setting")
    }
}

/// The settings pages and the diagnostic pages.
final class SettingsScreens: ScreensTestCase {
    @MainActor
    func testStayOfflineSwitch() throws {
        let app = try launchAndConnect(openComposers: false)
        openSettings(app)
        reveal(app.buttons["server-connection"], in: app).tap()
        setStayOffline(app, true)
        let state = app.descendants(matching: .any)
            .matching(
                NSPredicate(
                    format: "identifier == 'server-state' AND (label CONTAINS 'Offline' OR value CONTAINS 'Offline')")
            ).firstMatch
        XCTAssertTrue(state.waitUntilExists(timeout: 10), "Connection does not read Offline")
        XCTAssertTrue(app.staticTexts["Klassik does not contact the server. Changes wait on this iPhone."].exists)
        snap(app, "08m-server-stay-offline")
        setStayOffline(app, false)
        XCTAssertTrue(state.waitUntilGone(timeout: 10))
    }

    @MainActor
    func testScrobbles() throws {
        let app = try launchAndConnect()
        openSettings(app)
        let scrobbles = reveal(app.switches["scrobbles"], in: app)
        XCTAssertTrue(scrobbles.isHittable)
        let value = scrobbles.value as? String
        scrobbles.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        XCTAssertNotEqual(scrobbles.value as? String, value)
        snap(app, "08d-scrobbles")
        scrobbles.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        XCTAssertEqual(scrobbles.value as? String, value)
    }

    @MainActor
    func testLocalStorage() throws {
        let app = try launchAndConnect()
        openSettings(app)
        reveal(app.buttons["local-storage"], in: app).tap()
        XCTAssertTrue(app.navigationBars["Local Storage"].waitUntilExists(timeout: 10))
        XCTAssertTrue(app.descendants(matching: .any)["storage-bar"].firstMatch.waitUntilExists(timeout: 10))
        XCTAssertTrue(app.descendants(matching: .any)["storage-album-art"].firstMatch.exists)
        snap(app, "08f-local-storage")
    }

    /// Server Connection shows its rows from what the device knows, and Sign Out asks first.
    @MainActor
    func testServerConnection() throws {
        let app = try launchAndConnect()
        openSettings(app)
        reveal(app.buttons["server-connection"], in: app).tap()
        XCTAssertTrue(app.navigationBars["Server Connection"].waitUntilExists(timeout: 10))
        snap(app, "08m-server-connection")
        let rows = [
            "server-address", "server-username", "server-state", "server-name", "server-classical-tracks",
            "server-classical-albums", "server-other-tracks", "server-last-sync",
        ]
        for identifier in rows {
            XCTAssertTrue(reveal(row(app, identifier), in: app).exists, "No \(identifier) row")
        }
        let signOut = reveal(app.buttons["sign-out"], in: app)
        XCTAssertTrue(signOut.isHittable)
        snap(app, "08n-server-connection-bottom")
        signOut.tap()
        XCTAssertTrue(app.staticTexts["Sign Out"].waitUntilExists(timeout: 5), "No confirmation title")
        let confirm = app.buttons.matching(
            NSPredicate(format: "label BEGINSWITH %@ AND identifier != %@", "Sign Out of ", "sign-out")
        ).firstMatch
        XCTAssertTrue(confirm.waitUntilExists(timeout: 5), "No confirmation")
        snap(app, "08o-server-connection-sign-out")
        confirm.tap()
        XCTAssertTrue(app.buttons["welcome-connect"].waitUntilExists(timeout: 10), "Sign Out did not show Welcome")
    }

    @MainActor
    func testSettings() throws {
        let app = try launchAndConnect()
        // The mini player must leave the last rows free, so something must be playing.
        _ = pausedPlayerInLibrary(app)
        openSettings(app)
        XCTAssertTrue(reveal(app.buttons["diagnostics"], in: app).isHittable)
        bring(row(app, "timeline-side")) { app.swipeDown() }
        snap(app, "08c-settings-top")
        // The groups: Playback, Library, Colour, Advanced settings, About. Each row follows the one before it.
        let order = [
            "timeline-side", "replaygain", "audio-quality-setting", "scrobbles", "close-mp3-gaps", "classical-filter",
            "tagging-guide", "movement-numbers", "partial-works", "swipe-actions",
            "local-storage", "export-backup", "restore-backup", "delete-all-data", "accent",
            "data-enrichment", "server-connection", "diagnostics", "licences", "source-code", "show-tips-again",
        ]
        reveal(row(app, order[0]), in: app)
        for (above, below) in zip(order, order.dropFirst()) {
            let next = reveal(row(app, below), in: app)
            let previous = row(app, above)
            XCTAssertTrue(previous.exists, "\(above) is gone when \(below) shows")
            XCTAssertLessThan(previous.frame.minY, next.frame.minY, "\(below) is not below \(above)")
        }
        snap(app, "08c-settings")
        bring(app.switches["scrobbles"]) { app.swipeDown() }
        XCTAssertTrue(reveal(app.switches["scrobbles"], in: app).exists, "Scrobbles is not in Playback")

        reveal(app.buttons["swipe-actions"], in: app).tap()
        XCTAssertTrue(app.navigationBars["Swipe Actions"].waitUntilExists(timeout: 10))
        // The list shows the buttons as the row does: Play Next left of Add to Queue.
        let playNext = app.staticTexts["Play Next"].firstMatch
        let addToQueue = app.staticTexts["Add to Queue"].firstMatch
        XCTAssertTrue(playNext.waitUntilExists(timeout: 10) && addToQueue.exists, "No swipe left actions")
        XCTAssertLessThan(playNext.frame.minY, addToQueue.frame.minY, "Add to Queue is above Play Next")
        snap(app, "08b-swipe-actions")
    }

    /// The rows keep their ground and ink in the dark room.
    @MainActor
    func testSettingsInTheDarkRoom() throws {
        let app = try launchAndConnect(arguments: ["-darkRoom"])
        openSettings(app)
        XCTAssertTrue(reveal(row(app, "timeline-side"), in: app).exists)
        snap(app, "08c-settings-top-dark")
    }

    /// Licences lists the bundled code and font licences and a note on media credits; a code row opens its text.
    @MainActor
    func testLicences() throws {
        let app = try launchAndConnect()
        openSettings(app)
        reveal(app.buttons["licences"], in: app).tap()
        XCTAssertTrue(app.navigationBars["Licences"].waitUntilExists(timeout: 10))
        let yams = row(app, "licence-Yams")
        XCTAssertTrue(yams.waitUntilExists(timeout: 10), "No Yams row under Code")
        XCTAssertTrue(row(app, "licence-Wittgenstein").exists, "No Wittgenstein row under Fonts")
        XCTAssertLessThan(yams.frame.minY, row(app, "licence-Wittgenstein").frame.minY, "Fonts is above Code")
        let note = app.staticTexts["licences-note"]
        XCTAssertTrue(note.isHittable, "No note on the media credits at the top")
        XCTAssertLessThan(note.frame.maxY, app.staticTexts["Code"].frame.minY, "The note is below Code")
        XCTAssertEqual(
            app.staticTexts["licences-note"].label,
            "The licences of texts, data and pictures are shown where they are used. Pictures may be shown cropped."
        )
        snap(app, "08g-licences")
        yams.tap()
        let text = app.staticTexts["licence-text"]
        XCTAssertTrue(text.waitUntilExists(timeout: 10), "The Yams licence did not open")
        XCTAssertTrue(text.label.contains("MIT"), "The Yams licence is not the MIT text")
        snap(app, "08h-licence-text")
    }

    /// The drawn ink of the page title, after the push has settled.
    @MainActor
    func titleInk(_ title: String, in app: XCUIApplication) -> CGRect {
        let heading = app.staticTexts.matching(
            NSPredicate(format: "identifier == %@ AND label == %@", "page-heading", title)
        ).firstMatch
        XCTAssertTrue(heading.waitUntilExists(timeout: 10), "No title \(title)")
        var last = heading.frame
        var same = 0
        XCTAssertTrue(
            eventually(timeout: 3) {
                let frame = heading.frame
                same = frame == last ? same + 1 : 0
                last = frame
                return same >= 3 && heading.isHittable && frame.minX >= 0
            }, "The title kept moving")
        return drawn(heading, in: app)
    }

    /// The accent switch recolours the app at once.
    @MainActor
    func testAccent() throws {
        let app = try launchAndConnect()
        openSettings(app)
        // The Timeline picker sits at the top and the accent further down, so the check reads it from the top.
        let timelinePicker = app.buttons["timeline-side"]
        let claret = try XCTUnwrap(pickerInk(timelinePicker, in: app), "No accent ink in the Timeline picker")
        XCTAssertGreaterThan(claret.red, claret.green, "The Timeline picker is not claret: \(claret)")
        let accent = reveal(app.buttons["accent"], in: app)
        XCTAssertTrue(accent.label.contains("Claret"), accent.label)
        accent.tap()
        let green = app.buttons["Bottle Green"].firstMatch
        XCTAssertTrue(green.waitUntilExists(timeout: 5))
        XCTAssertTrue(app.buttons["Plum"].firstMatch.exists)
        green.tap()
        XCTAssertTrue(eventually(timeout: 5) { accent.label.contains("Bottle Green") }, accent.label)
        // Another picker on the page takes the new family at once, not only the picker that changed.
        // The picker must be clear of the top bar, where the soft edge washes out its ink.
        let bar = app.navigationBars.firstMatch
        for _ in 0..<6 where !timelinePicker.isHittable || timelinePicker.frame.minY < bar.frame.maxY {
            app.swipeDown()
        }
        var picked = pickerInk(timelinePicker, in: app)
        XCTAssertTrue(
            eventually(timeout: 5) {
                picked = pickerInk(timelinePicker, in: app)
                return picked.map { $0.green > $0.red } ?? false
            }, "The Timeline picker keeps claret after Bottle Green: \(String(describing: picked))")
        reveal(accent, in: app).tap()
        let plum = app.buttons["Plum"].firstMatch
        XCTAssertTrue(plum.waitUntilExists(timeout: 5))
        plum.tap()
        XCTAssertTrue(eventually(timeout: 5) { accent.label.contains("Plum") }, accent.label)
        snap(app, "08i-accent-plum")
        back(app)
        XCTAssertTrue(app.buttons["library-settings"].waitUntilExists(timeout: 10))
        snap(app, "08j-library-plum")
    }

    /// The mean accent ink of a picker value: the trailing half of its row holds the value and its chevron.
    @MainActor
    func pickerInk(_ picker: XCUIElement, in app: XCUIApplication) -> (red: Int, green: Int, blue: Int)? {
        guard let (shown, screen) = stillPicture(of: picker, in: app) else { return nil }
        let frame = shown.offsetBy(dx: -app.frame.minX, dy: -app.frame.minY)
        let value = CGRect(x: frame.midX, y: frame.minY, width: frame.width / 2, height: frame.height)
        return screen.accentInk(in: value)
    }

    /// Delete All Data asks first, then returns to Welcome.
    @MainActor
    func testDeleteAllData() throws {
        let app = try launchAndConnect()
        _ = pausedPlayerInLibrary(app)
        openSettings(app)
        let source = reveal(app.buttons["delete-all-data"], in: app)
        XCTAssertTrue(source.isHittable, "Delete All Data is not available")
        let sourceFrame = source.frame
        let confirm = app.buttons.matching(
            NSPredicate(format: "label == %@ AND identifier != %@", "Delete All Data", "delete-all-data")
        ).firstMatch
        XCTAssertFalse(confirm.exists, "The dialog opened without a tap")
        source.tap()
        XCTAssertTrue(confirm.waitUntilExists(timeout: 5), "No confirmation")
        let title = app.staticTexts["Delete All Data?"].firstMatch
        let message = app.staticTexts.matching(
            NSPredicate(format: "label BEGINSWITH %@", "This deletes all Klassik data for every account on this iPhone")
        ).firstMatch
        snap(app, "08k-delete-all-data")
        // iOS fits the popover beside its source when there is too little space above or below it.
        for element in [title, message, confirm] {
            XCTAssertTrue(element.exists && !element.frame.isEmpty && app.frame.contains(element.frame))
        }
        let text = message.label.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        XCTAssertTrue(
            text.range(
                of:
                    #"^This deletes all Klassik data for every account on this iPhone, including: [0-9]+ notes? [0-9]+ unsent plays? Your server and exported files stay unchanged\. Your library and the favourites on your server come back when you sign in again\.$"#,
                options: .regularExpression
            ) != nil, "The dialog does not show the complete loss message: \(text)")
        XCTAssertTrue(confirm.isHittable && confirm.isEnabled, "The confirmation cannot be tapped")
        // The left margin beside the source is clear of the popover and the source button.
        let outside = app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: (sourceFrame.minX - app.frame.minX) / 2, dy: sourceFrame.midY - app.frame.minY))
        outside.tap()
        XCTAssertTrue(confirm.waitUntilGone(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["mini-player"].firstMatch.exists)
        XCTAssertTrue(app.navigationBars["Settings"].exists)
        XCTAssertTrue(reveal(source, in: app).isHittable, "Cancellation did not return to the source row")
        source.tap()
        XCTAssertTrue(confirm.waitUntilExists(timeout: 5))
        XCTAssertTrue(confirm.isHittable && confirm.isEnabled)
        confirm.tap()
        XCTAssertTrue(app.buttons["welcome-connect"].waitUntilExists(timeout: 30), "Deletion did not show Welcome")
        XCTAssertFalse(confirm.exists, "The confirmation stayed after deletion")
        XCTAssertFalse(app.descendants(matching: .any)["mini-player"].firstMatch.exists)
    }

    /// Export Backup opens the share sheet with the backup file. Restore Backup opens the system dialog that picks a
    /// file.
    @MainActor
    func testBackupDialogs() throws {
        let app = try launchAndConnect()
        openSettings(app)
        reveal(app.buttons["export-backup"], in: app).tap()
        let save = systemDialogCancel(app)
        snap(app, "08p-export-backup")
        closeSystemDialog(save, in: app)
        reveal(app.buttons["restore-backup"], in: app).tap()
        let pick = systemDialogCancel(app)
        snap(app, "08q-restore-backup")
        closeSystemDialog(pick, in: app)
        XCTAssertTrue(app.navigationBars["Settings"].exists, "The dialogs left Settings")
    }

    @MainActor
    func testFilter() throws {
        let app = try launchAndConnect()
        _ = pausedPlayerInLibrary(app)
        openSettings(app)
        reveal(app.buttons["classical-filter"], in: app).tap()
        let field = app.textFields["filter-narrow"]
        XCTAssertTrue(field.waitUntilExists(timeout: 10))
        let bar = app.tabBars["tab-row"]
        let barFrame = bar.frame
        let lineFrame = timeline(app).frame
        let pill = app.descendants(matching: .any)["mini-player"].firstMatch
        let controlsFrame = pillFrame(pill)
        let chronology = tab(app, "Chronology")
        let labelsBefore = ScreenPixels(app)
        snap(app, "09-filter")
        field.tap()
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitUntilExists(timeout: 10))
        XCTAssertEqual(bar.frame.minY, barFrame.minY, accuracy: 2)
        XCTAssertEqual(timeline(app).frame.minY, lineFrame.minY, accuracy: 2)
        XCTAssertEqual(timeline(app).frame.maxY, lineFrame.maxY, accuracy: 2)
        XCTAssertEqual(pillFrame(pill).minY, controlsFrame.minY, accuracy: 2)
        XCTAssertLessThan(keyboard.frame.minY, barFrame.minY)
        XCTAssertLessThanOrEqual(field.frame.maxY, keyboard.frame.minY)
        snap(app, "09a-filter-keyboard")
        let original = field.value as? String
        field.typeText("\n")
        XCTAssertTrue(keyboard.waitUntilGone(timeout: 10))
        XCTAssertTrue(field.isHittable)
        XCTAssertEqual(field.value as? String, original)
        XCTAssertEqual(timeline(app).frame.maxY, lineFrame.maxY, accuracy: 2)
        // The tab labels show in full again: the label row of the Chronology tab looks as before the keyboard.
        let labelRow = chronology.frame.divided(atDistance: chronology.frame.height * 0.35, from: .maxYEdge).slice
        var share = 1.0
        for _ in 0..<6 {
            if let before = labelsBefore, let after = ScreenPixels(app) {
                share = after.differingShare(in: labelRow, from: before)
            }
            if share < 0.02 { break }
            Thread.sleep(forTimeInterval: 0.5)
        }
        XCTAssertLessThan(share, 0.02, "The Chronology tab label changed after the keyboard closed")
        snap(app, "09b-keyboard-closed")
    }

    /// Each edit of the paragraph shows new totals: a tap on a chip removes its term, a tap on a listed term adds it.
    @MainActor
    func testClassicalFilter() throws {
        let app = try launchAndConnect()
        // Every page title sits at the same gap under the bar: grouped Settings and the Classical Filter form.
        openSettings(app)
        let settingsTitle = titleInk("Settings", in: app)
        reveal(app.buttons["classical-filter"], in: app).tap()
        XCTAssertTrue(app.navigationBars["Classical Filter"].waitUntilExists(timeout: 10))
        let filterTitle = titleInk("Classical Filter", in: app)
        XCTAssertEqual(settingsTitle.minY, filterTitle.minY, accuracy: 2, "Classical Filter title gap")

        let totals = app.staticTexts["filter-totals"]
        XCTAssertTrue(totals.waitUntilExists(timeout: 10), "No totals")
        // A no-break space ties each number to its word.
        func shown() -> String { totals.label.replacingOccurrences(of: "\u{00A0}", with: " ") }
        let standard = shown()
        XCTAssertTrue(standard.hasPrefix("6 composers, "), standard)
        XCTAssertTrue(standard.hasSuffix(" works, 8 albums"), standard)
        XCTAssertEqual(app.staticTexts["filter-server-albums"].label, "of 10 albums on the server")
        let chips = app.buttons.matching(identifier: "filter-chip")
        XCTAssertEqual(chips.count, 2)
        let restore = app.buttons["restore-default-filter"]
        XCTAssertFalse(reveal(restore, in: app).isEnabled, "The default filter offers its return")
        snap(app, "09c-classical-filter")
        bring(totals) { app.swipeDown() }

        chips.firstMatch.tap()
        XCTAssertTrue(eventually(timeout: 5) { chips.count == 1 }, "A tap on a chip left its term")
        chips.firstMatch.tap()
        XCTAssertTrue(
            eventually(timeout: 10) { shown() == "0 composers, 0 works, 0 albums" },
            "An empty filter lets \(shown()) through")
        snap(app, "09d-classical-filter-empty")

        // Without a condition the picker holds the genres of the whole server.
        let terms = app.buttons.matching(identifier: "filter-term")
        func term(_ name: String) -> XCUIElement {
            terms.matching(NSPredicate(format: "label BEGINSWITH %@", name + ",")).firstMatch
        }
        func scrollToTop() {
            bring(totals) { app.swipeDown() }
        }
        XCTAssertTrue(term("Jazz").waitUntilExists(timeout: 5), "The picker lists no Jazz")
        let electronic = reveal(term("Electronic"), in: app)
        XCTAssertEqual(electronic.label, "Electronic, 1")
        electronic.tap()
        XCTAssertTrue(eventually(timeout: 5) { chips.count == 1 }, "A tap on a genre added no chip")
        scrollToTop()
        app.buttons["filter-or"].firstMatch.tap()
        // The open condition widens to one more album for each genre, and each new chip shows it. Only the piano album
        // has WORK tags, so "has a work" keeps one of the three.
        for (genre, count) in [("Jazz", 2), ("Classical > Piano", 3)] {
            let row = reveal(term(genre), in: app)
            XCTAssertTrue(eventually(timeout: 5) { row.label == "\(genre), \(count)" }, row.label)
            row.tap()
            XCTAssertTrue(eventually(timeout: 5) { chips.count == count }, "\(genre) joined no condition")
            scrollToTop()
        }
        let added = app.descendants(matching: .any)["filter-added"].firstMatch
        XCTAssertTrue(added.waitUntilExists(timeout: 5), "The or term shows no count")
        XCTAssertEqual(added.label, "adds 1 album")
        let scopes = app.descendants(matching: .any)["filter-scopes"].firstMatch
        app.buttons["filter-or"].firstMatch.tap()
        scopes.buttons["Tags"].tap()
        reveal(term("has a work"), in: app).tap()
        scrollToTop()
        let loss = app.descendants(matching: .any)["filter-loss"].firstMatch
        XCTAssertTrue(loss.waitUntilExists(timeout: 5), "The page names no loss at has a work")
        XCTAssertTrue(loss.label.hasPrefix("Has a work keeps 1 of 3 albums."), loss.label)
        snap(app, "09f-classical-filter-loss")
        app.links["Remove has a work"].firstMatch.tap()
        XCTAssertTrue(loss.waitUntilGone(timeout: 5), "The loss stays without its term")
        XCTAssertEqual(chips.count, 3)
        for left in [2, 1, 0] {
            chips.firstMatch.tap()
            XCTAssertTrue(eventually(timeout: 5) { chips.count == left }, "A tap on a chip left its term")
        }
        scopes.buttons["Genres"].tap()

        let field = app.textFields["filter-narrow"]
        reveal(field, in: app).tap()
        field.typeText("classical\n")
        let contains = term("contains classical")
        XCTAssertTrue(contains.waitUntilExists(timeout: 5), "Typed text offers no contains term")
        XCTAssertTrue(app.keyboards.firstMatch.waitUntilGone(timeout: 5))
        snap(app, "09e-classical-filter-typed")
        reveal(contains, in: app).tap()
        XCTAssertTrue(eventually(timeout: 5) { chips.count == 1 }, "A tap on a term added no chip")
        XCTAssertTrue(contains.waitUntilGone(timeout: 5), "A pick left the text in the field")

        scopes.buttons["Tags"].tap()
        for tag in ["has a composer", "has a work"] { reveal(term(tag), in: app).tap() }
        XCTAssertTrue(eventually(timeout: 5) { chips.count == 3 })
        reveal(restore, in: app).tap()
        scrollToTop()
        XCTAssertTrue(eventually(timeout: 10) { shown() == standard }, "The default filter lets \(shown()) through")
        XCTAssertEqual(chips.count, 2)
    }

    /// The guide counts the albums with each tag. A tag that some album lacks opens the list of those albums.
    @MainActor
    func testTaggingGuide() throws {
        let app = try launchAndConnect()
        openSettings(app)
        openTaggingGuide(app)
        XCTAssertTrue(waitUntilStill(row(app, "guide-work")))
        snap(app, "09g-tagging-guide")
        // The two albums that are not classical pass no genre condition, so they lower no count.
        for (tag, count) in [
            ("composer", "8 of 8 albums"), ("work", "8 of 8 albums"), ("genre", "10 of 10 albums"),
            ("movementName", "6 of 6 albums"), ("movementNumber", "6 of 6 albums"),
        ] {
            XCTAssertEqual(reveal(row(app, "guide-\(tag)"), in: app).value as? String, count, tag)
            XCTAssertFalse(app.buttons["guide-\(tag)"].exists, "\(tag) opens a list without an album")
        }
        reveal(row(app, "full-guide"), in: app)
        snap(app, "09h-tagging-guide-bottom")
        back(app)

        // Without a genre condition every album of the server counts.
        reveal(app.buttons["classical-filter"], in: app).tap()
        let chips = app.buttons.matching(identifier: "filter-chip")
        XCTAssertTrue(chips.firstMatch.waitUntilExists(timeout: 10))
        chips.firstMatch.tap()
        XCTAssertTrue(eventually(timeout: 5) { chips.count == 1 }, "A tap on a chip left its term")
        back(app)
        openTaggingGuide(app)
        let work = app.buttons["guide-work"]
        XCTAssertTrue(
            eventually(timeout: 10) { work.exists && work.value as? String == "8 of 10 albums" },
            "Work shows \(row(app, "guide-work").value ?? "no count")")
        snap(app, "09i-tagging-guide-lacking")
        work.tap()
        XCTAssertTrue(app.navigationBars["Albums to Tag"].waitUntilExists(timeout: 10))
        XCTAssertEqual(app.staticTexts["albums-to-tag-count"].label, "2 albums have a track without Work.")
        // Has a work keeps both out of the app, so neither has a page.
        let closed = app.descendants(matching: .any).matching(identifier: "closed-album")
        XCTAssertTrue(eventually(timeout: 10) { closed.count == 2 }, "The list shows \(closed.count) albums")
        snap(app, "09j-albums-to-tag")
        back(app, times: 2)

        // An album that the filter lets in opens its page.
        reveal(app.buttons["classical-filter"], in: app).tap()
        XCTAssertTrue(chips.firstMatch.waitUntilExists(timeout: 10))
        chips.firstMatch.tap()
        pickTerm("Jazz", in: app)
        back(app)
        openTaggingGuide(app)
        XCTAssertTrue(eventually(timeout: 10) { work.exists && work.value as? String == "0 of 1 album" })
        work.tap()
        let album = app.buttons["album"].firstMatch
        XCTAssertTrue(album.waitUntilExists(timeout: 10), "An album of the app opens nothing")
        snap(app, "09k-albums-to-tag-open")
        album.tap()
        XCTAssertTrue(app.buttons["play-recording"].waitUntilExists(timeout: 10), "The line opens no album page")
    }

    /// At the largest text size the counts move under the texts, and the dark room keeps ground and ink.
    @MainActor
    func testTaggingGuideAtTheLargestTextInTheDarkRoom() throws {
        let app = try launchAndConnect(
            openComposers: false,
            arguments: [
                "-darkRoom", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
            ])
        openSettings(app)
        // The pages are many screens long at this size, so one call of `reveal` can end too early.
        func scroll(to element: XCUIElement) {
            let tabs = app.descendants(matching: .any)["tab-row"].firstMatch
            for _ in 0..<4 {
                if element.exists, app.frame.contains(element.frame),
                    !tabs.exists || element.frame.maxY <= tabs.frame.minY
                {
                    return
                }
                reveal(element, in: app)
            }
        }
        scroll(to: app.buttons["tagging-guide"])
        openTaggingGuide(app)
        XCTAssertTrue(app.staticTexts["page-heading"].waitUntilExists(timeout: 10))
        snap(app, "09l-tagging-guide-ax5-dark")
        scroll(to: row(app, "guide-composer"))
        snap(app, "09m-tagging-guide-ax5-dark-tag")
        for tag in ["composer", "work", "movementName"] {
            let line = row(app, "guide-\(tag)")
            scroll(to: line)
            try expectCountUnderText(of: line, in: app)
        }
        let full = row(app, "full-guide")
        scroll(to: full)
        XCTAssertTrue(full.exists && full.isHittable, "A scroll does not reach the full guide")
        snap(app, "09n-tagging-guide-ax5-dark-bottom")
    }

    /// VoiceOver reads a guide row as one element, so only the picture shows where the count stands. The last line of
    /// the row must be a count such as "8 of 8": three words from the leading edge, the outer two one equal digit.
    @MainActor
    private func expectCountUnderText(of line: XCUIElement, in app: XCUIApplication) throws {
        let frame = line.frame
        // The accessibility frame includes the card padding and divider. Sample inside the card and above the
        // divider, with enough height for the full digits at AX5.
        let lastLine = CGRect(x: frame.minX + 16, y: frame.maxY - 64, width: frame.width - 16, height: 56)
        let tabs = app.descendants(matching: .any)["tab-row"].firstMatch
        XCTAssertTrue(app.frame.contains(lastLine) && (!tabs.exists || lastLine.maxY <= tabs.frame.minY))
        // The gaps between letters are narrower than 7 points, and the gaps between words are wider.
        let words = try XCTUnwrap(ScreenPixels(app)).inkGroups(in: lastLine, gap: 7)
        let found = "\(line.identifier): the last line has the words \(words) in \(frame)"
        guard words.count == 3 else { return XCTFail(found) }
        XCTAssertEqual(words[0].lowerBound, frame.minX + 20, accuracy: 8, found)
        let digits = [words[0], words[2]].map { $0.upperBound - $0.lowerBound }
        XCTAssertEqual(digits[0], digits[1], accuracy: 1, found)
    }

    @MainActor
    private func openTaggingGuide(_ app: XCUIApplication) {
        reveal(app.buttons["tagging-guide"], in: app).tap()
        XCTAssertTrue(app.navigationBars["How to Tag"].waitUntilExists(timeout: 10))
    }

    @MainActor
    func testDiagnostics() throws {
        let app = try launchAndConnect()
        // Diagnostics checks that the mini player leaves the last row free, so something must be playing.
        let bar = pausedPlayerInLibrary(app)
        openSettings(app)
        reveal(app.buttons["diagnostics"], in: app).tap()
        XCTAssertTrue(app.staticTexts["Diagnostics"].waitUntilExists(timeout: 10))
        XCTAssertTrue(app.descendants(matching: .any)["opensubsonic"].waitUntilExists(timeout: 10))
        snap(app, "11-diagnostics")
        let signOut = reveal(app.buttons["Sign Out"], in: app)
        XCTAssertTrue(signOut.isHittable)
        XCTAssertLessThanOrEqual(signOut.frame.maxY, bar.frame.minY, "The mini player covers the last row.")
        snap(app, "12-diagnostics-bottom")

        let showTaps = reveal(app.switches["show-taps"], in: app)
        showTaps.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        let on = expectation(for: NSPredicate(format: "value == '1'"), evaluatedWith: showTaps)
        XCTAssertEqual(XCTWaiter.wait(for: [on], timeout: 10), .completed, "\(showTaps.value ?? "nil")")
        snap(app, "12a-show-taps")
    }
}

/// What every area needs: the fixture server, the MusicBrainz answers, and the steps that several tests share.
/// The screens workflow passes the server through TEST_RUNNER_KLASSIK_* variables.
class ScreensTestCase: XCTestCase {
    override func setUpWithError() throws {
        try super.setUpWithError()
        // A failed launch must stop before later queries use an invalid app process.
        continueAfterFailure = false
    }

    /// The accent ink in the drawn frame of an element. Text and hairlines are grey, so a result means that the
    /// element draws a colour: a control tint, for one.
    @MainActor
    func accentInk(of element: XCUIElement, in app: XCUIApplication) throws -> (red: Int, green: Int, blue: Int)? {
        // A missing screenshot must fail the test, not read as "no accent ink".
        let (frame, screen) = try XCTUnwrap(
            stillPicture(of: element, in: app), "No screenshot to read the heading colour from")
        return screen.accentInk(in: frame.offsetBy(dx: -app.frame.minX, dy: -app.frame.minY))
    }

    /// MusicBrainz answers for the fixture works, shaped like real ones, by the keys of `Enrichment.stubKey`.
    /// Bach, Brahms and the nocturnes get no answer, as if MusicBrainz had no match.
    static let musicBrainz: String = {
        let beethoven = "1f9df192-a621-4f54-8850-2c5373b7eac9"
        let mendelssohn = "0e85eb79-1c05-44ba-827c-7b259a3d941a"
        let mozart = "b972f589-fb0e-474e-b64a-803b0364fa75"
        let fifth = "6efdb083-5bff-465e-b07d-41925e877788"
        let concerto = "c230858f-8b2b-3e77-aa3e-777743980263"
        let k467 = "f210c793-f668-413c-8821-3628b3c55483"
        let chopin = "09ff1fe8-d61c-4b98-bb82-18487c74d7b7"
        func listed(_ id: String, _ title: String, _ begin: String) -> String {
            #"{"id":"\#(id)","title":"\#(title)","relations":[{"type":"composer","direction":"backward","begin":"\#(begin)","artist":{"id":"\#(chopin)"}}]}"#
        }
        func work(_ id: String, _ title: String, _ begin: String, _ end: String, _ composer: String) -> String {
            """
            {"id":"\(id)","title":"\(title)","relations":[{"type":"composer","direction":"backward",\
            "begin":"\(begin)","end":"\(end)","artist":{"id":"\(composer)"}}]}
            """
        }
        let bodies = [
            "work/\(fifth)": work(fifth, "Symphony no. 5 in C minor, op. 67", "1804", "1808", beethoven),
            "work?\"op. 64\" AND artist:\"Mendelssohn\"": """
            {"works":[{"id":"\(concerto)","score":95,"title":"Violinkonzert in e-Moll, op. 64"}]}
            """,
            "work/\(concerto)": work(concerto, "Violinkonzert in e-Moll, op. 64", "1844", "1844", mendelssohn),
            "work?\"K. 467\" AND artist:\"Mozart\"": """
            {"works":[{"id":"\(k467)","score":100,"title":"Klavierkonzert Nr. 21 C-Dur, K. 467"},\
            {"id":"29d6128d-d64e-4db0-a099-4a8b79331d46","score":96,"title":"Klavierkonzert Nr. 21, K. 467 „Elvira Madigan“"}]}
            """,
            "work/\(k467)": work(k467, "Klavierkonzert Nr. 21 C-Dur, K. 467", "1785", "1785", mozart),
            // The nocturnes come from one list of Chopin's works, not from one search each.
            "work?artist=\(chopin)&offset=0": """
            {"work-count":4,"works":[\([
                listed("00000000-0000-4000-8000-000000000011", "Nocturne in B‐flat minor, op. 9 no. 1", "1830"),
                listed("00000000-0000-4000-8000-000000000012", "Nocturne in E‐flat major, op. 9 no. 2", "1831"),
                listed("00000000-0000-4000-8000-000000000013", "Nocturne in F major, op. 15 no. 1", "1832"),
                listed(
                    "00000000-0000-4000-8000-000000000014",
                    "Nocturne no. 20 in C‐sharp minor “Reminiscence”, op. posth. 1 no. 16, KKIVa/16", "1830"),
            ].joined(separator: ","))]}
            """,
            "artist?(artist:\"Frédéric Chopin\" OR alias:\"Frédéric Chopin\") AND type:person": """
            {"artists":[{"id":"\(chopin)","name":"Fryderyk Chopin","score":100}]}
            """,
        ]
        return String(decoding: try! JSONEncoder().encode(bodies), as: UTF8.self)
    }()

    /// Wikidata, Commons and Wikipedia answers for Mendelssohn, shaped like the live ones, as pairs of the text
    /// that the URL holds and the body. The Commons answer names thumb.wikimedia.org, as the live one does.
    /// Every other person gets no answer, as if Wikidata had none.
    static let people: String = {
        let mendelssohn = "0e85eb79-1c05-44ba-827c-7b259a3d941a"
        let entity = """
            {"entities":{"Q46096":{"id":"Q46096","labels":{"en":{"value":"Felix Mendelssohn"}},\
            "descriptions":{"en":{"value":"German composer and conductor"}},\
            "claims":{"P569":[{"rank":"normal","mainsnak":{"datavalue":{"value":{"time":"+1809-02-03T00:00:00Z","precision":11}}}}],\
            "P570":[{"rank":"normal","mainsnak":{"datavalue":{"value":{"time":"+1847-11-04T00:00:00Z","precision":11}}}}],\
            "P18":[{"rank":"normal","mainsnak":{"datavalue":{"value":"Fixture portrait.png"}}}]},\
            "sitelinks":{"enwiki":{"title":"Felix Mendelssohn"}}}}}
            """
        // Four more composers with life dates and a work period start (P2031), so that the Chronology has
        // contemporaries. Each is found by name with the composer occupation.
        func composer(_ qid: String, _ name: String, _ born: String, _ died: String, _ active: String) -> [[String]] {
            func date(_ property: String, _ year: String) -> String {
                #""\#(property)":[{"rank":"normal","mainsnak":{"datavalue":{"value":{"time":"+\#(year)-01-01T00:00:00Z","precision":9}}}}]"#
            }
            let entity = """
                {"entities":{"\(qid)":{"id":"\(qid)","labels":{"en":{"value":"\(name)"}},\
                "descriptions":{"en":{"value":"composer"}},\
                "claims":{\(date("P569", born)),\(date("P570", died)),\(date("P2031", active))}}}}
                """
            return [
                ["\"\(name)\" haswbstatement:P106", #"{"query":{"search":[{"title":"\#(qid)"}]}}"#],
                ["ids=\(qid)&props=labels|descriptions|claims", entity],
                ["ids=\(qid)&props=labels|descriptions", entity],
            ]
        }
        // Wikidata gives the composer occupation to Beethoven's relatives and friends, so his name search finds
        // them too, as the live search does. His grandfather has his full name.
        let beethovenHits = [
            ("Q255", "Ludwig van Beethoven", "German composer (1770-1827)"),
            ("Q12368917", "Ludwig van Beethoven", "grandfather of composer Ludwig van Beethoven"),
            ("Q2153541", "Johann van Beethoven", "father of Ludwig van Beethoven"),
            ("Q64862", "Anton Schindler", "Associate, secretary, and early biographer of Ludwig van Beethoven"),
            ("Q6374627", "Kaspar Anton Karl van Beethoven", "German composer, brother of Ludwig van Beethoven"),
            ("Q472851", "Count Ferdinand Ernst Gabriel von Waldstein", "British Army general (1762-1823)"),
            ("Q6216444", "Johanna van Beethoven", "Beethoven's sister-in-law"),
        ]
        let beethovenLabels = beethovenHits.map { qid, name, description in
            #""\#(qid)":{"id":"\#(qid)","labels":{"en":{"value":"\#(name)"}},"descriptions":{"en":{"value":"\#(description)"}}}"#
        }
        let beethoven: [[String]] = [
            [
                "\"Ludwig van Beethoven\"",
                #"{"query":{"search":["# + beethovenHits.map { #"{"title":"\#($0.0)"}"# }.joined(separator: ",")
                    + "]}}",
            ],
            [
                "ids=" + beethovenHits.map(\.0).joined(separator: "|"),
                #"{"entities":{"# + beethovenLabels.joined(separator: ",") + "}}",
            ],
        ]
        let pairs: [[String]] =
            beethoven
            + composer("Q254", "Wolfgang Amadeus Mozart", "1756", "1791", "1761")
            + composer("Q255", "Ludwig van Beethoven", "1770", "1827", "1782")
            + composer("Q1268", "Frédéric Chopin", "1810", "1849", "1817")
            + composer("Q7294", "Johannes Brahms", "1833", "1897", "1851")
            + [
                ["haswbstatement:P434=\(mendelssohn)", #"{"query":{"search":[{"title":"Q46096"}]}}"#],
                ["\"Felix Mendelssohn\" haswbstatement:P106", #"{"query":{"search":[{"title":"Q46096"}]}}"#],
                // The first rule that matches answers: the longer text goes first. A search reads the same body.
                ["ids=Q46096&props=labels|descriptions|claims", entity],
                ["ids=Q46096&props=labels|descriptions", entity],
                ["page/summary/Felix_Mendelssohn", #"{"extract":"Felix Mendelssohn was a German composer."}"#],
                [
                    "commons.wikimedia.org/w/api.php",
                    """
                    {"query":{"pages":{"1":{"imageinfo":[{"thumburl":\
                    "https://upload.wikimedia.org/wikipedia/commons/thumb/f/f0/Fixture_portrait.jpg/1280px-Fixture_portrait.jpg",\
                    "url":"https://upload.wikimedia.org/wikipedia/commons/f/f0/Fixture_portrait.jpg","width":3000,"height":4000,\
                    "descriptionurl":"https://commons.wikimedia.org/wiki/File:Fixture_portrait.png","extmetadata":{\
                    "Artist":{"value":"<a href=\\"//x\\">Fixture Studio</a>"},"LicenseShortName":{"value":"Public domain"}}}]}}}}
                    """,
                ],
                // Any other name finds nobody.
                ["list=search", #"{"query":{"search":[]}}"#],
            ]
        return String(decoding: try! JSONEncoder().encode(pairs), as: UTF8.self)
    }()

    static let personChoicePeople: String = {
        let performerEntities =
            #"{"entities":{"Q900000001":{"labels":{"en":{"value":"Carl Fixture"}},"descriptions":{"en":{"value":"Fixture zoologist"}},"claims":{}},"Q900000002":{"labels":{"en":{"value":"Carl Fixture"}},"descriptions":{"en":{"value":"Fixture conductor"}},"claims":{}}}}"#
        let performer: [[String]] = [
            ["\"Carl Fixture\"", #"{"query":{"search":[{"title":"Q900000001"},{"title":"Q900000002"}]}}"#],
            ["ids=Q900000001", performerEntities],
            ["ids=Q900000002", performerEntities],
        ]
        let base = try! JSONDecoder().decode([[String]].self, from: Data(people.utf8))
        return String(decoding: try! JSONEncoder().encode(performer + base), as: UTF8.self)
    }()

    /// The people, and the answers for the article of the Fifth. A `search` of "{}" is no answer.
    static func workArticle(
        search: String = #"{"query":{"search":[{"title":"Q188709"}]}}"#, lead: String = ""
    ) -> String {
        let fifth = "6efdb083-5bff-465e-b07d-41925e877788"
        let answers: [[String]] = [
            ["P435=\(fifth)", search],
            [
                "ids=Q188709&props=claims|sitelinks",
                #"{"entities":{"Q188709":{"claims":{"P435":[{"mainsnak":{"datavalue":{"value":"\#(fifth)"}}}],"#
                    + #""P31":[{"mainsnak":{"datavalue":{"value":{"id":"Q105543609"}}}}]},"#
                    + #""sitelinks":{"enwiki":{"title":"Symphony No. 5"}}}}}"#,
            ],
            [
                "prop=extracts",
                #"{"query":{"pages":{"1":{"title":"Symphony No. 5","extract":"\#(lead)","#
                    + #""pageprops":{"wikibase_item":"Q188709"}}}}}"#,
            ],
        ]
        let base = try! JSONDecoder().decode([[String]].self, from: Data(people.utf8))
        return String(decoding: try! JSONEncoder().encode(answers + base), as: UTF8.self)
    }

    func fixtureRequest(_ method: String, _ query: [URLQueryItem]) throws -> Data {
        try XCTUnwrap(fixtureAnswer(method, query, timeout: 30), "\(method) gave no answer")
    }

    /// Nil when no answer comes. It records no failure, so a caller can ask again.
    private func fixtureAnswer(_ method: String, _ query: [URLQueryItem], timeout: TimeInterval) throws -> Data? {
        let env = ProcessInfo.processInfo.environment
        guard let server = env["KLASSIK_SERVER_URL"] else { throw XCTSkip("No fixture server configured") }
        let password = Data((env["KLASSIK_PASSWORD"] ?? "").utf8).map { String(format: "%02x", $0) }.joined()
        var url = try XCTUnwrap(URLComponents(string: "\(server)/rest/\(method)"))
        url.queryItems =
            [
                .init(name: "u", value: env["KLASSIK_USERNAME"] ?? ""), .init(name: "p", value: "enc:\(password)"),
                .init(name: "v", value: "1.16.1"), .init(name: "c", value: "klassik-walk"),
                .init(name: "f", value: "json"),
            ] + query
        let request = try XCTUnwrap(url.url)
        let done = XCTestExpectation(description: method)
        nonisolated(unsafe) var body: Data?
        URLSession.shared.dataTask(with: request) { data, _, _ in
            body = data
            done.fulfill()
        }.resume()
        // A late answer can still write the body, so only a completed wait may read it.
        return XCTWaiter.wait(for: [done], timeout: timeout) == .completed ? body : nil
    }

    /// The next test resets the app, so the server must confirm the star before this test leaves it.
    @MainActor
    func waitForFixtureArtist(_ name: String, isSet: Bool) -> Bool {
        struct Answer: Decodable {
            struct Response: Decodable {
                struct Stars: Decodable {
                    struct Artist: Decodable {
                        var name: String
                    }
                    var artist: [Artist]?
                }
                var starred2: Stars
            }
            var response: Response
            enum CodingKeys: String, CodingKey { case response = "subsonic-response" }
        }
        return eventually(timeout: 90) {
            // A failed read cannot confirm either state. Try again until the deadline.
            guard let data = try? fixtureAnswer("getStarred2", [], timeout: 10),
                let answer = try? JSONDecoder().decode(Answer.self, from: data)
            else { return false }
            return (answer.response.starred2.artist ?? []).contains(where: { $0.name == name }) == isSet
        }
    }

    /// The server ID of the fixture track `title`.
    func fixtureTrack(_ title: String) throws -> String {
        struct Found: Decodable {
            struct Response: Decodable {
                struct Result: Decodable {
                    struct Song: Decodable {
                        var id: String
                        var title: String
                    }
                    var song: [Song]?
                }
                var searchResult3: Result?
            }
            var response: Response
            enum CodingKeys: String, CodingKey { case response = "subsonic-response" }
        }
        let found = try JSONDecoder().decode(
            Found.self,
            from: try fixtureRequest(
                "search3", [.init(name: "query", value: title), .init(name: "songCount", value: "5")]))
        return try XCTUnwrap(found.response.searchResult3?.song?.first { $0.title == title }, "No track \(title)").id
    }

    /// A queue of one track, as another device of the listener leaves it on the server.
    func leaveFixtureQueue(_ title: String) throws {
        let id = try fixtureTrack(title)
        let answer = try fixtureRequest(
            "savePlayQueue",
            [.init(name: "id", value: id), .init(name: "current", value: id), .init(name: "position", value: "1000")])
        XCTAssertTrue(String(decoding: answer, as: UTF8.self).contains("\"ok\""), "The server refused the queue")
    }

    /// The walks share one account, and its queue can come from another walk.
    func clearFixtureQueue() throws {
        let answer = try fixtureRequest("savePlayQueue", [])
        XCTAssertTrue(String(decoding: answer, as: UTF8.self).contains("\"ok\""))
    }

    /// The setting of an account whose first lookups are done, as `LookupProgress` stores it. Its lookups still run, but
    /// no lookup line comes or goes above the rows of the Library and moves them under a tap. The defaults read the
    /// argument for one launch, so each launch needs it.
    static let settledLookups: [String] = {
        let env = ProcessInfo.processInfo.environment
        let account = [env["KLASSIK_SERVER_URL"] ?? "", env["KLASSIK_USERNAME"] ?? ""].joined(separator: "\n")
        let name = SHA256.hash(data: Data(account.utf8)).map { String(format: "%02x", $0) }.joined()
        return ["-\(Setting.firstPassDone.rawValue)", name]
    }()

    /// Launches the app as a fresh install, which opens Welcome.
    @MainActor
    func launchFresh(
        arguments: [String] = [], people: String? = nil, tips: Bool = false, works: String? = nil
    ) throws -> XCUIApplication {
        let env = ProcessInfo.processInfo.environment
        guard let server = env["KLASSIK_SERVER_URL"] else { throw XCTSkip("No fixture server configured") }

        let app = XCUIApplication()
        // An open tip takes the first tap of a test. `launchWithTips` shows the tips.
        // A test that holds the lookups is about the lookup line, so only there the line may come.
        let settled = arguments.contains("-holdLookups") ? [] : Self.settledLookups
        app.launchArguments = ["-resetServer"] + (tips ? [] : ["-hideTips"]) + settled + arguments
        // Xcode sets OS_ACTIVITY_DT_MODE, which copies each log message of the app to its stderr. XCTest logs
        // every attribute that a query reads, inside the app. On a busy runner the main thread then blocks on the
        // console pipe: queries time out, frames read as infinite, and the app does not terminate.
        app.launchEnvironment = [
            "OS_ACTIVITY_DT_MODE": "NO",
            "KLASSIK_SERVER_URL": server,
            "KLASSIK_USERNAME": env["KLASSIK_USERNAME"] ?? "",
            "KLASSIK_PASSWORD": env["KLASSIK_PASSWORD"] ?? "",
            "KLASSIK_MUSICBRAINZ_STUB": works ?? Self.musicBrainz,
            "KLASSIK_PERSON_STUB": people ?? Self.people,
            "KLASSIK_ARTICLE_TRACE": Self.articleTrace,
        ]
        // A missing file is fine: only the app makes it.
        try? FileManager.default.removeItem(atPath: Self.articleTrace)
        app.launch()
        return app
    }

    /// The app writes the steps of the article lookup to this file, because its console does not reach the walk log.
    static let articleTrace = NSTemporaryDirectory() + "work-articles.log"

    /// The tips that `Klassik/Tips.json` holds, by ID.
    static let tips = ["timeline", "favourite", "recordings", "note", "lines", "rows", "filters", "back"]

    @MainActor
    func bubble(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any)["tip-\(id)"].firstMatch
    }

    /// Waits for a tip. It must be the only one, with all of it on the screen.
    @MainActor
    func expectTip(_ app: XCUIApplication, _ id: String, title: String) {
        let tip = bubble(app, id)
        XCTAssertTrue(tip.waitUntilExists(timeout: 30), "The tip \(id) does not show")
        XCTAssertTrue(tip.label.contains(title), "The tip \(id) reads \"\(tip.label)\"")
        XCTAssertTrue(waitUntilStill(tip), "The tip \(id) kept moving")
        XCTAssertTrue(app.frame.insetBy(dx: -1, dy: -1).contains(tip.frame), "The tip \(id) leaves the screen")
        for other in Self.tips where other != id {
            XCTAssertFalse(bubble(app, other).exists, "The tips \(id) and \(other) show together")
        }
    }

    @MainActor
    func closeTip(_ app: XCUIApplication, _ id: String) {
        app.buttons["tip-close"].tap()
        XCTAssertTrue(bubble(app, id).waitUntilGone(timeout: 10), "The tip \(id) did not close")
    }

    /// Starts from a reset app with the fixture login and the default filter.
    @MainActor
    func launchAndConnect(
        openComposers: Bool = true, arguments: [String] = [], people: String? = nil, works: String? = nil
    ) throws -> XCUIApplication {
        let app = try launchFresh(arguments: ["-walkSignIn"] + arguments, people: people, works: works)
        waitForLibrary(app, openComposers: openComposers, timeout: 90)
        return app
    }

    /// The tests of the first launch use the same buttons as a listener.
    @MainActor
    func launchThroughOnboarding(snapConnect: Bool = false, arguments: [String] = []) throws -> XCUIApplication {
        let app = try launchFresh(arguments: arguments)
        let welcome = app.buttons["welcome-connect"]
        let connect = app.buttons["connect"]
        revealStep(welcome, in: app)
        welcome.tap()
        revealStep(connect, in: app)
        XCTAssertTrue(waitUntilStill(connect), "The Connect page kept moving")
        if snapConnect { snap(app, "01-connect") }
        signIn(app)
        skipFirstComposer(app)
        waitForLibrary(app, openComposers: false)
        return app
    }

    @MainActor
    func waitForLibrary(_ app: XCUIApplication, openComposers: Bool, timeout: TimeInterval = 30) {
        let composers = app.buttons["library-composers"]
        // At the largest text size the Daily pick above the Composers row can fill the screen.
        let pick = app.descendants(matching: .any)["library-pick-text"].firstMatch
        let error = app.staticTexts["walk-sign-in-error"]
        // Poll each control across the change of root view. XCTest can retain the Welcome hierarchy during a wait.
        XCTAssertTrue(
            eventually(timeout: timeout) { error.exists || composers.exists || pick.exists },
            "No library after sign-in. On screen: \(visibleTexts(app))")
        if error.exists {
            XCTFail(error.label)
            return
        }
        if !composers.waitUntilExists(timeout: 3) || openComposers { reveal(composers, in: app) }
        XCTAssertTrue(composers.exists, "The library lists no composers. On screen: \(visibleTexts(app))")
        if openComposers {
            openComposerList(app)
            XCTAssertTrue(composer(app, "Felix Mendelssohn").waitUntilExists(timeout: 30))
        }
    }

    /// Pulls a page to refresh from its title. `swipeDown` moves the finger 200 points, which is too short for the
    /// refresh control.
    @MainActor
    func pull(_ app: XCUIApplication) {
        let bottom = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.85))
        app.staticTexts["page-heading"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.1, thenDragTo: bottom, withVelocity: .slow, thenHoldForDuration: 0.2)
    }

    /// Pulls the Library until the result shows.
    @MainActor
    func pullLibrary(_ app: XCUIApplication, until isDone: () -> Bool) -> Bool {
        drag(until: isDone(), timeout: 15) { pull(app) }
    }

    /// Opens the list of composers from the Library.
    @MainActor
    func openComposerList(
        _ app: XCUIApplication, toward direction: RevealDirection = .bottom, file: StaticString = #filePath,
        line: UInt = #line
    ) {
        openLibraryRow(
            app, "library-composers", shows: app.textFields["list-find"], toward: direction, file: file, line: line)
    }

    /// Opens the page of a Library heading or tile. The status line of a sync or an outage comes and goes above the rows
    /// and moves them, so a tap can land beside its row. Then the listener's way is Back and a second tap. A row that
    /// stands where it was tapped got the tap, so a wrong page or none fails at once.
    @MainActor
    func openLibraryRow(
        _ app: XCUIApplication, _ id: String, shows page: XCUIElement? = nil,
        toward direction: RevealDirection = .bottom, file: StaticString = #filePath, line: UInt = #line
    ) {
        let page = page ?? app.staticTexts["list-summary"]
        let row = app.buttons[id]
        for _ in 0..<3 {
            reveal(row, in: app, toward: direction)
            guard row.exists, row.isHittable else {
                return XCTFail("No \(id) in reach. On screen: \(visibleTexts(app))", file: file, line: line)
            }
            let aimed = row.frame
            row.tap()
            if page.waitUntilExists(timeout: 10) { return }
            if app.navigationBars.buttons["BackButton"].exists { back(app) }
            if row.waitUntilExists(timeout: 5), waitUntilStill(row), row.frame == aimed { break }
            print("\(id) moved away from \(aimed) under the tap")
        }
        XCTFail("The tap on \(id) did not open its page", file: file, line: line)
    }

    /// Continue on the Classical Filter page, then Go to Library on the step after it.
    @MainActor
    func skipFirstComposer(_ app: XCUIApplication) {
        app.buttons["filter-continue"].tap()
        let library = app.buttons["first-composer-library"]
        revealStep(library, in: app)
        reveal(library, in: app).tap()
        // The step shows a Composers row too, so only the tab bar tells that the Library is open.
        XCTAssertTrue(
            app.tabBars["tab-row"].waitUntilExists(timeout: 30), "No Library. On screen: \(visibleTexts(app))")
    }

    /// Waits for the button of an Onboarding step and brings it on the screen.
    @MainActor
    func revealStep(_ button: XCUIElement, in app: XCUIApplication) {
        if !button.waitUntilExists(timeout: 10) { reveal(button, in: app) }
        XCTAssertTrue(button.exists, "No \(button) step. On screen: \(visibleTexts(app))")
    }

    /// Taps Sign In on Connect and waits until the Classical Filter page lets the listener continue.
    @MainActor
    func signIn(_ app: XCUIApplication) {
        let connect = app.buttons["connect"]
        let proceed = app.buttons["filter-continue"]
        // On a loaded runner the fixture server can answer a ping after the app's 10 second read limit. The
        // Connect page then shows the timeout, and the listener taps Sign In again, as the test does. Any other
        // state is a real failure and ends the wait at once.
        let timeout = app.staticTexts["connect-timeout"]
        // Connect goes when the first sync has ended.
        var opened = false
        for attempt in 1...3 {
            connect.tap()
            opened = connect.waitUntilGone(timeout: 30)
            if opened { break }
            // Signed in, and the first sync still runs. The server that answered slowly enough to time out a ping
            // also slows the sync, so the sync gets its own time. A library that never arrives still fails here.
            if !timeout.exists {
                opened = connect.waitUntilGone(timeout: 60)
                break
            }
            guard attempt < 3 else { break }
            print("signIn: Sign In timed out, tapping it again (attempt \(attempt + 1) of 3)")
        }
        XCTAssertTrue(opened, "No Classical Filter page after Sign In. On screen: \(visibleTexts(app))")
        revealStep(proceed, in: app)
        XCTAssertTrue(
            eventually(timeout: 10) { proceed.isEnabled }, "Continue is off. On screen: \(visibleTexts(app))")
    }

    /// One row of a grouped list, whatever control it is.
    @MainActor
    func row(_ app: XCUIApplication, _ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    /// Taps a term of the Classical Filter picker, then returns to the top of the page.
    @MainActor
    func pickTerm(_ name: String, in app: XCUIApplication) {
        let term = app.buttons.matching(identifier: "filter-term")
            .matching(NSPredicate(format: "label BEGINSWITH %@", name + ",")).firstMatch
        _ = term.waitUntilExists(timeout: 5)
        reveal(term, in: app).tap()
        let totals = app.staticTexts["filter-totals"]
        bring(totals) { app.swipeDown() }
    }

    /// The labels on screen, for the message of a wait that ended on the connect screen or an empty library.
    @MainActor
    func visibleTexts(_ app: XCUIApplication) -> String {
        app.staticTexts.allElementsBoundByIndex.map(\.label).joined(separator: " | ")
    }

    /// A tab opened from another one shows an arrow like the system back button: a chevron with no name on
    /// screen. Its label names the tab or page behind it.
    @MainActor
    func expectBackArrow(_ app: XCUIApplication, to name: String) {
        let arrow = app.buttons["place-back"]
        XCTAssertTrue(arrow.waitUntilExists(timeout: 10), "No back arrow")
        XCTAssertTrue(arrow.label.contains(name), "The back arrow reads \"\(arrow.label)\", not \"\(name)\"")
        // A chevron in a glass circle is about 44 points wide. A button that also draws a name is wider.
        XCTAssertLessThan(arrow.frame.width, 64, "The back arrow draws a name: \(arrow.frame.width) points wide")
    }

    /// A full Back swipe needs a margin over UIKit's distance and velocity threshold, even if recognition starts late.
    @MainActor
    func swipeFromLeftEdge(
        _ app: XCUIApplication, y: CGFloat = 0.5, endX: CGFloat = 0.95,
        velocity: XCUIGestureVelocity = .default, hold: TimeInterval = 0
    ) {
        let edge = app.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: y))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: endX, dy: y))
        edge.press(forDuration: 0.1, thenDragTo: end, withVelocity: velocity, thenHoldForDuration: hold)
    }

    /// Both completed and cancelled drags must preserve playback and each tab's stack.
    @MainActor
    func checkInteractiveBack(_ app: XCUIApplication) {
        let bar = timeline(app)
        let before = bar.value as? String
        composer(app, "Felix Mendelssohn").tap()
        XCTAssertTrue(app.navigationBars["Felix Mendelssohn"].waitUntilExists(timeout: 10))
        openTab(app, "Search")
        // Search focuses its field on arrival.
        XCTAssertTrue(app.keyboards.firstMatch.waitUntilExists(timeout: 10), "Search shows no keyboard")
        let cancelled = traceBack(app) {
            swipeFromLeftEdge(app, y: 0.4, endX: 0.15, velocity: .slow, hold: 1)
        }
        XCTAssertTrue(eventually(timeout: 5) { tab(app, "Search").isSelected })
        XCTAssertTrue(cancelled.hasPrefix("cancel"), "The short drag did not return: \(cancelled)")
        XCTAssertTrue(app.keyboards.firstMatch.exists, "The cancelled drag closed the keyboard")
        expectBackArrow(app, to: "Mendelssohn")
        let swipe = backSlideNumber(app)
        swipeBack(app, to: "Felix Mendelssohn")
        expectSlide(app, after: swipe, following: true)
        swipeBack(app, to: "Composers")
        XCTAssertEqual(bar.value as? String, before, "Back changed the playback position")
    }

    /// The launch argument that adds the probe of the cross-tab Back to the app.
    let backSlideArgument = "-traceBackSlide"

    /// The number of the last cross-tab Back that the probe saw, or 0 before the first. Read it before a Back, so the
    /// check after it cannot read the summary that an earlier Back left.
    @MainActor
    func backSlideNumber(_ app: XCUIApplication) -> Int {
        let probe = app.descendants(matching: .any)["back-slide-trace"].firstMatch
        guard probe.exists, let value = probe.value as? String else { return 0 }
        return value.split(separator: " ").first.flatMap { Int($0) } ?? 0
    }

    /// The summary of the first cross-tab Back after the one with this number: its outcome, then how many places the
    /// finger and the settling animation showed the page at between its two ends. A Back that never reached the
    /// probe gives "no new trace".
    @MainActor
    func backSlide(_ app: XCUIApplication, after number: Int) -> String {
        let probe = app.descendants(matching: .any)["back-slide-trace"].firstMatch
        var summary = "no new trace after Back \(number)"
        _ = eventually(timeout: 5) {
            guard probe.exists, let value = probe.value as? String else { return false }
            let parts = value.split(separator: " ", maxSplits: 1)
            guard parts.count == 2, let current = Int(parts[0]), current > number else { return false }
            summary = String(parts[1])
            return !summary.hasPrefix("running")
        }
        return summary
    }

    /// Swipes back to the tab before and returns the summary of `backSlide`.
    @MainActor
    func swipeBackBetweenTabs(_ app: XCUIApplication) -> String {
        traceBack(app) { swipeFromLeftEdge(app) }
    }

    /// Makes a Back swipe and returns the summary of `backSlide`. The runner can lose a drag, so a swipe that the app
    /// never saw is made again. A swipe that the app saw must do its work the first time.
    @MainActor
    func traceBack(_ app: XCUIApplication, by swipe: () -> Void) -> String {
        var summary = ""
        for _ in 0..<3 {
            let number = backSlideNumber(app)
            swipe()
            summary = backSlide(app, after: number)
            if !summary.hasPrefix("no new trace") { break }
        }
        return summary
    }

    /// A tab change that no moving page covers is a replace, which every landing check passes.
    @MainActor
    func expectSlide(
        _ app: XCUIApplication, after number: Int, following finger: Bool, file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let summary = backSlide(app, after: number)
        XCTAssertTrue(
            summary.hasPrefix("slide"), "Back to the previous tab did not slide: \(summary)", file: file, line: line)
        guard finger else { return }
        let drag = summary.split(separator: " ").first { $0.hasPrefix("drag=") }.flatMap { Int($0.dropFirst(5)) } ?? 0
        XCTAssertGreaterThanOrEqual(drag, 2, "The page did not follow the finger: \(summary)", file: file, line: line)
    }

    /// Opens the menu in the bar of a work, recording or album page and returns its item with the title.
    @MainActor
    func pageMenuItem(_ app: XCUIApplication, _ title: String) -> XCUIElement {
        let menu = app.buttons["page-menu"].firstMatch
        XCTAssertTrue(menu.waitUntilExists(timeout: 10), "The page has no menu")
        let started = Date()
        tapVisible(menu, in: app)
        // A tap returns in well under a second. A tap that took XCTest's whole animation wait (60 s) met the
        // simulator stall: the first bar menu of a process never finishes its glass morph there, and the app is idle.
        menuOpenStalled = Date().timeIntervalSince(started) > Self.menuStallSeconds
        if menuOpenStalled {
            XCTContext.runActivity(named: "The open menu never settled: simulator stall, not a lost tap") { _ in }
        }
        let item = menuItem(app, title)
        _ = item.waitUntilExists(timeout: 3)
        return item
    }

    /// Opening a bar menu counts as stalled when its tap took longer than this.
    static let menuStallSeconds: TimeInterval = 20

    /// True while the menu that `pageMenuItem` opened met the simulator stall.
    private var menuOpenStalled = false

    /// Taps beside an open menu until `gone` holds. The close tap of a menu that stalled while it opened can only
    /// unstick the presentation, so that menu gets one more tap, and the activity log names it. A menu that opened
    /// without a stall must close with one tap: a lost tap there fails the check.
    @MainActor
    func tapToCloseMenu(at point: XCUICoordinate, until gone: () -> Bool, _ message: String) {
        point.tap()
        var closed = eventually(timeout: 5, gone)
        if !closed, menuOpenStalled {
            XCTContext.runActivity(named: "The tap after a stalled open only unstuck the menu: tap again") { _ in
                point.tap()
            }
            closed = eventually(timeout: 5, gone)
        }
        menuOpenStalled = false
        XCTAssertTrue(closed, message)
    }

    /// Long-presses a list row until `item` of its menu shows. On a slow runner the hold can arrive as a tap and
    /// push the row's page. The activity log names that case, and the walk goes back and presses once more. A second
    /// press that shows no menu fails the check.
    @MainActor
    func pressForMenu(_ row: XCUIElement, in app: XCUIApplication, until item: XCUIElement, _ message: String) {
        row.press(forDuration: 1.2)
        if !item.waitUntilExists(timeout: 5), !row.exists {
            XCTContext.runActivity(named: "The hold arrived as a tap: go back and press again") { _ in
                back(app)
                reveal(row, in: app).press(forDuration: 1.2)
            }
        }
        XCTAssertTrue(item.waitUntilExists(timeout: 5), message)
    }

    /// An item of an open menu. The line below the title can join the title in the label, as "Download, 1 MB".
    @MainActor
    func menuItem(_ app: XCUIApplication, _ title: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label == %@ OR label BEGINSWITH %@", title, title + ",")).firstMatch
    }

    /// The favourite item of an open row menu, found by its identifier or its label. It is the last item, so on a low
    /// row it can sit under the tab bar: a test reads it and never drags the menu, because a lift selects an item.
    @MainActor
    func menuFavourite(_ app: XCUIApplication) -> XCUIElement {
        let favourite = app.buttons.matching(
            NSPredicate(format: "identifier == 'favourite-action' OR label IN {'Favourite', 'Unfavourite'}")
        ).firstMatch
        _ = favourite.waitUntilExists(timeout: 5)
        return favourite
    }

    /// The Cancel button of a system file dialog or the Close button of the share sheet, once the dialog has settled.
    /// The dialog runs in another process, so
    /// the walk only looks at it and checks the app after it.
    @MainActor
    func systemDialogCancel(_ app: XCUIApplication) -> XCUIElement {
        let cancel = app.buttons.matching(NSPredicate(format: "label IN {'Cancel', 'Close'}")).firstMatch
        // The save dialog runs in another process and can take over 10 s to show its content on a busy runner.
        if cancel.waitUntilExists(timeout: 25) {
            // Stillness only steadies the capture, so a dialog that shows late or answers slowly does not fail the walk.
            _ = waitUntilStill(cancel, timeout: 5)
        }
        return cancel
    }

    /// Closes the dialog with its Cancel button, or with a swipe down when the button never showed.
    @MainActor
    func closeSystemDialog(_ cancel: XCUIElement, in app: XCUIApplication) {
        if cancel.waitUntilExists(timeout: 10) {
            cancel.tap()
        } else {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1))
                .press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95)))
        }
        XCTAssertTrue(cancel.waitUntilGone(timeout: 10), "The system dialog stays open")
    }

    /// A tap beside an open menu closes it and reaches nothing below.
    @MainActor
    func closeMenu(_ app: XCUIApplication) {
        let item = app.buttons.matching(
            NSPredicate(format: "label BEGINSWITH 'Download' OR label BEGINSWITH 'Remove Download'")
        ).firstMatch
        tapToCloseMenu(
            at: app.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5)),
            until: { !item.exists && app.buttons["page-menu"].firstMatch.isHittable }, "The menu stays open")
    }

    /// Taps a control that slides in, such as those of the mini player, once all of it stands still on the screen. XCTest
    /// takes a control for hittable while it still rises from below the edge, and that tap reaches nothing.
    @MainActor
    func tapStill(
        _ element: XCUIElement, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line
    ) {
        let screen = app.frame.insetBy(dx: -1, dy: -1)
        let isReady = eventually(timeout: 10) {
            element.exists && screen.contains(element.frame) && waitUntilStill(element, timeout: 3)
        }
        guard isReady, screen.contains(element.frame) else {
            return XCTFail("\(element) does not stand still on the screen", file: file, line: line)
        }
        element.tap()
    }

    /// Opens the player from the cover of the mini player.
    @MainActor
    func openPlayer(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        tapStill(app.buttons["mini-player-cover"], in: app, file: file, line: line)
        let handle = app.buttons["player-handle"]
        XCTAssertTrue(handle.waitUntilExists(timeout: 10), "The cover did not open the player", file: file, line: line)
        // The overlay slides in below the tab row, so the handle becomes hittable only when the slide ends.
        XCTAssertTrue(
            eventually(timeout: 5) { handle.isHittable }, "The player is behind the selected tab", file: file,
            line: line)
    }

    /// Makes a drag or a swipe and waits for what it must do. A slow runner can lose a drag, so one that did nothing is
    /// made again, three times in all. The caller asserts the result.
    @MainActor
    @discardableResult
    func drag(until isDone: @autoclosure () -> Bool, timeout: TimeInterval = 5, _ gesture: () -> Void) -> Bool {
        for _ in 0..<3 {
            gesture()
            if eventually(timeout: timeout, { isDone() }) { return true }
        }
        return false
    }

    /// Swipes until the control is in reach, and then until it stands still: a tap on a strip that still rolls stops the
    /// strip and does nothing else.
    @MainActor
    func bring(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line, by swipe: () -> Void) {
        for _ in 0..<10 where !(element.exists && element.isHittable) { swipe() }
        XCTAssertTrue(waitUntilStill(element, timeout: 5), "\(element) kept moving", file: file, line: line)
        XCTAssertTrue(element.isHittable, "Ten swipes did not bring \(element)", file: file, line: line)
    }

    /// A drag over half of a row shows its swipe buttons and runs none of them.
    @MainActor
    func swipePartly(_ row: XCUIElement, from: CGFloat, to: CGFloat, until action: XCUIElement) {
        drag(until: action.exists) {
            row.coordinate(withNormalizedOffset: CGVector(dx: from, dy: 0.5))
                .press(forDuration: 0.1, thenDragTo: row.coordinate(withNormalizedOffset: CGVector(dx: to, dy: 0.5)))
        }
    }

    /// Swipes a row to the left until it shows this action.
    @MainActor
    func swipeLeft(
        _ row: XCUIElement, until action: XCUIElement, _ message: String, file: StaticString = #filePath,
        line: UInt = #line
    ) {
        _ = waitUntilStill(row, timeout: 5)
        XCTAssertTrue(drag(until: action.exists) { row.swipeLeft() }, message, file: file, line: line)
    }

    @MainActor
    func sheetBar(_ app: XCUIApplication, _ identifier: String) -> XCUIElement {
        app.navigationBars.containing(.button, identifier: "\(identifier)-done").firstMatch
    }

    @MainActor
    func sheetCount(_ app: XCUIApplication, _ identifier: String) -> XCUIElement {
        sheetBar(app, identifier).staticTexts.matching(NSPredicate(format: "label MATCHES %@", "^[0-9].*")).firstMatch
    }

    /// The bar names itself after its title. The first text of the bar can be the text of a button.
    @MainActor
    func sheetTitle(_ app: XCUIApplication, _ identifier: String) -> XCUIElement {
        let bar = sheetBar(app, identifier)
        return bar.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", bar.identifier)).firstMatch
    }

    /// The bar takes a new count after the sheet draws its rows, so the check waits for it.
    @MainActor
    func expectSheetCount(
        _ app: XCUIApplication, _ identifier: String, file: StaticString = #filePath, line: UInt = #line,
        _ matches: (String) -> Bool
    ) {
        let count = sheetCount(app, identifier)
        var shown = "no count"
        let met = eventually(timeout: 5) {
            shown = count.exists ? count.label : "no count"
            return matches(shown)
        }
        XCTAssertTrue(met, "The sheet shows \(shown)", file: file, line: line)
    }

    /// The bar gives the title and Done room below the grabber, even when a subtitle is present.
    @MainActor
    func expectSheetBar(
        _ app: XCUIApplication, _ identifier: String, file: StaticString = #filePath, line: UInt = #line
    ) {
        let bar = sheetBar(app, identifier)
        let done = bar.buttons["\(identifier)-done"]
        let sheet = app.otherElements["\(identifier)-sheet"]
        // The frames below come from separate reads, so the sheet must stand still first.
        guard waitUntilStill(done), sheet.exists else {
            XCTFail("The sheet has no system bar that stands still", file: file, line: line)
            return
        }
        let title = sheetTitle(app, identifier)
        guard title.waitUntilExists(timeout: 5) else {
            XCTFail("The bar shows no title", file: file, line: line)
            return
        }
        let titleFrame = title.frame
        let doneFrame = done.frame
        let sheetFrame = sheet.frame
        XCTAssertEqual(titleFrame.midX, sheetFrame.midX, accuracy: 12, file: file, line: line)
        XCTAssertEqual(titleFrame.midY, doneFrame.midY, accuracy: 12, file: file, line: line)
        XCTAssertGreaterThan(doneFrame.midX, titleFrame.midX, file: file, line: line)
        XCTAssertGreaterThanOrEqual(titleFrame.minY - sheetFrame.minY, 12, file: file, line: line)
        XCTAssertGreaterThanOrEqual(doneFrame.minY - sheetFrame.minY, 12, file: file, line: line)
    }

    /// Drags down from a row of a sheet to near the bottom of the screen, the way a finger closes a sheet.
    @MainActor
    func swipeSheetDown(from element: XCUIElement, in app: XCUIApplication) {
        drag(until: !element.exists) {
            element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(
                forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95)),
                withVelocity: .fast, thenHoldForDuration: 0)
        }
    }

    @MainActor
    func expectPlayerClosed(_ app: XCUIApplication) {
        XCTAssertTrue(app.buttons["player-handle"].waitUntilGone(timeout: 10))
    }

    /// Swipes from the left edge until the page with this title shows. A drag that starts while the last pop
    /// still settles is lost, so a lost drag swipes again; three lost drags fail the check.
    @MainActor
    func swipeBack(_ app: XCUIApplication, to title: String, file: StaticString = #filePath, line: UInt = #line) {
        for _ in 0..<3 {
            swipeFromLeftEdge(app)
            if app.navigationBars[title].waitUntilExists(timeout: 4) { return }
        }
        XCTFail("Three edge swipes did not reach \(title)", file: file, line: line)
    }

    /// The key of the timeline edge in the user defaults. A launch argument sets it for one run.
    let timelineSideKey = "timeline.side"

    /// A tab in the tab bar, which Klassik draws by hand beside the mini player.
    @MainActor
    func tab(_ app: XCUIApplication, _ name: String) -> XCUIElement {
        let identified = app.buttons["tab-\(name.lowercased())"]
        // A UITab can leave its bar button without the identifier; the bar then names the tab by its title.
        return identified.exists ? identified : app.tabBars["tab-row"].buttons[name]
    }

    /// The root of the Library stack.
    @MainActor
    func openLibrary(_ app: XCUIApplication) {
        openTab(app, "Library")
        let cog = app.buttons["library-settings"]
        // A tap on the open tab pops to the root with an animation. A check that does not wait sees neither the
        // cog nor, a moment later, a back button.
        for _ in 0..<10 where !cog.waitUntilExists(timeout: 3) { back(app) }
        XCTAssertTrue(cog.waitUntilExists(timeout: 10))
    }

    /// Settings belongs to the Library stack, behind its toolbar cog.
    @MainActor
    func openSettings(_ app: XCUIApplication) {
        openLibrary(app)
        app.buttons["library-settings"].tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitUntilExists(timeout: 10))
    }

    /// Sets the switch of Server Connection. A tap on the middle of the row does not reach the switch.
    @MainActor
    func setStayOffline(_ app: XCUIApplication, _ on: Bool) {
        let choice = app.switches["stay-offline"]
        XCTAssertTrue(choice.waitUntilExists(timeout: 10), "No Stay Offline switch")
        choice.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        XCTAssertTrue(
            eventually(timeout: 5) { choice.value as? String == (on ? "1" : "0") },
            "Stay Offline did not turn \(on ? "on" : "off")")
    }

    /// The Albums page of the Library holds every album that the classical filter lets in.
    @MainActor
    func openClassicalAlbums(_ app: XCUIApplication) {
        openLibrary(app)
        openLibraryRow(app, "library-link-albums")
    }

    /// Taps a tab in the tab bar.
    @MainActor
    func openTab(_ app: XCUIApplication, _ name: String) {
        let tab = tab(app, name)
        XCTAssertTrue(tab.waitUntilExists(timeout: 10), "No tab \(name)")
        // The Search tab focuses its field, and the keyboard covers the tab bar.
        if app.keyboards.firstMatch.exists, !tab.isHittable {
            drag(until: !app.keyboards.firstMatch.exists) { app.swipeDown() }
        }
        tab.tap()
    }

    @MainActor
    func timeline(_ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)["timeline"].firstMatch
    }

    @MainActor
    func composer(_ app: XCUIApplication, _ name: String) -> XCUIElement {
        app.buttons.matching(identifier: "composer").matching(NSPredicate(format: "label BEGINSWITH %@", name))
            .firstMatch
    }

    /// Goes back one page. UIKit gives the back button of a navigation bar the identifier "BackButton".
    @MainActor
    func back(_ app: XCUIApplication, times: Int = 1) {
        for _ in 0..<times {
            let named = app.navigationBars.buttons["BackButton"].firstMatch
            // A system that names the button differently still has it first in the bar.
            let button = named.waitUntilExists(timeout: 5) ? named : app.navigationBars.buttons.firstMatch
            XCTAssertTrue(button.waitUntilExists(timeout: 5), "No back button")
            button.tap()
        }
    }

    /// Opens the first recording of the first Mendelssohn work.
    @MainActor
    func openRecording(_ app: XCUIApplication) {
        composer(app, "Felix Mendelssohn").tap()
        let work = app.buttons.matching(identifier: "work").firstMatch
        XCTAssertTrue(work.waitUntilExists(timeout: 10))
        work.tap()
        let recording = app.buttons.matching(identifier: "recording").firstMatch
        XCTAssertTrue(recording.waitUntilExists(timeout: 10))
        recording.tap()
        XCTAssertTrue(app.buttons["play-recording"].waitUntilExists(timeout: 10))
    }

    /// Plays the open recording and pauses it. The fixture movements last seconds; paused, the player stays.
    @MainActor
    func playPaused(_ app: XCUIApplication) {
        startPlaying(app)
        pause(app)
    }

    /// Taps Play on the open recording and waits for the mini player, which exists from the first moment of a queue.
    /// A tap that starts nothing fails here with the screen and the element tree, not later at a missing button.
    @MainActor
    func startPlaying(_ app: XCUIApplication) {
        let play = app.buttons["play-recording"]
        // A temporary loss of the server disables Play while the fixture has no local music.
        guard eventually(timeout: 15, { play.exists && play.isEnabled }) else {
            return XCTFail("Play did not become enabled")
        }
        play.tap()
        let pill = app.descendants(matching: .any)["mini-player"].firstMatch
        if !pill.waitUntilExists(timeout: 15) {
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = "screen-after-play"
            shot.lifetime = .keepAlways
            add(shot)
            let tree = XCTAttachment(string: app.debugDescription)
            tree.name = "tree-after-play"
            tree.lifetime = .keepAlways
            add(tree)
            XCTFail("Play did not start the queue")
        }
    }

    /// Pauses with the button of the mini player, which stays in the tab row whatever the page shows. The button
    /// must read "Pause" first: a queue that never started sound reads "Resume" and must fail here. The fixture
    /// movements last seconds, so the walk pauses at once.
    @MainActor
    func pause(_ app: XCUIApplication) {
        let button = app.buttons["mini-player-pause"]
        XCTAssertTrue(button.waitUntilExists(timeout: 10), "No pause button in the mini player")
        let playing = NSPredicate(format: "label == 'Pause'")
        let started = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: playing, object: button)], timeout: 10)
        XCTAssertEqual(started, .completed, "Play did not start playback: the pill reads \(button.label)")
        tapStill(button, in: app)
        XCTAssertTrue(app.buttons["Resume"].firstMatch.waitUntilExists(timeout: 10), "The player did not pause")
    }

    /// The frame of the mini player. Its buttons take its padding and fill it to its edges. XCUITest reports the
    /// container with only part of its content, so its own frame does not show the pill.
    @MainActor
    func pillFrame(_ pill: XCUIElement) -> CGRect {
        pill.buttons.allElementsBoundByIndex.map(\.frame).reduce(CGRect.null) { $0.union($1) }
    }

    enum PillEdge { case left, right }

    @MainActor
    func checkTabAndCoverFrames(_ app: XCUIApplication, side: PillEdge) {
        let buttons = ["Library", "Chronology", "Search"].map { tab(app, $0) }
        // UIKit expands button frames beyond their slots. Image frames exclude this extra area.
        let tabs = buttons.map { $0.images.firstMatch.frame }
        for frame in tabs { XCTAssertGreaterThan(frame.width, 0, "A tab has no image") }
        for (left, right) in zip(tabs, tabs.dropFirst()) {
            XCTAssertLessThanOrEqual(left.maxX, right.minX, "The visible tab frames overlap")
            XCTAssertGreaterThanOrEqual(right.midX - left.midX, 64, "The tab slots crowd their labels")
        }
        // One capsule holds the three tabs, so both steps are equal.
        XCTAssertEqual(
            tabs[2].midX - tabs[1].midX, tabs[1].midX - tabs[0].midX, accuracy: 2,
            "Search is apart from the other tabs")
        let cover = app.buttons["mini-player-cover"].frame
        // The button includes the edge padding; its inward edge is the square cover's inward edge.
        let distance = side == .right ? app.frame.maxX - cover.minX : cover.maxX - app.frame.minX
        XCTAssertGreaterThan(cover.width, 0, "The cover has no width")
        XCTAssertLessThanOrEqual(distance, 96, "The cover is too far from the display edge")
        if side == .right {
            XCTAssertLessThanOrEqual(tabs.last!.maxX, cover.minX, "The tabs run under the cover")
        } else {
            XCTAssertGreaterThanOrEqual(tabs.first!.minX, cover.maxX, "The tabs run under the cover")
        }
    }

    /// What an element draws on the screen: the bounds of its ink, in screen points. SwiftUI merges a list row that
    /// holds one accessible element into its cell, and the element then reports the whole cell, row insets included.
    /// The ink shows where the view draws inside that frame, so a wrong row inset changes the measured gaps.
    /// An element without ink reports its frame.
    @MainActor
    func drawn(_ element: XCUIElement, in app: XCUIApplication, side: PillEdge = .right) -> CGRect {
        guard let (frame, screen) = stillPicture(of: element, in: app) else {
            XCTFail("No picture shows \(element) in its place")
            return element.frame
        }
        return ink(in: frame, on: screen, of: app, side: side) ?? frame
    }

    /// A linked heading is its button and nothing else. XCTest lists the drawn text of a SwiftUI button below the
    /// button, also when that text is hidden from accessibility. So that one text may stand there, with the words of
    /// the button. An arrow, a second text or other words would be an element of their own.
    @MainActor
    func expectOneElement(_ heading: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        let inner = heading.descendants(matching: .any).allElementsBoundByIndex
        XCTAssertLessThanOrEqual(inner.count, 1, "The heading holds more than its text", file: file, line: line)
        for element in inner {
            XCTAssertEqual(element.elementType, .staticText, "Only text may stand here", file: file, line: line)
            // The nonbreaking space before the arrow belongs to the drawn text only.
            XCTAssertEqual(
                element.label.trimmingCharacters(in: .whitespaces), heading.label,
                "The heading draws other words than its button says", file: file, line: line)
        }
    }

    /// The frame of an element and a picture that shows it there. A line that arrives above the element moves it
    /// between two reads, so the frame must be the same before and after the picture.
    @MainActor
    func stillPicture(of element: XCUIElement, in app: XCUIApplication) -> (frame: CGRect, screen: ScreenPixels)? {
        for _ in 0..<5 {
            let frame = element.frame
            guard let screen = ScreenPixels(app) else { continue }
            if element.exists, element.frame == frame { return (frame, screen) }
            _ = waitUntilStill(element, timeout: 5)
        }
        return nil
    }

    /// The arrow is part of the text, so its placement must be read from the drawn ink.
    @MainActor
    func expectInlineDisclosure(_ heading: XCUIElement, in app: XCUIApplication) throws {
        let (frame, screen) = try XCTUnwrap(stillPicture(of: heading, in: app), "The heading does not stand still")
        let text = ink(in: frame, on: screen, of: app, side: .right) ?? frame
        let height = min(text.height, Layout.sectionHeading.size)
        let lastLine = CGRect(x: frame.minX, y: text.maxY - height, width: text.maxX - frame.minX, height: height)
        let groups = screen.inkGroups(in: lastLine, gap: 2)
        guard groups.count >= 2 else { return XCTFail("No disclosure at the end of the heading: \(groups)") }
        let arrow = groups[groups.count - 1]
        let word = groups[groups.count - 2]
        XCTAssertLessThanOrEqual(arrow.upperBound - arrow.lowerBound, 14, "The final mark is too wide")
        XCTAssertLessThanOrEqual(arrow.lowerBound - word.upperBound, 16, "The arrow stands apart from the title")
        let arrowRect = CGRect(
            x: arrow.lowerBound, y: lastLine.minY, width: arrow.upperBound - arrow.lowerBound, height: height)
        let wordRect = CGRect(
            x: word.lowerBound, y: lastLine.minY, width: word.upperBound - word.lowerBound, height: height)
        XCTAssertLessThan(
            try XCTUnwrap(screen.contrast(in: arrowRect)), try XCTUnwrap(screen.contrast(in: wordRect)),
            "The disclosure must have quieter ink than the heading")
    }

    /// The capsule's flat fill separates its visible label from the accessibility frame of the whole row.
    @MainActor
    func expectCapsuleLabelCentered(_ frame: CGRect, in app: XCUIApplication) {
        guard let screen = ScreenPixels(app) else { return XCTFail("No screenshot for the capsule label") }
        let local = frame.offsetBy(dx: -app.frame.minX, dy: -app.frame.minY)
        let columns = screen.pixels((local.minX + local.height / 2)...(local.maxX - local.height / 2))
            .clamped(to: 0..<screen.width)
        let rows = screen.pixels((local.minY + local.height / 4)...(local.maxY - local.height / 4))
            .clamped(to: 0..<screen.height)
        var (first, last) = (Int.max, Int.min)
        for y in rows {
            for x in columns where screen.differs(x, y, from: columns.lowerBound) {
                first = min(first, x)
                last = max(last, x)
            }
        }
        guard first <= last else { return XCTFail("No visible capsule label") }
        let center = app.frame.minX + CGFloat(first + last + 1) / (2 * screen.scale)
        XCTAssertEqual(center, frame.midX, accuracy: 1.5, "The icon and text do not center on the capsule")
    }

    /// The screen of the app as bytes, to compare pixels with the page ground.
    struct ScreenPixels {
        let width: Int
        let height: Int
        /// Pixels for each point.
        let scale: CGFloat
        private var bytes: [UInt8]

        @MainActor
        init?(_ app: XCUIApplication) {
            self.init(app.screenshot(), width: app.frame.width)
        }

        @MainActor
        init?(_ screenshot: XCUIScreenshot, width appWidth: CGFloat) {
            guard let image = screenshot.image.cgImage, appWidth > 0 else { return nil }
            width = image.width
            height = image.height
            scale = CGFloat(width) / appWidth
            bytes = [UInt8](repeating: 0, count: width * height * 4)
            let (pixelWidth, pixelHeight) = (image.width, image.height)
            let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
                guard
                    let context = CGContext(
                        data: buffer.baseAddress, width: pixelWidth, height: pixelHeight, bitsPerComponent: 8,
                        bytesPerRow: pixelWidth * 4, space: CGColorSpaceCreateDeviceRGB(),
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
                else { return false }
                context.draw(image, in: CGRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight))
                return true
            }
            guard drawn else { return nil }
        }

        /// Find a paused bar's horizontal band after vertical scrolling, without querying the accessibility tree.
        func matchingY(of band: CGRect, in reference: ScreenPixels) -> CGFloat? {
            guard width == reference.width, height == reference.height else { return nil }
            let xs = pixels(band.minX...band.maxX).clamped(to: 0..<width)
            let offsets = pixels(0...band.height)
            let referenceY = Int((band.minY * scale).rounded())
            guard !xs.isEmpty, referenceY >= 0, referenceY + offsets.count < height else { return nil }
            var best = (y: 0, error: Double.infinity)
            for y in stride(from: Int(100 * scale), to: height - offsets.count, by: max(1, Int(scale))) {
                var error = 0
                var count = 0
                for dy in stride(from: 0, to: offsets.count, by: max(1, Int(3 * scale))) {
                    for x in stride(from: xs.lowerBound, to: xs.upperBound, by: max(1, Int(8 * scale))) {
                        let here = ((y + dy) * width + x) * 4
                        let there = ((referenceY + dy) * width + x) * 4
                        for channel in 0..<3 {
                            error += abs(Int(bytes[here + channel]) - Int(reference.bytes[there + channel]))
                            count += 1
                        }
                    }
                }
                let mean = Double(error) / Double(count)
                if mean < best.error { best = (y, mean) }
            }
            return best.error < 12 ? CGFloat(best.y) / scale : nil
        }

        private func sum(_ x: Int, _ y: Int) -> Int {
            let index = (y * width + x) * 4
            return Int(bytes[index]) + Int(bytes[index + 1]) + Int(bytes[index + 2])
        }

        /// How far a page has moved to the right since `rest`, in points. It compares the content between the moved
        /// left edge, without a timeline there, and `right`. Nil when no place in the range shows the content.
        func shift(of rest: ScreenPixels, in range: ClosedRange<CGFloat>, right: CGFloat) -> CGFloat? {
            guard width == rest.width, height == rest.height else { return nil }
            let rows = pixels(120...520).clamped(to: 0..<height)
            func misfit(_ shift: Int) -> Double {
                var (error, count) = (0, 0)
                for y in stride(from: rows.lowerBound, to: rows.upperBound, by: 8) {
                    for x in stride(from: shift + Int(40 * scale), to: min(width, Int(right * scale)), by: 4) {
                        error += abs(sum(x, y) - rest.sum(x - shift, y))
                        count += 1
                    }
                }
                return count > 0 ? Double(error) / Double(count) : .infinity
            }
            let errors = pixels(range).map { (shift: $0, error: misfit($0)) }
            guard let best = errors.min(by: { $0.error < $1.error }) else { return nil }
            // Plain ground fits at each place, so the place must fit better than the usual one.
            let usual = errors.map { $0.error }.sorted()[errors.count / 2]
            return best.error < usual * 0.6 ? CGFloat(best.shift) / scale : nil
        }

        /// The first point of a line from which it shows the moved page `rest` up to the right edge.
        func start(of rest: ScreenPixels, movedBy shift: CGFloat, at y: CGFloat, tolerance: Int) -> CGFloat {
            let (way, row) = (Int((shift * scale).rounded()), Int((y * scale).rounded()))
            var x = width - 1
            while x >= way, abs(sum(x, row) - rest.sum(x - way, row)) <= tolerance { x -= 1 }
            return CGFloat(x + 1) / scale
        }

        /// The brightness at `x` as a share of the brightness that the page `rest`, moved by `shift`, has there. The
        /// median of the rows ignores the edges of letters.
        func brightness(
            at x: CGFloat, of rest: ScreenPixels, movedBy shift: CGFloat, rows: ClosedRange<CGFloat>
        ) -> Double {
            let (here, there) = (Int((x * scale).rounded()), Int(((x - shift) * scale).rounded()))
            guard (0..<width).contains(here), (0..<rest.width).contains(there) else { return 0 }
            let shares = pixels(rows).clamped(to: 0..<min(height, rest.height)).map { y in
                Double(sum(here, y)) / Double(max(1, rest.sum(there, y)))
            }.sorted()
            return shares.isEmpty ? 0 : shares[shares.count / 2]
        }

        /// True when the pixel differs from the pixel of the same row in the ground column.
        /// Each row has its own ground, so a soft edge that shades the screen from the top does not count as ink.
        func differs(_ x: Int, _ y: Int, from groundX: Int) -> Bool {
            let index = (y * width + x) * 4
            let ground = (y * width + groundX) * 4
            return (0..<3).reduce(0) { $0 + abs(Int(bytes[index + $1]) - Int(bytes[ground + $1])) } > 30
        }

        /// The horizontal spans of the ink in a rect, in points. A gap wider than `gap` starts a new span. The left
        /// edge of the rect is the ground.
        func inkGroups(in rect: CGRect, gap: CGFloat) -> [ClosedRange<CGFloat>] {
            let xs = pixels(rect.minX...rect.maxX).clamped(to: 0..<width)
            let ys = pixels(rect.minY...rect.maxY).clamped(to: 0..<height)
            var groups: [ClosedRange<CGFloat>] = []
            for x in xs where ys.contains(where: { differs(x, $0, from: xs.lowerBound) }) {
                let at = CGFloat(x) / scale
                if let last = groups.last, at - last.upperBound <= gap {
                    groups[groups.count - 1] = last.lowerBound...at
                } else {
                    groups.append(at...at)
                }
            }
            return groups
        }

        /// The default Claret capsule has white ink. Its inset path excludes the pale page around curved ends.
        func lightLabelBounds(in frame: CGRect) -> CGRect? {
            let inside = frame.insetBy(dx: 1, dy: 1)
            let path = CGPath(
                roundedRect: inside, cornerWidth: inside.height / 2, cornerHeight: inside.height / 2,
                transform: nil)
            let xs = pixels(frame.minX...frame.maxX).clamped(to: 0..<width)
            let ys = pixels(frame.minY...frame.maxY).clamped(to: 0..<height)
            var (first, last) = (Int.max, Int.min)
            for y in ys {
                for x in xs {
                    let point = CGPoint(x: (CGFloat(x) + 0.5) / scale, y: (CGFloat(y) + 0.5) / scale)
                    guard path.contains(point) else { continue }
                    let index = (y * width + x) * 4
                    if bytes[index..<(index + 3)].allSatisfy({ $0 > 200 }) {
                        first = min(first, x)
                        last = max(last, x)
                    }
                }
            }
            guard first <= last else { return nil }
            return CGRect(
                x: CGFloat(first) / scale, y: frame.minY, width: CGFloat(last + 1 - first) / scale, height: frame.height
            )
        }

        /// The mean colour of the coloured pixels in a rect, in points. Text, hairlines and the page ground are
        /// grey, so only the accent ink counts.
        func accentInk(in rect: CGRect) -> (red: Int, green: Int, blue: Int)? {
            let xs = pixels(rect.minX...rect.maxX).clamped(to: 0..<width)
            let ys = pixels(rect.minY...rect.maxY).clamped(to: 0..<height)
            var (sum, count) = ([0, 0, 0], 0)
            for y in ys {
                for x in xs {
                    let index = (y * width + x) * 4
                    let pixel = (0..<3).map { Int(bytes[index + $0]) }
                    guard let high = pixel.max(), let low = pixel.min(), high - low > 40 else { continue }
                    sum = zip(sum, pixel).map { $0 + $1 }
                    count += 1
                }
            }
            guard count > 0 else { return nil }
            return (sum[0] / count, sum[1] / count, sum[2] / count)
        }

        /// The brightest half percent of a rect reaches the solid ink in dark and the ground in light.
        func brightInkOrGround(in rect: CGRect) -> Int {
            let xs = pixels(rect.minX...rect.maxX).clamped(to: 0..<width)
            let ys = pixels(rect.minY...rect.maxY).clamped(to: 0..<height)
            let sums = ys.flatMap { y in xs.map { x in sum(x, y) } }.sorted()
            return sums.isEmpty ? 0 : sums[(sums.count - 1) * 995 / 1000]
        }

        /// The brightness of the ground in a rect: the median of red, green and blue together. Text and pictures that
        /// cover less than half of the rect do not count.
        func ground(in rect: CGRect) -> Int {
            let xs = pixels(rect.minX...rect.maxX).clamped(to: 0..<width)
            let ys = pixels(rect.minY...rect.maxY).clamped(to: 0..<height)
            let sums = ys.flatMap { y in
                xs.map { x in
                    let index = (y * width + x) * 4
                    return (0..<3).reduce(0) { $0 + Int(bytes[index + $1]) }
                }
            }.sorted()
            return sums.isEmpty ? 0 : sums[sums.count / 2]
        }

        /// The WCAG 2 contrast of the darkest and the lightest pixel in a rect, in points.
        func contrast(in rect: CGRect) -> Double? {
            let xs = pixels(rect.minX...rect.maxX).clamped(to: 0..<width)
            let ys = pixels(rect.minY...rect.maxY).clamped(to: 0..<height)
            func linear(_ byte: UInt8) -> Double {
                let value = Double(byte) / 255
                return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
            }
            var (darkest, lightest) = (Double.infinity, -Double.infinity)
            for y in ys {
                for x in xs {
                    let index = (y * width + x) * 4
                    let luminance =
                        0.2126 * linear(bytes[index]) + 0.7152 * linear(bytes[index + 1])
                        + 0.0722 * linear(bytes[index + 2])
                    darkest = min(darkest, luminance)
                    lightest = max(lightest, luminance)
                }
            }
            guard darkest <= lightest else { return nil }
            return (lightest + 0.05) / (darkest + 0.05)
        }

        /// Positive when the strip is closer to its destination than its start, including faded pixels.
        func entryScore(in rect: CGRect, from start: ScreenPixels, to end: ScreenPixels) -> Double {
            guard width == start.width, width == end.width, height == start.height, height == end.height else {
                return -1
            }
            let xs = max(0, Int(rect.minX * scale))..<min(width, Int(rect.maxX * scale))
            let ys = max(0, Int(rect.minY * scale))..<min(height, Int(rect.maxY * scale))
            guard !xs.isEmpty, !ys.isEmpty else { return -1 }
            var improvement = 0
            var change = 0
            for y in ys {
                for x in xs {
                    let index = (y * width + x) * 4
                    for channel in 0..<3 {
                        let here = Int(bytes[index + channel])
                        let first = Int(start.bytes[index + channel])
                        let last = Int(end.bytes[index + channel])
                        improvement += abs(here - first) - abs(here - last)
                        change += abs(first - last)
                    }
                }
            }
            return change > 0 ? Double(improvement) / Double(change) : -1
        }

        /// The share of pixels in a rect, in points, that differ from the same pixels of another screenshot.
        func differingShare(in rect: CGRect, from other: ScreenPixels) -> Double {
            let xs = max(0, Int(rect.minX * scale))..<min(width, other.width, Int(rect.maxX * scale))
            let ys = max(0, Int(rect.minY * scale))..<min(height, other.height, Int(rect.maxY * scale))
            guard !xs.isEmpty, !ys.isEmpty else { return 1 }
            var differing = 0
            for y in ys {
                for x in xs {
                    let index = (y * width + x) * 4
                    let otherIndex = (y * other.width + x) * 4
                    let distance = (0..<3).reduce(0) {
                        $0 + abs(Int(bytes[index + $1]) - Int(other.bytes[otherIndex + $1]))
                    }
                    if distance > 30 { differing += 1 }
                }
            }
            return Double(differing) / Double(xs.count * ys.count)
        }

        /// The pixel columns that content may use: the columns of the timeline bar are not content.
        func contentColumns(side: PillEdge) -> Range<Int> {
            let skip = Int(((Measure.timeline + Measure.timelineCap) * scale).rounded(.up))
            return side == .right ? 0..<(width - skip) : skip..<width
        }

        /// A column of page ground on the side away from the timeline, inside every page edge.
        func groundColumn(side: PillEdge) -> Int {
            side == .right ? Int(scale) : width - 1 - Int(scale)
        }

        /// The left and right ends of the longest line between two heights, in points. Nil when none takes most of
        /// the content width.
        func rule(from top: CGFloat, to bottom: CGFloat, side: PillEdge) -> (left: CGFloat, right: CGFloat)? {
            let ground = groundColumn(side: side)
            let columns = contentColumns(side: side)
            var longest = 0..<0
            for y in pixels(top...bottom).clamped(to: 0..<height) {
                var start = columns.lowerBound
                for x in columns {
                    if !differs(x, y, from: ground) {
                        start = x + 1
                    } else if x + 1 - start > longest.count {
                        longest = start..<(x + 1)
                    }
                }
            }
            guard longest.count >= Int(Double(columns.count) * 0.6) else { return nil }
            return (CGFloat(longest.lowerBound) / scale, CGFloat(longest.upperBound) / scale)
        }

        /// True when two pixels differ in colour.
        func differs(_ a: (x: Int, y: Int), _ b: (x: Int, y: Int)) -> Bool {
            let (first, second) = ((a.y * width + a.x) * 4, (b.y * width + b.x) * 4)
            return (0..<3).reduce(0) { $0 + abs(Int(bytes[first + $1]) - Int(bytes[second + $1])) } > 30
        }

        func pixels(_ range: ClosedRange<CGFloat>) -> Range<Int> {
            Int((range.lowerBound * scale).rounded())..<Int((range.upperBound * scale).rounded())
        }
    }

    /// The player of a new item opens at its top, so its wash keeps the full colour below the details and fades into
    /// the page ground at `Layout.washHeight`, as the specimen does when the item changes.
    /// The wash comes after its cover loads, so the check waits for it, but for less than the quiet spell.
    @MainActor
    func expectWashFromTheTop(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let player = app.descendants(matching: .any)["player-overlay"].firstMatch
        XCTAssertTrue(player.exists, "No player", file: file, line: line)
        // The overlay lies under the status bar, so the wash starts at the top of the screen at the latest.
        let top = max(player.frame.minY - app.frame.minY, 0)
        let points = (
            top: top + 24, solid: top + Layout.washHeight * Layout.washSolid - 16, ground: top + Layout.washHeight + 16
        )
        guard points.ground < app.frame.height else {
            return XCTFail("The screen is shorter than the wash", file: file, line: line)
        }
        let deadline = Date().addingTimeInterval(4)
        var found = "no screenshot"
        repeat {
            if let screen = ScreenPixels(app) {
                let x = screen.groundColumn(side: .right)
                let pixel = { (y: CGFloat) in (x: x, y: min(Int((y * screen.scale).rounded()), screen.height - 1)) }
                let even = !screen.differs(pixel(points.top), pixel(points.solid))
                let washed = screen.differs(pixel(points.solid), pixel(points.ground))
                if even, washed { return }
                found = "full colour to the solid stop: \(even), wash above the ground: \(washed)"
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        } while Date() < deadline
        snap(app, "08d-next-player")
        XCTFail("The wash of the next item does not start at the top: \(found)", file: file, line: line)
    }

    /// The bounds of the pixels inside `frame` that differ from the page ground, in screen points. A list cell spans
    /// the screen; its top and bottom point are skipped, so a row hairline does not count.
    @MainActor
    func ink(in frame: CGRect, of app: XCUIApplication, side: PillEdge) -> CGRect? {
        guard let screen = ScreenPixels(app) else { return nil }
        return ink(in: frame, on: screen, of: app, side: side)
    }

    /// The same bounds in a picture that the caller took.
    @MainActor
    func ink(in frame: CGRect, on screen: ScreenPixels, of app: XCUIApplication, side: PillEdge) -> CGRect? {
        guard frame.width > 0, frame.height > 2 else { return nil }
        let local = frame.offsetBy(dx: -app.frame.minX, dy: -app.frame.minY)
        let allowed = screen.contentColumns(side: side)
        let columns = screen.pixels(local.minX...local.maxX).clamped(to: allowed)
        let hairline: CGFloat = frame.width >= app.frame.width - 1 ? 1 : 0
        let rows = screen.pixels((local.minY + hairline)...(local.maxY - hairline)).clamped(to: 0..<screen.height)
        let ground = screen.groundColumn(side: side)
        var (minX, maxX, minY, maxY) = (Int.max, Int.min, Int.max, Int.min)
        for y in rows {
            for x in columns where screen.differs(x, y, from: ground) {
                (minX, maxX, minY, maxY) = (min(minX, x), max(maxX, x), min(minY, y), max(maxY, y))
            }
        }
        guard minX <= maxX else { return nil }
        let scale = screen.scale
        return CGRect(
            x: app.frame.minX + CGFloat(minX) / scale, y: app.frame.minY + CGFloat(minY) / scale,
            width: CGFloat(maxX + 1 - minX) / scale, height: CGFloat(maxY + 1 - minY) / scale)
    }

    /// The hairline between two adjacent list rows, from its drawn pixels, against the page edges: the specimen
    /// hairline spans the row content from the leading to the trailing page edge.
    @MainActor
    func expectHairline(
        between upper: XCUIElement, and lower: XCUIElement, in app: XCUIApplication, side: PillEdge = .right,
        _ name: String, file: StaticString = #filePath, line: UInt = #line
    ) {
        guard let (below, screen) = stillPicture(of: lower, in: app) else {
            return XCTFail("\(name): no screenshot", file: file, line: line)
        }
        let border = below.minY - app.frame.minY
        XCTAssertEqual(upper.frame.maxY, below.minY, accuracy: 1, "\(name): the rows are not adjacent")
        let ground = screen.groundColumn(side: side)
        let columns = screen.contentColumns(side: side)
        // The hairline is the row near the border with the longest run of ink.
        let spans = screen.pixels((border - 1)...(border + 1)).compactMap { y -> Range<Int>? in
            let ink = columns.filter { screen.differs($0, y, from: ground) }
            guard let first = ink.first, let last = ink.last else { return nil }
            return first..<(last + 1)
        }
        guard let span = spans.max(by: { $0.count < $1.count }) else {
            return XCTFail("\(name): no hairline", file: file, line: line)
        }
        let frame = CGRect(
            x: app.frame.minX + CGFloat(span.lowerBound) / screen.scale, y: below.minY,
            width: CGFloat(span.count) / screen.scale, height: 1 / screen.scale)
        expectPageEdges(frame, in: app, side: side, trailing: true, name, file: file, line: line)
    }

    /// A hairline between two heights: one pixel row with a run of differing pixels over most of the page width.
    /// Text leaves gaps in its pixel rows, so only a rule makes a run that long.
    @MainActor
    func expectRule(
        from top: CGFloat, to bottom: CGFloat, in app: XCUIApplication, side: PillEdge = .right, _ name: String,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        guard let screen = ScreenPixels(app) else { return XCTFail("\(name): no screenshot", file: file, line: line) }
        let rule = screen.rule(from: top - app.frame.minY, to: bottom - app.frame.minY, side: side)
        XCTAssertNotNil(rule, "\(name): no hairline between \(top) and \(bottom)", file: file, line: line)
    }

    /// The left and right page insets of Layout.swift for the timeline that the app shows now, if any.
    @MainActor
    func pageInsets(_ app: XCUIApplication, side: PillEdge) -> (left: CGFloat, right: CGFloat) {
        let shown = app.descendants(matching: .any)["timeline"].exists
        return Layout.sideInsets(timelineOnLeft: shown ? side == .left : nil)
    }

    /// The distance of a drawn frame from the display edges against the page edges of Layout.swift. A shown
    /// timeline adds its width on its side; without one both sides are equal. A text checks only its leading edge: its frame can run to the trailing inset.
    /// The drawn edge of a letter sits up to a point inside its frame, so a text takes a wider tolerance.
    @MainActor
    func expectPageEdges(
        _ frame: CGRect, in app: XCUIApplication, side: PillEdge = .right, trailing: Bool = false,
        _ name: String, file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertGreaterThan(frame.width, 0, "No \(name)", file: file, line: line)
        let (left, right) = pageInsets(app, side: side)
        XCTAssertEqual(
            frame.minX - app.frame.minX, left, accuracy: trailing ? 1 : 2, "\(name): left inset, frame \(frame)",
            file: file, line: line)
        if trailing {
            XCTAssertEqual(
                app.frame.maxX - frame.maxX, right, accuracy: 1, "\(name): right inset, frame \(frame)",
                file: file, line: line)
        }
    }

    /// The most room that a text line leaves between its line box and its ink on one side: half of the line
    /// box less the cap height. Ascenders and descenders only make the room smaller.
    func bearing(_ style: TypeStyle?) -> CGFloat {
        guard let style else { return 0 }
        return style.size * max(style.lineHeight - Self.capHeight, 0) / 2
    }

    /// The cap height of the faces, in em. It is a little lower than the faces measure, so the bearing is an upper
    /// limit.
    static let capHeight: CGFloat = 0.66

    /// The round play button of a movement row ends on the trailing page edge, as the specimen `.round` does.
    @MainActor
    func expectMovementPlayEdge(
        _ app: XCUIApplication, side: PillEdge = .right, file: StaticString = #filePath, line: UInt = #line
    ) {
        // The identifier of the movement row covers the identifiers inside it, so the label finds the button.
        let button = app.buttons["Play from here"].firstMatch
        XCTAssertTrue(reveal(button, in: app).exists, "No movement play button", file: file, line: line)
        guard let (frame, screen) = stillPicture(of: button, in: app),
            let circle = ink(in: frame, on: screen, of: app, side: side)
        else {
            return XCTFail("The movement play button draws nothing", file: file, line: line)
        }
        let right = pageInsets(app, side: side).right
        XCTAssertEqual(
            app.frame.maxX - circle.maxX, right, accuracy: 1, "Movement play: right inset, circle \(circle)",
            file: file, line: line)
        XCTAssertEqual(
            circle.width, Layout.roundButton, accuracy: 1, "Movement play: circle \(circle)", file: file, line: line)
    }

    /// The vertical gap from the foot of one drawn frame to the top of the next, against a gap of Layout.swift.
    /// The gap of the specimen runs between line boxes; ink sits inside them. So a text side of the gap may add its
    /// bearing, and a shape side adds nothing.
    @MainActor
    func expectGap(
        from upper: CGRect, to lower: CGRect, _ gap: CGFloat, _ name: String, upperText: TypeStyle? = nil,
        lowerText: TypeStyle? = nil, file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertFalse(upper.isEmpty || lower.isEmpty, "\(name): an element is missing", file: file, line: line)
        let measured = lower.minY - upper.maxY
        let most = gap + bearing(upperText) + bearing(lowerText)
        XCTAssertGreaterThanOrEqual(
            measured, gap - 1.5, "\(name): gap \(measured) below \(gap), \(upper) to \(lower)", file: file, line: line)
        XCTAssertLessThanOrEqual(
            measured, most + 1.5, "\(name): gap \(measured) above \(most), \(upper) to \(lower)", file: file,
            line: line)
    }

    @MainActor
    func checkFavouritesFirstGap(_ app: XCUIApplication) {
        let summary = app.staticTexts["list-summary"]
        let heading = app.buttons["section-fold"].firstMatch
        XCTAssertTrue(summary.waitUntilExists(timeout: 10))
        XCTAssertTrue(heading.waitUntilExists(timeout: 10))
        expectGap(
            from: drawn(summary, in: app), to: drawn(heading, in: app), Layout.listFirstGap,
            "Favourites summary to first section", upperText: .body, lowerText: Layout.sectionHeading)
    }

    /// Opens a composer from the Composers page and sets the favourite. The page stays open.
    @MainActor
    func favouriteComposer(_ app: XCUIApplication, _ name: String) {
        composer(app, name).tap()
        let mark = app.buttons["favourite-composer"]
        XCTAssertTrue(mark.waitUntilExists(timeout: 10))
        if mark.value as? String != "Favourite" { mark.tap() }
        XCTAssertTrue(eventually(timeout: 5) { mark.value as? String == "Favourite" })
    }

    /// Opens a work from its composer page, sets the favourite and goes back.
    @MainActor
    func favouriteWork(_ app: XCUIApplication, _ title: String) {
        let row = app.buttons.matching(identifier: "work")
            .matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
        reveal(row, in: app).tap()
        let mark = app.buttons["favourite-work"]
        XCTAssertTrue(mark.waitUntilExists(timeout: 10), "\(title) opens no work page")
        if mark.value as? String != "Favourite" { mark.tap() }
        XCTAssertTrue(eventually(timeout: 5) { mark.value as? String == "Favourite" })
        back(app)
        XCTAssertTrue(row.waitUntilExists(timeout: 10))
    }

    /// Composers and their works are rows of one list with the same spacing. The hairline above a composer spans the
    /// page, the hairline above a work starts at the work names, and none follows the last row.
    @MainActor
    func checkFavouritesRows(_ app: XCUIApplication) {
        let composers = app.buttons.matching(identifier: "favourite-composer-row")
        XCTAssertTrue(composers.element(boundBy: 1).waitUntilExists(timeout: 10), "Favourites has no two composers")
        XCTAssertTrue(waitUntilStill(composers.element(boundBy: 1)), "The Favourites page does not settle")
        // The frame of a button that fills its list cell holds the row padding too.
        func content(_ element: XCUIElement) -> CGRect {
            let frame = element.frame
            return frame.width >= app.frame.width - 1 ? frame.insetBy(dx: 0, dy: Layout.rowPadding) : frame
        }
        let heads = composers.allElementsBoundByIndex.map { content($0) }
        let works = app.buttons.matching(identifier: "work").allElementsBoundByIndex.map { content($0) }
        let recordings = app.buttons.matching(identifier: "favourite").allElementsBoundByIndex.map { content($0) }
        XCTAssertEqual(heads.count, 2, "Composer rows")
        XCTAssertEqual(works.count, 3, "Work rows")
        // A margin inside the cell of the second composer would make its row taller than the first.
        XCTAssertEqual(heads[1].height, heads[0].height, accuracy: 1, "The composer rows differ in height")
        guard let screen = ScreenPixels(app) else { return XCTFail("Favourites: no screenshot") }
        let insets = pageInsets(app, side: .right)
        let lines = (heads + works + recordings).sorted { $0.minY < $1.minY }
        for (upper, lower) in zip(lines, lines.dropFirst()) where !recordings.contains(lower) {
            let isWork = works.contains(lower)
            let name = "\(isWork ? "Work" : "Composer") row at \(lower.minY)"
            expectGap(from: upper, to: lower, 2 * Layout.rowPadding, name)
            let (top, bottom) = (upper.maxY - app.frame.minY, lower.minY - app.frame.minY)
            guard let rule = screen.rule(from: top, to: bottom, side: .right) else {
                XCTFail("\(name): no hairline above it")
                continue
            }
            let start = insets.left + (isWork ? Layout.listGroupLineStart : 0)
            XCTAssertEqual(rule.left, start, accuracy: 1, "\(name): start of the hairline above it")
            XCTAssertEqual(rule.right, app.frame.width - insets.right, accuracy: 1, "\(name): end of its hairline")
        }
        if let last = lines.last {
            let bottom = last.maxY - app.frame.minY
            XCTAssertNil(
                screen.rule(from: bottom, to: bottom + 2 * Layout.rowPadding, side: .right),
                "A hairline follows the last row")
        }
    }

    /// The height of a text in whole line pitches of its style, as the CSS line-height gives them.
    @MainActor
    func expectLinePitch(
        _ height: CGFloat, _ style: TypeStyle, _ name: String, file: StaticString = #filePath, line: UInt = #line
    ) {
        let pitch = style.size * style.lineHeight
        let lines = max((height / pitch).rounded(), 1)
        XCTAssertEqual(
            height, lines * pitch, accuracy: 1.5, "\(name): height \(height), not \(lines) lines of \(pitch)",
            file: file, line: line)
    }

    /// The work page against the specimen: title, meta line, Play, the tabs, then the Recordings heading.
    @MainActor
    func checkWorkPage(_ app: XCUIApplication) {
        // The work title is the favourite button, which hides its text from static-text queries.
        let titleElement = app.buttons["favourite-work"]
        let composerElement = app.buttons["work-composer"]
        let playElement = app.buttons["play-work"]
        let tabsElement = app.descendants(matching: .any)["work-tabs"].firstMatch
        let headingElement = app.descendants(matching: .any)["section-heading"].firstMatch
        for element in [titleElement, composerElement, playElement, tabsElement, headingElement] {
            XCTAssertTrue(element.waitUntilExists(timeout: 10), "No \(element)")
        }
        let title = drawn(titleElement, in: app)
        let composer = drawn(composerElement, in: app)
        let play = drawn(playElement, in: app)
        let tabs = drawn(tabsElement, in: app)
        let heading = drawn(headingElement, in: app)
        // The title cell holds the row insets of the page heading around the text.
        let titleCell = titleElement.frame
        let titleBox =
            titleCell.width >= app.frame.width - 1
            ? titleCell.height - Layout.headTop - Layout.metaTop : titleCell.height
        expectLinePitch(titleBox, Layout.pageTitle, "Work title")
        expectPageEdges(title, in: app, "Work title")
        expectPageEdges(composer, in: app, "Composer line")
        expectPageEdges(play, in: app, trailing: true, "Play")
        expectPageEdges(tabs, in: app, trailing: true, "Tabs")
        expectPageEdges(heading, in: app, "Recordings heading")
        expectGap(
            from: title, to: composer, Layout.metaTop, "Title to meta", upperText: Layout.pageTitle,
            lowerText: Layout.metaLine)
        // The composer and the date share the meta line; the lower of the two ends it.
        let date = app.buttons["composed"].firstMatch
        let meta = date.exists && date.frame.maxY > composer.maxY ? drawn(date, in: app) : composer
        expectGap(
            from: meta, to: play, Layout.headBottom + Layout.buttonRowTop, "Meta to Play", upperText: Layout.metaLine)
        expectGap(from: play, to: tabs, Layout.segmentedTop, "Play to tabs")
        expectGap(from: tabs, to: heading, Layout.sectionTop, "Tabs to Recordings", lowerText: Layout.sectionHeading)
    }

    /// The hairline between two recording rows. It fails when the page has no pair, so the check cannot pass unrun.
    @MainActor
    func checkRecordingHairline(_ app: XCUIApplication) {
        let recordings = app.buttons.matching(identifier: "recording")
        XCTAssertTrue(recordings.element(boundBy: 1).waitUntilExists(timeout: 10), "The work has no two recordings")
        // The rows exist while the push still slides the page; the pixels then read the edge of the old page.
        XCTAssertTrue(waitUntilStill(recordings.element(boundBy: 1)), "The work page does not settle")
        expectHairline(
            between: recordings.element(boundBy: 0), and: recordings.element(boundBy: 1), in: app,
            "Recording hairline")
    }

    /// The composer page without a picture against the specimen: Chronology, the tabs, the chips, the Works heading.
    @MainActor
    func checkComposerPage(_ app: XCUIApplication) {
        let chronologyElement = app.buttons["composer-chronology"]
        let tabsElement = app.descendants(matching: .any)["composer-tabs"].firstMatch
        let chipElement = app.buttons.matching(identifier: "genre-chip").firstMatch
        let headingElement = app.descendants(matching: .any)["section-heading"].firstMatch
        for element in [chronologyElement, tabsElement, chipElement, headingElement] {
            XCTAssertTrue(element.waitUntilExists(timeout: 10), "No \(element)")
        }
        let chronology = drawn(chronologyElement, in: app)
        let tabs = drawn(tabsElement, in: app)
        let chip = drawn(chipElement, in: app)
        let heading = drawn(headingElement, in: app)
        expectPageEdges(chronology, in: app, trailing: true, "Chronology")
        expectPageEdges(tabs, in: app, trailing: true, "Works and About")
        expectPageEdges(chip, in: app, "First chip")
        expectPageEdges(heading, in: app, "Works heading")
        expectGap(from: chronology, to: tabs, Layout.segmentedTop, "Chronology to tabs")
        expectGap(from: tabs, to: chip, Layout.chipsTop, "Tabs to chips")
        expectGap(from: chip, to: heading, Layout.sectionTop, "Chips to Works", lowerText: Layout.sectionHeading)
    }

    /// A performer without a picture: the name sits where a page title sits, and the tabs follow at the specimen
    /// gap, with no room for a Chronology button.
    @MainActor
    func checkPerformerHead(_ app: XCUIApplication, titleBottom: CGFloat) {
        let nameElement = app.descendants(matching: .any)["performer-name"].firstMatch
        let tabsElement = app.descendants(matching: .any)["performer-tabs"].firstMatch
        for element in [nameElement, tabsElement] {
            XCTAssertTrue(element.waitUntilExists(timeout: 10), "No \(element)")
        }
        XCTAssertFalse(app.descendants(matching: .any)["performer-picture"].exists)
        // The name element reaches up under the back button, so the ink is read on the title line only.
        let element = nameElement.frame
        let line = Layout.pageTitle.size * Layout.pageTitle.lineHeight
        let band = CGRect(x: element.minX, y: element.maxY - line, width: element.width, height: line)
        let name = ink(in: band, of: app, side: .right) ?? element
        let tabs = drawn(tabsElement, in: app)
        // The name sits where the title of every other page sits. The name element reaches up under
        // the bar, so only the bottoms of the two lines compare.
        XCTAssertEqual(name.maxY, titleBottom, accuracy: 2, "Performer name is not at the page title: \(name)")
        expectPageEdges(name, in: app, "Performer name")
        expectPageEdges(tabs, in: app, trailing: true, "Albums and About")
        expectGap(
            from: name, to: tabs, Layout.personHeadBottom + Layout.segmentedTop, "Name to tabs",
            upperText: Layout.pageTitle)
        // The album grid is a .section on the plain page list, so the section gap follows the tabs.
        // The placeholder fill is close to the page ground, so the element frame stands in for the ink.
        // Different title heights must not move the covers from the top of their grid row.
        let covers = app.buttons.matching(identifier: "performer-album").allElementsBoundByIndex.map(\.frame)
            .sorted { $0.minY < $1.minY }.prefix(2).sorted { $0.minX < $1.minX }
        guard covers.count == 2 else { return XCTFail("The performer needs two album covers") }
        let left = covers[0]
        let right = covers[1]
        XCTAssertGreaterThan(abs(left.height - right.height), 2, "The album titles need different line counts")
        XCTAssertEqual(left.minY, right.minY, accuracy: 2, "The album covers are not top-aligned")
        expectPageEdges(left, in: app, "First album")
        expectGap(from: tabs, to: left, Layout.sectionTop, "Tabs to albums")
        checkTabs(app, "performer-tabs", from: "Albums", to: "About")
        tabsElement.buttons["Albums"].tap()
    }

    /// The flat tabs of a person page: a tap selects the other tab and shows its content at once.
    @MainActor
    func checkTabs(_ app: XCUIApplication, _ identifier: String, from first: String, to second: String) {
        let tabs = app.descendants(matching: .any)[identifier].firstMatch
        XCTAssertTrue(reveal(tabs, in: app).waitUntilExists(timeout: 10), "No \(identifier)")
        XCTAssertTrue(tabs.buttons[first].isSelected, "\(first) is not selected")
        tabs.buttons[second].tap()
        let tags = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Name in your tags'"))
        XCTAssertTrue(reveal(tags.firstMatch, in: app).waitUntilExists(timeout: 5), "\(second) shows no tags")
        // The About tab of both person pages is one shared plain list: its rows keep the page edges.
        expectPageEdges(drawn(tags.firstMatch, in: app), in: app, "\(identifier) tags row")
        XCTAssertTrue(tabs.buttons[second].isSelected, "\(second) is not selected")
        XCTAssertFalse(tabs.buttons[first].isSelected, "\(first) stays selected")
    }

    /// Opens a recording, leaves it paused in the player and goes back to the list of composers.
    @MainActor
    func pausedPlayerInLibrary(_ app: XCUIApplication) -> XCUIElement {
        openRecording(app)
        playPaused(app)
        back(app, times: 3)
        let miniPlayer = app.descendants(matching: .any)["mini-player"].firstMatch
        XCTAssertTrue(miniPlayer.waitUntilExists(timeout: 10))
        return miniPlayer
    }

    enum RevealDirection {
        case bottom, top
    }

    /// Scrolls until the element is on screen and clear of the tab row and the mini player.
    /// Lists create rows only when they come near the screen.
    /// A short drag has no momentum, so it cannot move the element past the screen.
    @MainActor
    @discardableResult
    func reveal(
        _ element: XCUIElement, in app: XCUIApplication, toward direction: RevealDirection = .bottom
    ) -> XCUIElement {
        let row = app.descendants(matching: .any)["tab-row"].firstMatch
        let bar = app.sliders["position"].firstMatch
        var frames: [CGRect] = []
        for _ in 0..<14 {
            if element.exists {
                // A tap on a row under the tab row would open a tab or the player.
                let floor = row.exists ? row.frame.minY : app.frame.maxY
                // isHittable fails the test when the element has no activation point, as a row that the list
                // has moved off screen, or that a lookup moves while it settles. Only an element whose frame lies
                // on screen and has stopped moving is asked.
                let frame = element.frame
                frames.append(frame)
                if frame.minY >= app.frame.minY, frame.maxY <= floor, !frame.isEmpty {
                    // On a slow runner the frame reads alone can use up the wait. A drag would then move a visible
                    // element off the page, so the next round looks again.
                    guard waitUntilStill(element, timeout: 3) else { continue }
                    let still = element.frame
                    if still.minY >= app.frame.minY, still.maxY <= floor, !still.isEmpty, element.isHittable {
                        return element
                    }
                }
            }
            // A drag that starts on the playback bar scrubs and does not scroll, so it starts below the bar.
            let startY: CGFloat = direction == .bottom ? 0.6 : 0.35
            let start = CGPoint(x: app.frame.midX, y: app.frame.minY + app.frame.height * startY)
            let onBar = bar.exists && bar.frame.insetBy(dx: 0, dy: -Measure.hitTarget).contains(start)
            let lower: CGFloat = onBar ? 0.78 : 0.6
            let upper: CGFloat = onBar ? 0.53 : 0.35
            let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: direction == .bottom ? lower : upper))
            let to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: direction == .bottom ? upper : lower))
            from.press(forDuration: 0.05, thenDragTo: to)
        }
        reportHitTest(of: element, in: app, frames: frames)
        return element
    }

    /// Taps Done in Edit Library and checks the heading of the row that was edited or added.
    @MainActor
    func closeLibraryEdit(
        _ app: XCUIApplication, edited heading: String, file: StaticString = #filePath, line: UInt = #line
    ) {
        let done = app.buttons["edit-done"]
        XCTAssertTrue(done.waitUntilExists(timeout: 5), "Edit Library has no Done", file: file, line: line)
        done.tap()
        XCTAssertTrue(done.waitUntilGone(timeout: 5), "Done leaves the sheet up", file: file, line: line)
        expectHitPoint(ofHeading: heading, in: app, file: file, line: line)
    }

    /// A Library heading in clear view must have a hit point. Without one a tap still works, but VoiceOver may not
    /// reach the heading. Only the frame moves the page here, and the hit point is read once: a drag or a second read
    /// could hide the fault.
    @MainActor
    func expectHitPoint(
        ofHeading identifier: String, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line
    ) {
        let heading = app.buttons[identifier].firstMatch
        let top = app.navigationBars.firstMatch.frame.maxY
        let floor = app.descendants(matching: .any)["tab-row"].firstMatch.frame.minY
        func isClear(_ frame: CGRect) -> Bool {
            !frame.isEmpty && frame.minY >= top - 1 && frame.maxY <= floor
        }
        for _ in 0..<8 {
            // The closing sheet can leave a new row so far above the screen that the list has not made it yet.
            var isAbove = true
            if heading.waitUntilExists(timeout: 2) {
                guard waitUntilStill(heading, timeout: 3) else { continue }
                let frame = heading.frame
                if isClear(frame) { break }
                isAbove = frame.minY < top
            }
            let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: isAbove ? 0.35 : 0.6))
            let to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: isAbove ? 0.6 : 0.35))
            from.press(forDuration: 0.05, thenDragTo: to)
        }
        guard heading.exists else { return XCTFail("No heading \(identifier)", file: file, line: line) }
        let frame = heading.frame
        guard isClear(frame) else {
            return XCTFail(
                "\(identifier) at \(frame) is not in clear view from \(top) to \(floor)", file: file, line: line)
        }
        // XCTest offers no public read of the point: an element in clear view that is not hittable has {-1, -1}.
        let isHittable = heading.isHittable
        print("Hit point after Edit Library: \(identifier) at \(frame): \(isHittable ? "valid" : "{-1, -1}")")
        guard !isHittable else { return }
        reportHitTest(of: heading, in: app, frames: [frame])
        XCTFail("\(identifier) at \(frame) has the hit point {-1, -1}", file: file, line: line)
    }

    /// The log tells whether the page moved, what lies at the point, and whether only this element has no hit point.
    @MainActor
    private func reportHitTest(of element: XCUIElement, in app: XCUIApplication, frames: [CGRect]) {
        guard element.exists, let root = try? app.snapshot() else { return }
        let frame = element.frame
        let point = CGPoint(x: frame.midX, y: frame.midY)
        guard !frame.isEmpty, root.frame.contains(frame) else { return }
        var lines = ["No hit at \(point): \(element.debugDescription)"]
        lines.append("Frame before each drag: \(frames.map { String(describing: $0) }.joined(separator: ", "))")
        for id in ["library-edit", "library-card", "tab-library"] {
            let other = app.descendants(matching: .any)[id].firstMatch
            // isHittable fails the test for an element off screen.
            guard other.exists, root.frame.contains(other.frame), !other.frame.isEmpty else { continue }
            lines.append("\(id) at \(other.frame): hittable \(other.isHittable)")
        }
        // The path names the window and the container of each element at the point.
        var pending: [(node: any XCUIElementSnapshot, path: String)] = [(root, "0")]
        while let next = pending.popLast() {
            let node = next.node
            if node.frame.contains(point) {
                lines.append(
                    "\(next.path) type \(node.elementType.rawValue) \(node.frame) '\(node.identifier)' '\(node.label)'")
            }
            for (index, child) in node.children.enumerated().reversed() {
                pending.append((node: child, path: "\(next.path).\(index)"))
            }
        }
        print(lines.joined(separator: "\n"))
    }

    /// XCTest can choose an invalid activation point while a list row moves. Send one tap after layout settles.
    @MainActor
    func tapVisible(
        _ element: XCUIElement, in app: XCUIApplication, offset: CGVector = CGVector(dx: 0.5, dy: 0.5)
    ) {
        guard element.waitUntilExists(timeout: 10) else { return XCTFail("The tap target does not exist") }
        reveal(element, in: app)
        guard waitUntilStill(element), eventually(timeout: 5, { element.exists && element.isHittable }) else {
            return XCTFail("The tap target is not ready: \(element)")
        }
        let frame = element.frame
        let tabs = app.descendants(matching: .any)["tab-row"].firstMatch
        let floor = tabs.exists ? tabs.frame.minY : app.frame.maxY
        guard !frame.isEmpty, frame.minY >= app.frame.minY, frame.maxY <= floor else {
            return XCTFail("The tap target is outside the visible page: \(frame)")
        }
        app.coordinate(withNormalizedOffset: .zero)
            .withOffset(
                CGVector(
                    dx: frame.minX - app.frame.minX + frame.width * offset.dx,
                    dy: frame.minY - app.frame.minY + frame.height * offset.dy)
            ).tap()
    }

    /// The fields of the open notes. A field that grows with its lines can be a text view.
    @MainActor
    func noteFields(_ app: XCUIApplication) -> XCUIElementQuery {
        app.descendants(matching: .any).matching(
            NSPredicate(
                format: "identifier == 'note-field' AND (elementType == %lu OR elementType == %lu)",
                XCUIElement.ElementType.textField.rawValue, XCUIElement.ElementType.textView.rawValue))
    }

    @MainActor
    func noteField(_ app: XCUIApplication) -> XCUIElement { noteFields(app).firstMatch }

    /// The buttons of the open note sit on screen, on top of the keyboard, with no scroll by the walk.
    @MainActor
    func expectButtonsAboveKeyboard(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let keyboard = app.keyboards.firstMatch
        let save = app.buttons["save-note"]
        // The keyboard element leaves out its suggestion bar, so only a hit test shows that nothing covers Save.
        let above = {
            save.exists && !save.frame.isEmpty && save.frame.minY >= app.frame.minY
                && save.frame.maxY <= keyboard.frame.minY && save.isHittable
        }
        // The keyboard grows after it shows, for its suggestion bar. Save must stay above it once both are still.
        XCTAssertTrue(eventually(timeout: 5, above), "Save never showed above the keyboard", file: file, line: line)
        _ = waitUntilStill(keyboard)
        _ = waitUntilStill(save)
        XCTAssertTrue(
            above(), "Save is not above the keyboard: \(save.frame), keyboard \(keyboard.frame)", file: file,
            line: line)
    }

    /// The first keyboard of a new simulator shows the system tip on sliding to type over the lower half of the
    /// screen. A screenshot taken while it shows hides the controls below the field.
    @MainActor
    func dismissKeyboardTip(_ app: XCUIApplication) {
        let tip = app.buttons["Continue"]
        if tip.waitUntilExists(timeout: 3) { tip.tap() }
    }

    /// The seconds of a shown time such as 1:48 or 1:02:03.
    static func seconds(_ time: String) -> Double {
        time.split(separator: ":").reduce(0) { $0 * 60 + (Double($1) ?? 0) }
    }

    /// Reads the condition until it holds or the time is over. The time ends only between two complete reads.
    /// An XCTWaiter that times out interrupts the read in progress, and an interrupted frame read fails the test
    /// with an invalid activation point instead of a false value.
    @MainActor
    func eventually(timeout: TimeInterval, _ condition: () -> Bool) -> Bool {
        var left = timeout
        while left > 0 {
            let began = Date()
            if condition() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
            left -= BlockedRead.charge(Date().timeIntervalSince(began))
        }
        return condition()
    }

    /// True when the frame of the element stays the same for three samples 0.2 s apart.
    @MainActor
    func waitUntilStill(_ element: XCUIElement, timeout: TimeInterval = 10) -> Bool {
        var last: CGRect?
        var same = 0
        let start = Date()
        // Keep the samples in memory so that log output does not delay a frame read.
        var samples: [(began: TimeInterval, ended: TimeInterval, frame: CGRect?, same: Int)] = []
        let settled = eventually(timeout: timeout) {
            let began = Date().timeIntervalSince(start)
            guard element.exists else {
                samples.append((began, Date().timeIntervalSince(start), nil, 0))
                last = nil
                same = 0
                return false
            }
            let now = element.frame
            same = now == last ? same + 1 : 0
            last = now
            let ended = Date().timeIntervalSince(start)
            samples.append((began, ended, now, same))
            return same >= 3
        }
        if !settled {
            let lines = samples.map { sample in
                let frame = sample.frame.map { String(describing: $0) } ?? "missing"
                return "\(sample.began)–\(sample.ended)s: \(frame), equal transitions: \(sample.same)"
            }
            print("waitUntilStill timed out (\(timeout)s):\n\(lines.joined(separator: "\n"))")
        }
        return settled
    }

    @MainActor
    func snap(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

/// A read that meets a page change can hang in XCTest for about 11 seconds, and the app stands still with it. Such a read
/// says nothing about the time that the app needs, so a wait counts it as one second. Ordinary reads stay below six
/// seconds, also on a slow runner, and count in full.
enum BlockedRead {
    static let shortest: TimeInterval = 8

    static func charge(_ time: TimeInterval) -> TimeInterval { time < shortest ? time : 1 }
}

extension XCUIElement {
    func waitUntilExists(timeout: TimeInterval) -> Bool {
        poll(timeout, until: { exists }, rest: { waitForExistence(timeout: $0) })
    }

    func waitUntilGone(timeout: TimeInterval) -> Bool {
        poll(timeout, until: { !exists }, rest: { waitForNonExistence(timeout: $0) })
    }

    /// XCTest delays its first poll even when the element already has the required state, so the first read is made
    /// here. It shares the time of the wait. When a read hangs, the wait goes on for the time that the read took away.
    private func poll(_ timeout: TimeInterval, until isMet: () -> Bool, rest: (TimeInterval) -> Bool) -> Bool {
        let start = Date()
        if isMet() { return true }
        let left = max(0, timeout - BlockedRead.charge(Date().timeIntervalSince(start)))
        let resumed = Date()
        if rest(left) { return true }
        let hung = Date().timeIntervalSince(resumed) - left
        return hung >= BlockedRead.shortest && rest(min(hung, timeout))
    }

    /// Waits until the element carries the selected trait.
    func waitForSelection(timeout: TimeInterval) -> Bool {
        let selected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isSelected == true"), object: self)
        return XCTWaiter.wait(for: [selected], timeout: timeout) == .completed
    }
}

/// The way from the first launch to the first composer page.
final class OnboardingScreens: ScreensTestCase {
    /// Welcome, Connect with a refused login, then the Classical Filter with Continue off and on, then the first
    /// composer, whose page has the Library behind it. Nothing plays before the first recording that the listener
    /// starts, although the server holds a queue.
    @MainActor
    func testFirstLaunchLeadsToTheFirstComposer() throws {
        try leaveFixtureQueue(Self.queued)
        let app = try launchFresh(tips: true)
        let welcome = app.buttons["welcome-connect"]
        XCTAssertTrue(welcome.waitUntilExists(timeout: 10), "A fresh install does not open Welcome")
        XCTAssertEqual(app.staticTexts["page-heading"].label, "Klassik")
        XCTAssertFalse(app.tabBars["tab-row"].exists, "Welcome shows the tab bar")
        XCTAssertTrue(app.buttons["welcome-sample"].exists, "The walk build holds no login of the sample server")
        XCTAssertFalse(app.buttons["delete-all-data"].exists)
        XCTAssertFalse(app.staticTexts["welcome-stored-data"].exists)
        snap(app, "00a-welcome")
        welcome.tap()

        let connect = app.buttons["connect"]
        XCTAssertTrue(connect.waitUntilExists(timeout: 10))
        // As on every page, the form draws the heading and the bar stays empty.
        XCTAssertTrue(waitUntilStill(app.staticTexts["Connect to Your Server"].firstMatch))
        XCTAssertFalse(
            app.navigationBars.staticTexts["Connect to Your Server"].exists, "The bar of Connect shows a title")
        snap(app, "00b-connect")

        // A refused login keeps the entries and says why.
        let username = app.textFields["username"]
        let name = try XCTUnwrap(username.value as? String)
        // The text stands at the trailing edge, so a tap there puts the cursor behind it.
        let end = username.coordinate(withNormalizedOffset: CGVector(dx: 0.99, dy: 0.5))
        end.tap()
        username.typeText("x\n")
        app.secureTextFields["password"].tap()
        app.secureTextFields["password"].typeText("\n")
        let error = app.staticTexts["connect-error"]
        XCTAssertTrue(error.waitUntilExists(timeout: 30), "A refused login shows no reason")
        XCTAssertEqual(error.label, "Sign-in failed: the server refused the username or password.")
        let refused = try XCTUnwrap(username.value as? String)
        XCTAssertEqual(refused.count, name.count + 1, "The failed sign-in changed the username")
        snap(app, "00c-connect-failed")
        end.tap()
        username.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: refused.count) + name)
        signIn(app)

        // The Classical Filter page, before anything else loads.
        let proceed = app.buttons["filter-continue"]
        XCTAssertTrue(waitUntilStill(proceed))
        XCTAssertFalse(app.tabBars["tab-row"].exists, "Onboarding shows the tab bar")
        XCTAssertTrue(app.staticTexts["filter-totals"].label.hasSuffix("albums"))
        snap(app, "00d-filter-continue")
        let chips = app.buttons.matching(identifier: "filter-chip")
        chips.firstMatch.tap()
        XCTAssertTrue(eventually(timeout: 5) { chips.count == 1 })
        chips.firstMatch.tap()
        XCTAssertTrue(eventually(timeout: 10) { !proceed.isEnabled }, "Continue is on without an album")
        XCTAssertTrue(app.staticTexts["filter-continue-off"].exists, "Continue is off without a reason")
        snap(app, "00e-filter-continue-off")

        // A listener who quits comes back to the same step. Back opens Connect with the entries. These launches have
        // the tips on, as a listener has them.
        app.terminate()
        app.launchArguments = Self.settledLookups
        app.launch()
        XCTAssertTrue(proceed.waitUntilExists(timeout: 30), "A restart does not return to the Classical Filter")
        XCTAssertFalse(proceed.isEnabled)
        back(app)
        XCTAssertTrue(connect.waitUntilExists(timeout: 10), "Back does not open Connect")
        XCTAssertEqual(username.value as? String, name)
        signInAgain(app)

        app.textFields["filter-narrow"].tap()
        app.textFields["filter-narrow"].typeText("classical\n")
        let contains = app.buttons.matching(identifier: "filter-term")
            .matching(NSPredicate(format: "label BEGINSWITH %@", "contains classical,")).firstMatch
        XCTAssertTrue(contains.waitUntilExists(timeout: 5), "Typed text offers no contains term")
        reveal(contains, in: app).tap()
        bring(proceed) { app.swipeDown() }
        XCTAssertTrue(eventually(timeout: 10) { proceed.isEnabled }, "Continue stays off with an album")
        let closeButton = app.buttons["tip-close"]
        XCTAssertFalse(closeButton.exists, "A tip shows before Continue")
        proceed.tap()

        // The first composer. Its pictures arrive while the page shows, and nothing moves.
        let skip = app.buttons["first-composer-library"]
        XCTAssertTrue(skip.waitUntilExists(timeout: 30), "Continue opens no first composer")
        XCTAssertTrue(waitUntilStill(skip))
        XCTAssertFalse(app.tabBars["tab-row"].exists, "Onboarding shows the tab bar")
        XCTAssertEqual(app.staticTexts["page-heading"].label, "Start with a Composer")
        let cards = app.buttons.matching(identifier: "library-card")
        let mendelssohn = cards.matching(NSPredicate(format: "label CONTAINS %@", "Felix Mendelssohn")).firstMatch
        XCTAssertTrue(mendelssohn.exists, "The row lacks a composer. On screen: \(visibleTexts(app))")
        // Chopin has the most works of the fixture library. Mendelssohn is the first composer with one work.
        XCTAssertTrue(cards.firstMatch.label.contains("Chopin"), "First is \(cards.firstMatch.label)")
        let card = cards.firstMatch.frame
        let button = skip.frame
        // The tips wait for the end of Onboarding, longer than a page rests before its tip opens.
        XCTAssertFalse(closeButton.waitUntilExists(timeout: 3), "A tip shows on the first composer step")
        snap(app, "00p-first-composer")

        // Back keeps the filter, and a listener who quits comes back to this step.
        back(app)
        XCTAssertTrue(waitUntilStill(proceed), "Back does not open the Classical Filter")
        bring(proceed) { app.swipeDown() }
        XCTAssertTrue(eventually(timeout: 10) { proceed.isEnabled }, "Back lost the filter")
        proceed.tap()
        XCTAssertTrue(skip.waitUntilExists(timeout: 30), "Continue opens no first composer again")
        app.terminate()
        app.launch()
        XCTAssertTrue(skip.waitUntilExists(timeout: 30), "A restart does not return to the first composer")
        XCTAssertTrue(mendelssohn.waitUntilExists(timeout: 30), "No row after a restart")
        XCTAssertTrue(waitUntilStill(skip))
        XCTAssertEqual(cards.firstMatch.frame, card, "The row moved")
        XCTAssertEqual(skip.frame, button, "The button moved")

        mendelssohn.tap()
        // The page waits behind an open tip, so the tip goes first.
        expectTip(app, "favourite", title: "A Fermata for Your Favourites")
        closeTip(app, "favourite")
        XCTAssertTrue(
            app.navigationBars["Felix Mendelssohn"].waitUntilExists(timeout: 30), "The face opens no composer page")
        XCTAssertTrue(app.tabBars["tab-row"].waitUntilExists(timeout: 10))
        XCTAssertTrue(tab(app, "Library").isSelected)
        expectNothingPlays(app)
        snap(app, "00q-first-composer-page")
        back(app)
        expectTip(app, "rows", title: "Make the Library Your Own")
        closeTip(app, "rows")
        XCTAssertTrue(app.buttons["library-settings"].waitUntilExists(timeout: 10), "Back does not open the Library")
        expectNothingPlays(app)
        snap(app, "00f-library-after-onboarding")

        // The first recording brings the timeline, and the timeline brings its tip.
        let forward = app.buttons["page-forward"].firstMatch
        XCTAssertTrue(forward.waitUntilExists(timeout: 10), "No Forward to the composer")
        forward.tap()
        XCTAssertTrue(app.navigationBars["Felix Mendelssohn"].waitUntilExists(timeout: 10))
        reveal(app.buttons.matching(identifier: "work").firstMatch, in: app).tap()
        expectTip(app, "recordings", title: "Put Your Recording First")
        closeTip(app, "recordings")
        expectNothingPlays(app)
        app.buttons["play-work"].tap()
        expectTip(app, "timeline", title: "The Music at Your Fingertips")
        XCTAssertTrue(timeline(app).exists, "The first recording shows no timeline")
        snap(app, "00z-first-recording")
        closeTip(app, "timeline")

        app.terminate()
        app.launch()
        XCTAssertTrue(app.tabBars["tab-row"].waitUntilExists(timeout: 30), "Onboarding shows again")
    }

    /// The retained library can be deleted from Welcome after signing out.
    @MainActor
    func testDeleteAllDataFromWelcome() throws {
        let app = try launchAndConnect(openComposers: false)
        openSettings(app)
        reveal(app.buttons["server-connection"], in: app).tap()
        reveal(app.buttons["sign-out"], in: app).tap()
        let signOut = app.buttons.matching(
            NSPredicate(format: "label BEGINSWITH %@ AND identifier != %@", "Sign Out of ", "sign-out")
        ).firstMatch
        XCTAssertTrue(signOut.waitUntilExists(timeout: 5))
        signOut.tap()

        let welcome = app.buttons["welcome-connect"]
        let source = app.buttons["delete-all-data"]
        let help = app.staticTexts["welcome-stored-data"]
        XCTAssertTrue(welcome.waitUntilExists(timeout: 30))
        XCTAssertTrue(waitUntilStill(welcome))
        reveal(help, in: app)
        XCTAssertTrue(source.exists && help.exists)
        snap(app, "00-delete-welcome-stored")

        app.terminate()
        let ordinary = ["-hideTips"] + Self.settledLookups
        app.launchArguments =
            ordinary + [
                "-darkRoom", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
            ]
        app.launch()
        reveal(source, in: app)
        snap(app, "00-delete-welcome-stored-ax5-dark")
        reveal(help, in: app)
        snap(app, "00-delete-welcome-help-ax5-dark")

        app.terminate()
        app.launchArguments = ordinary
        app.launch()
        XCTAssertTrue(welcome.waitUntilExists(timeout: 30))
        XCTAssertTrue(waitUntilStill(welcome))
        let connectFrame = welcome.frame
        reveal(source, in: app).tap()
        let confirm = app.buttons.matching(
            NSPredicate(format: "label == %@ AND identifier != %@", "Delete All Data", "delete-all-data")
        ).firstMatch
        XCTAssertTrue(confirm.waitUntilExists(timeout: 5))
        snap(app, "00-delete-welcome-confirm")
        XCTAssertTrue(app.staticTexts["Delete All Data?"].firstMatch.exists)
        XCTAssertTrue(confirm.isHittable && confirm.isEnabled)
        confirm.tap()
        XCTAssertTrue(welcome.waitUntilExists(timeout: 30))
        XCTAssertTrue(waitUntilStill(welcome))
        XCTAssertFalse(source.exists)
        XCTAssertFalse(help.exists)
        // Without the section below, iOS can round the lower edge of the button to the next screen pixel.
        let frame = welcome.frame
        XCTAssertEqual(frame.minX, connectFrame.minX, accuracy: 0.5, "Connect moved sideways")
        XCTAssertEqual(frame.minY, connectFrame.minY, accuracy: 0.5, "Connect moved up or down")
        XCTAssertEqual(frame.width, connectFrame.width, accuracy: 0.5, "Connect changed its width")
        XCTAssertEqual(frame.height, connectFrame.height, accuracy: 0.5, "Connect changed its height")
        snap(app, "00-delete-welcome-after")
        welcome.tap()
        XCTAssertTrue(app.buttons["connect"].waitUntilExists(timeout: 10))
    }

    /// The same account after a sign-out takes the steps of a new installation. The listener skips the first composer,
    /// and the queue of the server comes back.
    @MainActor
    func testSignInAfterASignOutTakesEveryStep() throws {
        // Clear both copies before the ordinary launch so Sign Out has no write to finish.
        try clearFixtureQueue()
        let app = try launchAndConnect(openComposers: false)
        app.terminate()
        app.launchArguments = ["-hideTips"] + Self.settledLookups
        app.launch()
        waitForLibrary(app, openComposers: false)
        expectNothingPlays(app)
        openSettings(app)
        reveal(app.buttons["server-connection"], in: app).tap()
        XCTAssertTrue(app.navigationBars["Server Connection"].waitUntilExists(timeout: 10))
        reveal(app.buttons["sign-out"], in: app).tap()
        let confirm = app.buttons.matching(
            NSPredicate(format: "label BEGINSWITH %@ AND identifier != %@", "Sign Out of ", "sign-out")
        ).firstMatch
        XCTAssertTrue(confirm.waitUntilExists(timeout: 5), "No confirmation")
        confirm.tap()

        try leaveFixtureQueue(Self.queued)
        let welcome = app.buttons["welcome-connect"]
        XCTAssertTrue(welcome.waitUntilExists(timeout: 10), "Sign Out did not show Welcome")
        XCTAssertTrue(waitUntilStill(welcome))
        welcome.tap()
        XCTAssertTrue(waitUntilStill(app.buttons["connect"]), "Welcome does not open Connect")
        signIn(app)
        XCTAssertFalse(app.tabBars["tab-row"].exists, "The sign-in opens the app without a first composer")
        app.buttons["filter-continue"].tap()
        let skip = app.buttons["first-composer-library"]
        XCTAssertTrue(skip.waitUntilExists(timeout: 30), "Continue opens no first composer")
        XCTAssertTrue(waitUntilStill(skip))
        XCTAssertTrue(app.buttons["library-card"].firstMatch.exists, "The step offers no composer")
        expectNothingPlays(app)
        snap(app, "00za-first-composer-after-sign-out")
        skip.tap()
        waitForLibrary(app, openComposers: false)
        XCTAssertTrue(
            app.descendants(matching: .any)["mini-player"].firstMatch.waitUntilExists(timeout: 30),
            "The queue of the server did not come back")
        XCTAssertEqual(app.buttons["mini-player-pause"].label, "Resume")
        openPlayer(app)
        let title = app.buttons["favourite-recording"]
        XCTAssertTrue(title.waitUntilExists(timeout: 10))
        XCTAssertTrue(title.label.hasPrefix("Nocturne No. 4"), "The restored recording is \(title.label)")
    }

    /// The track of the queue on the server. The first composer of the walk did not write it.
    private static let queued = "Nocturne No. 4 in F major, Op. 15 No. 1"

    @MainActor
    private func expectNothingPlays(_ app: XCUIApplication) {
        XCTAssertFalse(app.descendants(matching: .any)["mini-player"].firstMatch.exists, "A player bar shows")
        XCTAssertFalse(timeline(app).exists, "A timeline shows")
    }

    /// The sample server without sign-up and without the Classical Filter, then the way to another server. The build
    /// holds the fixture login as its login.
    @MainActor
    func testTheSampleServerLeadsToTheFirstComposer() throws {
        let app = try launchFresh()
        let sample = app.buttons["welcome-sample"]
        XCTAssertTrue(sample.waitUntilExists(timeout: 10), "Welcome does not offer the sample server")
        sample.tap()
        let library = app.buttons["first-composer-library"]
        XCTAssertTrue(library.waitUntilExists(timeout: 60), "No first composer. On screen: \(visibleTexts(app))")
        XCTAssertTrue(waitUntilStill(library))
        XCTAssertEqual(app.staticTexts["page-heading"].label, "Start with a Composer")
        snap(app, "00u-first-composer-sample")

        // Before this step stands Welcome, not the Classical Filter.
        back(app)
        XCTAssertTrue(waitUntilStill(sample), "Back does not open Welcome")
        sample.tap()
        XCTAssertTrue(library.waitUntilExists(timeout: 60), "The sample server opens only once")
        XCTAssertTrue(waitUntilStill(library))
        library.tap()

        let own = app.buttons["connect-own-server"]
        XCTAssertTrue(own.waitUntilExists(timeout: 30), "The Library has no way to another server")
        XCTAssertTrue(waitUntilStill(own))
        snap(app, "00v-library-sample")
        own.tap()
        XCTAssertTrue(waitUntilStill(app.buttons["connect"]), "The line does not open Connect")
        snap(app, "00w-connect-own-server")
        back(app)
        XCTAssertTrue(waitUntilStill(own), "Back does not open the Library")
        own.tap()
        XCTAssertTrue(waitUntilStill(app.buttons["connect"]))

        // The address on Connect is another one, so this is the server of the listener.
        signIn(app)
        XCTAssertFalse(app.tabBars["tab-row"].exists, "The Classical Filter shows the tab bar")
        skipFirstComposer(app)
        XCTAssertTrue(app.buttons["library-settings"].waitUntilExists(timeout: 30), "No Library after Continue")
        XCTAssertFalse(own.exists, "The Library of an own server offers another one")
    }

    /// The guide shows no counts before sign-in. After it, the loss of "has a work" leads to the counts.
    @MainActor
    func testTaggingGuideInOnboarding() throws {
        let app = try launchFresh()
        let welcome = app.buttons["welcome-connect"]
        XCTAssertTrue(welcome.waitUntilExists(timeout: 10))
        app.links["How to Tag"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["How to Tag"].waitUntilExists(timeout: 10), "Welcome opens no guide")
        XCTAssertTrue(waitUntilStill(row(app, "guide-work")))
        XCTAssertFalse(app.buttons["guide-work"].exists, "The guide opens a list before sign-in")
        XCTAssertEqual(row(app, "guide-work").value as? String ?? "", "", "The guide shows a count before sign-in")
        snap(app, "00u-guide-before-sign-in")
        back(app)
        XCTAssertTrue(waitUntilStill(welcome), "Back does not return to Welcome")
        welcome.tap()
        revealStep(app.buttons["connect"], in: app)
        signIn(app)

        let chips = app.buttons.matching(identifier: "filter-chip")
        for left in [1, 0] {
            chips.firstMatch.tap()
            XCTAssertTrue(eventually(timeout: 5) { chips.count == left }, "A tap on a chip left its term")
        }
        // Only the piano album has WORK tags, so "has a work" keeps one of the three.
        pickTerm("Electronic", in: app)
        app.buttons["filter-or"].firstMatch.tap()
        pickTerm("Jazz", in: app)
        pickTerm("Classical > Piano", in: app)
        XCTAssertTrue(eventually(timeout: 5) { chips.count == 3 })
        app.buttons["filter-or"].firstMatch.tap()
        app.descendants(matching: .any)["filter-scopes"].firstMatch.buttons["Tags"].tap()
        pickTerm("has a work", in: app)
        let guide = app.links["How to Tag"].firstMatch
        XCTAssertTrue(guide.waitUntilExists(timeout: 10), "The loss has no link to the guide")
        guide.tap()
        let work = app.buttons["guide-work"]
        XCTAssertTrue(
            eventually(timeout: 10) { work.exists && work.value as? String == "1 of 3 albums" },
            "The guide shows no count after sign-in")
        XCTAssertFalse(app.tabBars["tab-row"].exists, "Onboarding shows the tab bar")
        snap(app, "00v-guide-after-sign-in")
        work.tap()
        let closed = app.descendants(matching: .any)["closed-album"].firstMatch
        XCTAssertTrue(closed.waitUntilExists(timeout: 10), "The list shows no album")
        snap(app, "00w-albums-to-tag")
        back(app, times: 2)
        XCTAssertTrue(app.buttons["filter-continue"].waitUntilExists(timeout: 10), "Back does not return to the filter")
    }

    /// The steps in the walk language.
    @MainActor
    func testOnboardingInTheAppLanguage() throws {
        let walk = try XCTUnwrap(LanguageScreens.walk, "No catalog to read the walk language from")
        let app = try launchFresh(arguments: LanguageScreens.language)
        let welcome = app.buttons["welcome-connect"]
        revealStep(welcome, in: app)
        XCTAssertEqual(welcome.label, walk.text("Connect to Your Server"))
        snap(app, "00g-welcome-language")
        let guide = walk.text("How to Tag")
        app.links[guide].firstMatch.tap()
        XCTAssertTrue(app.navigationBars[guide].waitUntilExists(timeout: 10), "Welcome opens no guide")
        XCTAssertTrue(waitUntilStill(row(app, "guide-work")))
        snap(app, "00x-guide-language")
        reveal(row(app, "full-guide"), in: app)
        snap(app, "00y-guide-language-bottom")
        back(app)
        XCTAssertTrue(waitUntilStill(welcome), "Back does not return to Welcome")
        welcome.tap()
        let connect = app.buttons["connect"]
        revealStep(connect, in: app)
        XCTAssertTrue(waitUntilStill(connect))
        XCTAssertEqual(connect.label, walk.text("Sign In"))
        snap(app, "00h-connect-language")
        signIn(app)
        XCTAssertEqual(app.buttons["filter-continue"].label, walk.text("Continue"))
        snap(app, "00i-filter-language")
        app.buttons["filter-continue"].tap()
        let library = app.buttons["first-composer-library"]
        revealStep(library, in: app)
        XCTAssertTrue(waitUntilStill(library))
        XCTAssertEqual(library.label, walk.text("Or go to Library"))
        snap(app, "00r-first-composer-language")
        library.tap()
        waitForLibrary(app, openComposers: false)

        app.terminate()
        _ = try launchThroughOnboarding(
            arguments: LanguageScreens.language
                + ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
    }

    @MainActor
    func testOnboardingInTheDarkRoom() throws {
        _ = try launchThroughOnboarding(arguments: ["-darkRoom"])
    }

    /// At the largest text size each step stays readable, and a scroll reaches its button.
    @MainActor
    func testOnboardingAtTheLargestText() throws {
        let app = try launchFresh(
            arguments: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        XCTAssertTrue(app.staticTexts["page-heading"].waitUntilExists(timeout: 10))
        snap(app, "00j-welcome-ax5")
        let welcome = reveal(app.buttons["welcome-connect"], in: app)
        snap(app, "00k-welcome-button-ax5")
        welcome.tap()
        XCTAssertTrue(waitUntilStill(app.textFields["server-url"]), "Welcome does not open Connect")
        snap(app, "00l-connect-ax5")
        reveal(app.buttons["connect"], in: app)
        snap(app, "00m-connect-button-ax5")
        signIn(app)
        XCTAssertTrue(waitUntilStill(app.buttons["filter-continue"]))
        snap(app, "00n-filter-ax5")
        reveal(app.buttons["filter-continue"], in: app)
        snap(app, "00o-filter-button-ax5")
        app.buttons["filter-continue"].tap()
        XCTAssertTrue(
            app.staticTexts["Start with a Composer"].firstMatch.waitUntilExists(timeout: 30),
            "Continue opens no first composer")
        snap(app, "00s-first-composer-ax5")
        let library = reveal(app.buttons["first-composer-library"], in: app)
        snap(app, "00t-first-composer-button-ax5")
        library.tap()
        XCTAssertTrue(app.tabBars["tab-row"].waitUntilExists(timeout: 30), "Go to Library opens no Library")
        waitForLibrary(app, openComposers: false)
    }

    /// Sign In with the login that the app holds already opens the Classical Filter page.
    @MainActor
    private func signInAgain(_ app: XCUIApplication) {
        app.buttons["connect"].tap()
        XCTAssertTrue(
            app.buttons["filter-continue"].waitUntilExists(timeout: 30), "Sign In opens no Classical Filter page")
    }
}

/// The texts of the catalog in one language, for the walk to check the screen against. The path comes from
/// `KLASSIK_CATALOG`, or from the place of this file in the repository: the simulator runs on the same machine.
struct WalkCatalog: @unchecked Sendable {
    let source: String
    let language: String
    private let strings: [String: [String: Any]]

    static func load(language requested: String?) -> WalkCatalog? {
        let env = ProcessInfo.processInfo.environment
        let fallback = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Klassik/Localizable.xcstrings").path
        let path = env["KLASSIK_CATALOG"].flatMap { $0.isEmpty ? nil : $0 } ?? fallback
        guard let data = FileManager.default.contents(atPath: path),
            let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let source = root["sourceLanguage"] as? String,
            let strings = root["strings"] as? [String: [String: Any]]
        else { return nil }
        var languages = Set<String>()
        for entry in strings.values {
            if let localizations = entry["localizations"] as? [String: Any] { languages.formUnion(localizations.keys) }
        }
        guard let language = requested ?? languages.subtracting([source]).sorted().first else { return nil }
        return WalkCatalog(source: source, language: language, strings: strings)
    }

    private static func value(_ localization: Any?) -> String? {
        ((localization as? [String: Any])?["stringUnit"] as? [String: Any])?["value"] as? String
    }

    private func localization(_ key: String) -> [String: Any]? {
        (strings[key]?["localizations"] as? [String: Any])?[language] as? [String: Any]
    }

    /// The text of a key in the walk language. A plural key gives the form named by `form`.
    func text(_ key: String, form: String? = nil) -> String {
        guard let form else { return Self.value(localization(key)) ?? key }
        let plural = (localization(key)?["variations"] as? [String: Any])?["plural"] as? [String: Any]
        return Self.value(plural?[form]) ?? key
    }

    /// The words of a text before its first argument, for a text that a screen completes.
    func lead(_ key: String) -> String {
        String(text(key).prefix { $0 != "%" })
    }

    /// The fixed words of a plural text, without its number.
    func words(_ key: String, form: String = "other") -> String {
        text(key, form: form).replacingOccurrences(of: "%lld", with: "").trimmingCharacters(in: .whitespaces)
    }

    /// Every text of the walk language as a pattern, with an argument matching anything, to tell a catalog text on
    /// the screen from a text that no catalog translates.
    func patterns() -> [NSRegularExpression] {
        var values: [String] = []
        for key in strings.keys {
            let found = localization(key)
            if let value = Self.value(found) { values.append(value) }
            let plural = (found?["variations"] as? [String: Any])?["plural"] as? [String: Any]
            if let plural {
                for form in plural.values {
                    if let value = Self.value(form) { values.append(value) }
                }
            }
        }
        let marker = "\u{1}"
        return values.compactMap { value in
            let marked = value.replacingOccurrences(
                of: "%(\\d+\\$)?(l|ll)?[@dsf]", with: marker, options: .regularExpression)
            let escaped = marked.components(separatedBy: marker).map { NSRegularExpression.escapedPattern(for: $0) }
            return try? NSRegularExpression(
                pattern: "^" + escaped.joined(separator: ".+") + "$", options: [.dotMatchesLineSeparators])
        }
    }
}

/// The app in the walk language on four screens: Settings, the Library and Search, a work page and the player.
/// The language comes from `KLASSIK_WALK_LANGUAGE` (a catalog language, such as `de`), or is the first language of
/// the catalog that is not the source. The rest of the walk stays in the source language. The last test
/// doubles every text, as a pseudo-language does, to find text that a screen cuts off or lets leave its edge.
final class LanguageScreens: ScreensTestCase {
    static let walk: WalkCatalog? = WalkCatalog.load(
        language: ProcessInfo.processInfo.environment["KLASSIK_WALK_LANGUAGE"].flatMap { $0.isEmpty ? nil : $0 })

    /// The launch arguments that set the app language, as the iOS Settings app does for one app.
    static var language: [String] {
        let code = walk?.language ?? ""
        return ["-AppleLanguages", "(\(code))", "-AppleLocale", code]
    }
    /// The language with every text twice as long. Long words and accents meet every screen.
    static var doubled: [String] { language + ["-NSDoubleLocalizedStrings", "YES"] }

    /// The text sizes that the check tries, in points, from the smallest of the app to a large title.
    static let fontSizes = stride(from: CGFloat(11), through: 34, by: 0.5)
    /// The width that a font of another face may need more than the system font, as a factor.
    static let widthSlack: CGFloat = 1.1

    /// The font that draws a text. A time or a number has monospaced digits, which are wider than the proportional
    /// digits; the other texts use the system font.
    static func face(_ text: String, size: CGFloat) -> UIFont {
        text.contains(where: \.isLetter)
            ? UIFont.systemFont(ofSize: size) : UIFont.monospacedDigitSystemFont(ofSize: size, weight: .regular)
    }

    /// The lines that a text needs in a width at a font size.
    static func lines(_ text: String, width: CGFloat, size: CGFloat) -> Int {
        let font = face(text, size: size)
        let box = (text as NSString).boundingRect(
            with: CGSize(width: width, height: .greatestFiniteMagnitude), options: .usesLineFragmentOrigin,
            attributes: [.font: font], context: nil)
        return Int((box.height / font.lineHeight).rounded())
    }

    /// The words that VoiceOver says before the drawn title of the playing movement, in the walk language, in the
    /// source language and doubled. They are in the label but not on the screen. They come from the catalog.
    static var spokenPrefixes: [String] {
        guard let walk else { return [] }
        let spoken = "Now playing, %@"
        let own = walk.lead(spoken)
        let source = String(spoken.prefix { $0 != "%" })
        return ["\(own)@ \(own)", own, source]
    }

    /// The label without a spoken prefix: the text that the screen draws. A movement number is spoken with the name
    /// but drawn in a column of its own.
    static func drawn(_ label: String) -> String {
        let prefix = spokenPrefixes.first { !$0.isEmpty && label.hasPrefix($0) } ?? ""
        return String(label.dropFirst(prefix.count)).replacing(#/^(?:[IVXL]+|[0-9]+)\. /#, with: "")
    }

    /// True when the text ends in an ellipsis, or needs more lines than its frame shows. The label of a cut text
    /// stays complete, so the check measures it: the frame height gives the lines n and the font size together
    /// (n lines of a size fill the height within 2 pt), and the text must fit n lines of that size in the frame
    /// width. A frame that no size explains is not judged.
    static func isCut(label: String, frame: CGRect) -> Bool {
        if label.hasSuffix("…") || label.hasSuffix("...") { return true }
        guard label.count > 3, frame.width > 0, frame.height > 0 else { return false }
        var explained = false
        for size in fontSizes {
            let line = face(label, size: size).lineHeight
            let shown = Int((frame.height / line).rounded())
            guard shown >= 1, abs(CGFloat(shown) * line - frame.height) <= 2 else { continue }
            explained = true
            if lines(label, width: frame.width * widthSlack, size: size) <= shown { return false }
        }
        return explained
    }

    /// True when a text leaves the screen sideways. A horizontal strip of cards shows part of its next card on
    /// purpose, and a scroll brings it in. A text in the height of a strip only has to be narrower than the screen.
    static func leaves(_ frame: CGRect, screen: CGRect, strips: [CGRect], slack: CGFloat) -> Bool {
        if strips.contains(where: { $0.minY <= frame.midY && frame.midY <= $0.maxY }) {
            return frame.width > screen.width
        }
        return frame.minX < screen.minX - slack || frame.maxX > screen.maxX + slack
    }

    /// The frames of the horizontal strips of the Library tab.
    @MainActor
    func stripFrames(_ app: XCUIApplication) -> [CGRect] {
        app.scrollViews.containing(.any, identifier: "library-card").allElementsBoundByIndex.map(\.frame)
    }

    /// No text leaves the screen sideways outside a strip, and none is cut off. A wrapped text stays inside; a text
    /// that does not wrap would leave or be cut.
    @MainActor
    func expectInside(_ app: XCUIApplication, _ screen: String) {
        // The timeline moves the page sideways by half its width while music plays.
        let slack = Measure.timeline
        let width = app.frame
        let strips = stripFrames(app)
        for text in app.staticTexts.allElementsBoundByIndex.prefix(120) where text.exists {
            // One snapshot gives the label and the frame of the same element. A playing time changes every second,
            // and a second query by index can answer for another element.
            guard let snapshot = try? text.snapshot() else { continue }
            let (label, frame) = (snapshot.label, snapshot.frame)
            guard !frame.isEmpty, frame.minX.isFinite, frame.maxX.isFinite else { continue }
            // Scroll containers expose text wholly outside the screen. Partly clipped text must still pass every check.
            guard
                frame.maxX > width.minX, frame.minX < width.maxX,
                frame.maxY > width.minY, frame.minY < width.maxY
            else { continue }
            let name = "\(screen): \"\(label)\""
            XCTAssertFalse(
                Self.leaves(frame, screen: width, strips: strips, slack: slack),
                "\(name) leaves the screen sideways, frame \(frame)")
            XCTAssertFalse(
                Self.isCut(label: Self.drawn(label), frame: frame), "\(name) is cut off, frame \(frame)")
        }
    }

    /// A section heading by its text.
    @MainActor
    func heading(_ app: XCUIApplication, _ text: String) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", text)).firstMatch
    }

    /// The catalog of the walk. A walk without one cannot say what the screen must show, so it fails.
    func catalog() throws -> WalkCatalog {
        try XCTUnwrap(Self.walk, "No catalog to read the walk language from")
    }

    /// Settings, the title, the headings, the tabs and every footer in the walk language. The language picker is
    /// the iOS Settings app, so Settings holds none, and says where to change the language.
    @MainActor
    func testSettingsFollowTheAppLanguage() throws {
        let walk = try catalog()
        let app = try launchAndConnect(openComposers: false, arguments: Self.language)
        XCTAssertEqual(tab(app, "Library").label, walk.text("Library"))
        XCTAssertTrue(app.buttons["library-settings"].waitUntilExists(timeout: 10))
        app.buttons["library-settings"].tap()
        XCTAssertTrue(
            app.navigationBars[walk.text("Settings")].waitUntilExists(timeout: 10), "The title stays in the source")
        XCTAssertFalse(app.buttons["app-language"].exists, "Settings holds a language picker of its own")
        XCTAssertTrue(heading(app, walk.text("Playback")).waitUntilExists(timeout: 5), "A heading stays in the source")
        snap(app, "20-settings-language")
        let patterns = walk.patterns()
        for _ in 0..<5 {
            expectInside(app, "Settings")
            expectTranslated(app, patterns, "Settings")
            app.swipeUp()
        }
    }

    /// Every long text on screen, such as a footer, is a text of the walk language that the catalog holds.
    @MainActor
    func expectTranslated(_ app: XCUIApplication, _ patterns: [NSRegularExpression], _ screen: String) {
        for text in app.staticTexts.allElementsBoundByIndex.prefix(120) where text.exists {
            let label = text.label
            guard label.count > 40 else { continue }
            let range = NSRange(label.startIndex..., in: label)
            let known = patterns.contains { $0.firstMatch(in: label, range: range) != nil }
            XCTAssertTrue(known, "\(screen): \"\(label)\" is no text of the language")
        }
    }

    /// Library, Search, a work page and the player in the walk language.
    @MainActor
    func testScreensInTheAppLanguage() throws {
        let walk = try catalog()
        let source = walk.source
        let app = try launchAndConnect(openComposers: false, arguments: Self.language)
        XCTAssertEqual(tab(app, "Library").label, walk.text("Library"))
        let composers = app.buttons["library-composers"]
        XCTAssertEqual(composers.label, walk.text("Composers"))
        let quantity = walk.text("%lld works", form: "one").replacingOccurrences(of: "%lld", with: "1")
        XCTAssertTrue(app.staticTexts[quantity].firstMatch.waitUntilExists(timeout: 5), "The work count is unresolved")
        snap(app, "21a-library-language")
        XCTAssertFalse(stripFrames(app).isEmpty, "The Library shows no strip to exempt from the edge check")
        expectInside(app, "Library")

        openTab(app, "Search")
        let field = app.textFields["search-field"]
        XCTAssertTrue(field.waitUntilExists(timeout: 10))
        XCTAssertEqual(field.placeholderValue, walk.text("Work or name"))
        let hint = walk.text("Type a work, a catalogue number such as Op. 67 or K. 626, or a name.")
        XCTAssertEqual(app.staticTexts["search-hint"].label, hint)
        field.tap()
        field.typeText("chopin")
        XCTAssertTrue(app.buttons.matching(identifier: "search-work").firstMatch.waitUntilExists(timeout: 10))
        XCTAssertTrue(
            heading(app, walk.text("Works") + " (").waitUntilExists(timeout: 5),
            "The result heading stays in \(source)")
        snap(app, "21b-search-language")
        expectInside(app, "Search")
        field.typeText("\n")
        _ = app.keyboards.firstMatch.waitUntilGone(timeout: 5)

        openTab(app, "Library")
        openComposerList(app)
        XCTAssertTrue(composer(app, "Felix Mendelssohn").waitUntilExists(timeout: 30))
        composer(app, "Felix Mendelssohn").tap()
        XCTAssertTrue(app.buttons[walk.text("About")].waitUntilExists(timeout: 10), "The About tab stays in \(source)")
        let work = app.buttons.matching(identifier: "work").firstMatch
        XCTAssertTrue(work.waitUntilExists(timeout: 10))
        work.tap()
        let play = app.buttons["play-work"]
        XCTAssertTrue(play.waitUntilExists(timeout: 10))
        XCTAssertEqual(play.label, walk.text("Play top recording"))
        XCTAssertTrue(
            heading(app, walk.text("Recordings")).waitUntilExists(timeout: 5),
            "The Recordings heading stays in \(source)")
        snap(app, "21c-work-language")
        expectInside(app, "Work")

        let recording = app.buttons.matching(identifier: "recording").firstMatch
        XCTAssertTrue(recording.waitUntilExists(timeout: 10))
        recording.tap()
        XCTAssertTrue(app.buttons["play-recording"].waitUntilExists(timeout: 10))
        XCTAssertEqual(app.buttons["play-recording"].label, walk.text("Play"))
        startPlaying(app)
        let pill = app.buttons["mini-player-pause"]
        XCTAssertTrue(pill.waitUntilExists(timeout: 10))
        pill.tap()
        let resume = walk.text("Resume")
        XCTAssertTrue(eventually(timeout: 10) { pill.label == resume }, "The mini player reads \(pill.label)")
        openPlayer(app)
        let next = app.buttons[walk.text("Next")].firstMatch
        XCTAssertTrue(next.waitUntilExists(timeout: 10), "The player controls stay in \(source)")
        // The facts line of the recording is built in code, not in a view: it must follow the language too.
        let lead = walk.lead("Recorded in %@ on %@.")
        let facts = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", lead)).firstMatch
        XCTAssertTrue(facts.waitUntilExists(timeout: 5), "The facts line is missing or in \(source)")
        let sourceLead = String("Recorded in %@ on %@.".prefix { $0 != "%" })
        if sourceLead != lead {
            let found = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", sourceLead)).firstMatch
            XCTAssertFalse(found.exists, "\(sourceLead) stays in \(source)")
        }
        snap(app, "21d-player-language")
        expectInside(app, "Player")
    }

    /// The walk language at twice its length on the same screens. Nothing may leave the screen sideways.
    /// iOS draws a plural text as raw format markers in this mode, so testScreensInTheAppLanguage checks the counts.
    @MainActor
    func testDoubledLanguageStaysInside() throws {
        let walk = try catalog()
        let app = try launchAndConnect(openComposers: false, arguments: Self.doubled)
        let composers = walk.text("Composers")
        XCTAssertEqual(app.buttons["library-composers"].label, "\(composers) \(composers)", "The texts are not doubled")
        let card = app.buttons.matching(identifier: "library-card").firstMatch
        XCTAssertTrue(card.waitUntilExists(timeout: 5), "The Library shows no card")
        expectInside(app, "Library, doubled")
        snap(app, "22a-library-doubled")
        app.buttons["library-settings"].tap()
        XCTAssertTrue(app.staticTexts["page-heading"].waitUntilExists(timeout: 10))
        for _ in 0..<3 {
            expectInside(app, "Settings, doubled")
            app.swipeUp()
        }
        snap(app, "22b-settings-doubled")
        back(app)
        openTab(app, "Search")
        XCTAssertTrue(app.staticTexts["search-hint"].waitUntilExists(timeout: 10))
        expectInside(app, "Search, doubled")
        snap(app, "22c-search-doubled")
        openTab(app, "Library")
        openComposerList(app)
        XCTAssertTrue(composer(app, "Felix Mendelssohn").waitUntilExists(timeout: 30))
        composer(app, "Felix Mendelssohn").tap()
        let work = app.buttons.matching(identifier: "work").firstMatch
        XCTAssertTrue(work.waitUntilExists(timeout: 10))
        work.tap()
        XCTAssertTrue(app.buttons["play-work"].waitUntilExists(timeout: 10))
        expectInside(app, "Work, doubled")
        snap(app, "22d-work-doubled")
        let recording = app.buttons.matching(identifier: "recording").firstMatch
        XCTAssertTrue(recording.waitUntilExists(timeout: 10))
        recording.tap()
        XCTAssertTrue(app.buttons["play-recording"].waitUntilExists(timeout: 10))
        startPlaying(app)
        XCTAssertTrue(app.buttons["mini-player-pause"].waitUntilExists(timeout: 10))
        openPlayer(app)
        expectInside(app, "Player, doubled")
        snap(app, "22e-player-doubled")
    }

    /// The next card of a strip may peek past the screen edge. Every other text must stay on the screen.
    func testStripTextMayPeekPastTheEdge() {
        let screen = CGRect(x: 0, y: 0, width: 402, height: 874)
        let strips = [CGRect(x: 0, y: 740, width: 402, height: 200)]
        let peeking = CGRect(x: 392, y: 862, width: 107, height: 40)
        XCTAssertFalse(Self.leaves(peeking, screen: screen, strips: strips, slack: 8))
        XCTAssertTrue(Self.leaves(peeking, screen: screen, strips: [], slack: 8))
        let above = peeking.offsetBy(dx: 0, dy: -600)
        XCTAssertTrue(Self.leaves(above, screen: screen, strips: strips, slack: 8), "A text outside the strip left")
        let unwrapped = CGRect(x: 16, y: 862, width: 500, height: 20)
        XCTAssertTrue(Self.leaves(unwrapped, screen: screen, strips: strips, slack: 8), "A text wider than the screen")
    }

    /// The test for a cut text finds what it must: an ellipsis, a two-line text in one line, a text in a frame
    /// too small, and nothing that fits.
    func testCutTextIsFound() {
        let text = "Resume playback and keep the whole queue of movements"
        let font = UIFont.systemFont(ofSize: 17)
        let one = (text as NSString).size(withAttributes: [.font: font]).width
        let width = (one * 0.6).rounded()
        let twoLines = CGRect(x: 0, y: 0, width: width, height: font.lineHeight * 2)
        let oneLine = CGRect(x: 0, y: 0, width: width, height: font.lineHeight)
        XCTAssertEqual(Self.lines(text, width: width, size: 17), 2)
        XCTAssertFalse(Self.isCut(label: text, frame: twoLines))
        XCTAssertTrue(Self.isCut(label: text, frame: oneLine), "A two-line text in one line is not found")
        XCTAssertFalse(Self.isCut(label: text, frame: CGRect(x: 0, y: 0, width: one + 2, height: font.lineHeight)))
        // The spoken words of the playing title are not on the screen: the title fits its frame.
        if let prefix = Self.spokenPrefixes.first {
            XCTAssertEqual(Self.drawn("\(prefix)Allegro molto appassionato"), "Allegro molto appassionato")
            XCTAssertEqual(Self.drawn("\(prefix)I. Allegro molto appassionato"), "Allegro molto appassionato")
            XCTAssertFalse(
                Self.isCut(
                    label: Self.drawn("\(prefix)Allegro molto appassionato"),
                    frame: CGRect(x: 16, y: 672, width: 217, height: 20.3)))
        }
        // The remaining time of the player is one line of 32 pt; a frame too narrow for its digits cuts it.
        XCTAssertFalse(Self.isCut(label: "−1:50", frame: CGRect(x: 0, y: 0, width: 32, height: 14.33)))
        XCTAssertTrue(Self.isCut(label: "−1:50", frame: CGRect(x: 0, y: 0, width: 12, height: 14.33)))
        XCTAssertFalse(Self.isCut(label: "Settings", frame: CGRect(x: 0, y: 0, width: 300, height: 24)))
        XCTAssertTrue(Self.isCut(label: "Ser…", frame: CGRect(x: 0, y: 0, width: 300, height: 24)))
        XCTAssertTrue(
            Self.isCut(
                label: String(repeating: "Playback ", count: 20), frame: CGRect(x: 0, y: 0, width: 300, height: 24)))
    }
}
