import UIKit
import XCTest

/// The simulator records the gestures at normal speed. The walk reports missing pages and measures no limits.
final class ProbeScreens: ScreensTestCase {
    @MainActor func testBaselineToday() throws { try walk("today") }
    @MainActor func testIds() throws { try walk("ids") }
    @MainActor func testDimmedForward() throws { try walk("always") }
    @MainActor func testTrailing() throws { try walk("trailing") }
    @MainActor func testRootMatch() throws { try walk("rootMatch") }

    @MainActor
    func testControl() throws {
        for look in ["light", "dark"] {
            let app = try launchFresh(arguments: ["-barProbe", "control"] + (look == "dark" ? ["-darkRoom"] : []))
            let first = app.descendants(matching: .any)["control-first"].firstMatch
            let second = app.descendants(matching: .any)["control-second"].firstMatch
            for repetition in 1...3 {
                let name = "control-\(look)-\(repetition)"
                guard first.waitUntilExists(timeout: 10) else {
                    print("Probe STOPPED \(name): no root")
                    break
                }
                record(app, "\(name)-root-push") { tap(first, in: app) }
                guard second.waitUntilExists(timeout: 10) else {
                    print("Probe STOPPED \(name): no first page")
                    break
                }
                record(app, "\(name)-push") { tap(second, in: app) }
                record(app, "\(name)-pop") { tapBack(app) }
                record(app, "\(name)-root-pop") { tapBack(app) }
            }
            app.terminate()
        }
    }

    @MainActor
    private func walk(_ candidate: String) throws {
        for look in ["light", "dark"] {
            let arguments = ["-barProbe", candidate, "-walkSignIn"] + (look == "dark" ? ["-darkRoom"] : [])
            let app = try launchFresh(arguments: arguments)
            let composers = app.buttons["library-composers"]
            let pick = app.descendants(matching: .any)["library-pick-text"].firstMatch
            guard eventually(timeout: 90, { composers.exists || pick.exists }) else {
                print("Probe STOPPED \(candidate)-\(look): no Library")
                app.terminate()
                continue
            }
            for repetition in 1...3 {
                let name = "\(candidate)-\(look)-\(repetition)"
                guard switchTab(app, "Chronology"), switchTab(app, "Library") else {
                    print("Probe STOPPED \(name): no tabs")
                    break
                }
                if let problem = steps(app, name) {
                    print("Probe STOPPED \(name): \(problem)")
                    _ = switchTab(app, "Library")
                }
            }
            app.terminate()
        }
    }

    @MainActor
    private func steps(_ app: XCUIApplication, _ name: String) -> String? {
        let composers = app.buttons["library-composers"]
        let chopin = composer(app, "Frédéric Chopin")
        let work = app.buttons.matching(identifier: "work").firstMatch
        let forward = app.buttons["page-forward"].firstMatch

        func open(_ row: XCUIElement, until next: XCUIElement) -> Bool {
            guard reveal(row, in: app).exists else { return false }
            tap(row, in: app)
            return next.waitUntilExists(timeout: 10) && waitUntilStill(next, timeout: 5)
        }

        func back(_ step: String) -> Bool {
            record(app, "\(name)-\(step)") { tapBack(app) }
        }

        func advance(_ step: String) -> Bool {
            record(app, "\(name)-\(step)") { tap(forward, in: app) }
        }

        func swipe(_ step: String) -> Bool {
            if record(app, "\(name)-\(step)", action: { swipeFromLeftEdge(app) }) { return true }
            tapBack(app)
            RunLoop.main.run(until: Date().addingTimeInterval(2))
            return true
        }

        guard open(composers, until: chopin) else { return "no Composers" }
        guard back("tap-to-root-forward-comes"),
            open(composers, until: chopin), open(chopin, until: work),
            open(work, until: app.buttons["work-composer"])
        else { return "no work page" }

        guard back("tap-forward-comes"), back("tap-forward-stays"), back("tap-to-root-forward-stays"),
            advance("open-from-root-forward-stays"), advance("open-forward-stays"), advance("open-forward-goes"),
            swipe("swipe-forward-comes"), swipe("swipe-forward-stays"), swipe("swipe-to-root-forward-stays")
        else { return "no page change" }
        return nil
    }

    @MainActor
    private func switchTab(_ app: XCUIApplication, _ name: String) -> Bool {
        let button = tab(app, name)
        guard button.waitUntilExists(timeout: 10) else { return false }
        tap(button, in: app)
        return true
    }

    @MainActor
    private func backButton(_ app: XCUIApplication) -> XCUIElement {
        let names = ["BackButton", "back", "place-back", "no-back"]
        let isBack = NSPredicate(format: "identifier IN %@", argumentArray: [names])
        return app.navigationBars.buttons.matching(isBack).firstMatch
    }

    @MainActor
    private func tapBack(_ app: XCUIApplication) {
        tap(backButton(app), in: app)
    }

    /// A missing control makes a row incomplete. It must not cause an XCTest hit-test failure.
    @MainActor
    private func tap(_ element: XCUIElement, in app: XCUIApplication) {
        guard element.exists, element.isEnabled else { return }
        let frame = element.frame
        guard !frame.isEmpty, app.frame.contains(frame) else { return }
        app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: frame.midX - app.frame.minX, dy: frame.midY - app.frame.minY)).tap()
    }

    @MainActor
    private func centre(_ element: XCUIElement) -> String {
        guard element.exists else { return "none" }
        let frame = element.frame
        guard !frame.isEmpty, frame.midX.isFinite, frame.midY.isFinite else { return "none" }
        return "\(frame.midX),\(frame.midY)"
    }

    /// Time marks use the simulator's wall clock, shared with the host recording.
    /// Two quiet intervals bracket the action, so the reader has a reference on each page.
    @discardableResult
    @MainActor
    private func record(_ app: XCUIApplication, _ name: String, action: () -> Void) -> Bool {
        let bar = app.navigationBars.firstMatch
        let from = bar.exists ? bar.identifier : ""
        let forward = app.buttons["page-forward"].firstMatch
        let before = [centre(backButton(app)), centre(forward)]
        let width = app.frame.width
        let begin = Date().timeIntervalSince1970
        RunLoop.main.run(until: Date().addingTimeInterval(0.9))
        let gesture = Date().timeIntervalSince1970
        action()
        RunLoop.main.run(until: Date().addingTimeInterval(1.5))
        let to = bar.exists ? bar.identifier : ""
        let changed = !from.isEmpty && !to.isEmpty && from != to
        let after = [centre(backButton(app)), centre(forward)]
        let settled = Date().timeIntervalSince1970
        RunLoop.main.run(until: Date().addingTimeInterval(0.9))
        let end = Date().timeIntervalSince1970
        print("Probe video \(name) \(begin) \(gesture) \(settled) \(end) \(width) "
            + "\(before.joined(separator: " ")) \(after.joined(separator: " ")) \(changed ? "OK" : "NOCHANGE")")
        print("Probe route \(name): \(from) -> \(to)")
        let items = app.descendants(matching: .any)["bar-probe"].firstMatch
        if items.exists { print("Probe items \(name):\n\(items.value as? String ?? "")") }
        return changed
    }
}
