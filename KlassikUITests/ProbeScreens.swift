import UIKit
import XCTest

/// A probe that never ships: Back and Forward of each `BarProbe` candidate while pages change. It reports and checks
/// nothing. The app runs its animations at a quarter of their speed, so that more pictures fall into each change.
final class ProbeScreens: ScreensTestCase {
    @MainActor func testIds() throws { try walk("ids") }
    @MainActor func testPair() throws { try walk("pair") }
    @MainActor func testTags() throws { try walk("tags") }
    @MainActor func testToday() throws { try walk("today") }

    @MainActor
    private func walk(_ candidate: String) throws {
        for look in ["light", "dark"] {
            let arguments = ["-barProbe", candidate] + (look == "dark" ? ["-darkRoom"] : [])
            let app = try launchAndConnect(openComposers: false, arguments: arguments)
            var table = [
                "| \(candidate), \(look) | from, to | pictures, in change | change s "
                    + "| Back width, rest | Back sharp, rest | Back faint "
                    + "| Forward width, rest | Forward sharp, rest | Forward faint |",
                "|---|---|---|---|---|---|---|---|---|---|",
            ]
            let problem = steps(app, "\(candidate)-\(look)", &table)
            if let problem { table.append("| STOPPED: \(problem) |") }
            for line in table { print("Probe: \(line)") }
            let attachment = XCTAttachment(string: table.joined(separator: "\n"))
            attachment.name = "probe-\(candidate)-\(look)"
            attachment.lifetime = .keepAlways
            add(attachment)
            app.terminate()
        }
    }

    /// Goes through the pages and adds a row for each change. It returns the reason when it cannot go on.
    @MainActor
    private func steps(_ app: XCUIApplication, _ name: String, _ table: inout [String]) -> String? {
        let composers = app.buttons["library-composers"]
        // This composer has no picture, so the ground below the bar is plain on every page.
        let chopin = composer(app, "Frédéric Chopin")
        let work = app.buttons.matching(identifier: "work").firstMatch
        let forward = app.buttons["page-forward"].firstMatch

        // The Library from another tab has an arrow of the app, so its first page has both buttons.
        openTab(app, "Chronology")
        openTab(app, "Library")
        guard open(composers, in: app, until: chopin) else { return "no Composers" }
        guard let back = backButton(app), waitUntilStill(back) else { return "no Back on Composers" }
        let backCentre = CGPoint(x: back.frame.midX, y: back.frame.midY)
        back.tap()
        guard forward.waitUntilExists(timeout: 10), waitUntilStill(forward) else { return "no Forward on the Library" }
        let forwardCentre = CGPoint(x: forward.frame.midX, y: forward.frame.midY)

        func record(_ step: String, _ action: () -> Void) {
            let from = app.navigationBars.firstMatch.identifier
            let row = look(app, "probe-\(name)-\(step)", backCentre, forwardCentre, action)
            let to = app.navigationBars.firstMatch.identifier
            table.append("| \(step) | \(from), \(to)\(from == to ? " NO CHANGE" : "") | \(row) |")
            let items = app.descendants(matching: .any)["bar-probe"].firstMatch
            print("Probe items \(name)-\(step):\n\(items.exists ? items.value as? String ?? "" : "no spy")")
        }
        func tapBack() { backButton(app)?.tap() }
        func tapForward() { if forward.exists { forward.tap() } }
        /// The listener swipes once. When the app does not go back, Back leads on, so that the next step has its page.
        func swipe(_ step: String) {
            let before = app.navigationBars.firstMatch.identifier
            record(step) { swipeFromLeftEdge(app) }
            if app.navigationBars.firstMatch.identifier == before {
                tapBack()
                RunLoop.main.run(until: Date().addingTimeInterval(4))
            }
        }

        guard open(composers, in: app, until: chopin) else { return "no Composers again" }
        record("tap-to-root-forward-comes") { tapBack() }
        guard open(composers, in: app, until: chopin), open(chopin, in: app, until: work),
            open(work, in: app, until: app.buttons["work-composer"])
        else { return "no work page" }
        record("tap-forward-comes") { tapBack() }
        record("tap-forward-stays") { tapBack() }
        record("tap-to-root-forward-stays") { tapBack() }
        record("open-from-root-forward-stays") { tapForward() }
        record("open-forward-stays") { tapForward() }
        record("open-forward-goes") { tapForward() }
        swipe("swipe-forward-comes")
        swipe("swipe-forward-stays")
        swipe("swipe-to-root-forward-stays")
        return nil
    }

    @MainActor
    private func open(_ row: XCUIElement, in app: XCUIApplication, until next: XCUIElement) -> Bool {
        guard reveal(row, in: app).exists else { return false }
        row.tap()
        return next.waitUntilExists(timeout: 15) && waitUntilStill(next)
    }

    /// Back of the system, of the candidate `pair`, or of a first page.
    @MainActor
    private func backButton(_ app: XCUIApplication) -> XCUIElement? {
        let names = ["BackButton", "probe-back", "place-back"]
        let isBack = NSPredicate(format: "identifier IN %@", argumentArray: [names])
        let button = app.navigationBars.buttons.matching(isBack).firstMatch
        return button.waitUntilExists(timeout: 10) ? button : nil
    }

    /// The timer reads and writes these pictures on the main actor.
    private final class Pictures: @unchecked Sendable {
        var taken: [(time: Date, screen: XCUIScreenshot)] = []
    }

    /// Takes pictures from just before the action until the bar rests, and measures both buttons in each one.
    /// It keeps the picture with the least sharp button.
    @MainActor
    private func look(
        _ app: XCUIApplication, _ name: String, _ back: CGPoint, _ forward: CGPoint, _ action: () -> Void
    ) -> String {
        let width = app.frame.width
        let pictures = Pictures()
        let timer = Timer(timeInterval: 0.03, repeats: true) { _ in
            MainActor.assumeIsolated {
                if pictures.taken.count < 120 { pictures.taken.append((Date(), XCUIScreen.main.screenshot())) }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        action()
        RunLoop.main.run(until: Date().addingTimeInterval(4))
        timer.invalidate()
        // A late animation must not become the measure, so the last picture waits some more.
        RunLoop.main.run(until: Date().addingTimeInterval(1.5))
        guard let rest = ScreenPixels(XCUIScreen.main.screenshot(), width: width) else { return "no picture at rest" }

        var backs = Series(rest: rest.barButton(at: back))
        var forwards = Series(rest: rest.barButton(at: forward))
        var changes: [Date] = []
        var worst: (screen: XCUIScreenshot, sharpness: Double)?
        for picture in pictures.taken {
            guard let pixels = ScreenPixels(picture.screen, width: width) else { continue }
            let (backNow, forwardNow) = (pixels.barButton(at: back), pixels.barButton(at: forward))
            let backMoves = backs.add(backNow)
            let forwardMoves = forwards.add(forwardNow)
            if backMoves || forwardMoves { changes.append(picture.time) }
            let sharpness = min(backNow.sharpness ?? 1, forwardNow.sharpness ?? 1)
            if sharpness < worst?.sharpness ?? .infinity { worst = (picture.screen, sharpness) }
        }
        if let worst {
            let attachment = XCTAttachment(screenshot: worst.screen)
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        let change = changes.first.flatMap { first in changes.last.map { $0.timeIntervalSince(first) } } ?? 0
        return "\(pictures.taken.count), \(changes.count) | \(String(format: "%.1f", change)) | \(backs) | \(forwards)"
    }

    /// One button in the pictures of a page change.
    private struct Series: CustomStringConvertible {
        let rest: BarButton
        private var sharpness: [Double] = []
        private var widths: [CGFloat] = []
        /// The pictures in which the arrow is hardly there, so that its sharpness says nothing.
        private var faint = 0

        init(rest: BarButton) { self.rest = rest }

        /// Returns true when the button does not look as at rest.
        mutating func add(_ button: BarButton) -> Bool {
            if let width = button.width { widths.append(width) }
            var moves = abs((button.width ?? 0) - (rest.width ?? 0)) > 1
            if let sharp = button.sharpness {
                sharpness.append(sharp)
                moves = moves || sharp < (rest.sharpness ?? 0) - 0.1
            } else {
                faint += 1
                moves = moves || rest.sharpness != nil
            }
            return moves
        }

        var description: String {
            func text(_ value: Double?) -> String { value.map { String(format: "%.2f", $0) } ?? "none" }
            func points(_ value: CGFloat?) -> String { value.map { String(format: "%.1f", Double($0)) } ?? "none" }
            return "\(points(widths.min())) to \(points(widths.max())), \(points(rest.width)) "
                + "| \(text(sharpness.min())), \(text(rest.sharpness)) | \(faint)"
        }
    }
}

/// A button of the navigation bar in one picture.
private struct BarButton {
    /// The step of the sharpest edge of the arrow as a share of its contrast, so that a pressed, grey arrow stays
    /// sharp. Nil when the arrow is hardly there.
    let sharpness: Double?
    /// The width of the glass in points. Nil when the glass has no clear edge on both sides.
    let width: CGFloat?
}

extension ScreensTestCase.ScreenPixels {
    /// The button around its centre at rest, over a plain ground.
    fileprivate func barButton(at centre: CGPoint) -> BarButton {
        // The arrow is at most 19 points high. The next button starts 34 points from the centre.
        let xs = pixels((centre.x - 12)...(centre.x + 12)).clamped(to: 0..<(width - 1))
        let ys = pixels((centre.y - 12)...(centre.y + 12)).clamped(to: 0..<(height - 1))
        var (edge, darkest, lightest) = (0, Int.max, 0)
        for y in ys {
            for x in xs {
                let here = sum(x, y)
                edge = max(edge, abs(sum(x + 1, y) - here), abs(sum(x, y + 1) - here))
                darkest = min(darkest, here)
                lightest = max(lightest, here)
            }
        }
        // At rest the contrast is above 700 of 765, and above 450 for a pressed arrow.
        let contrast = lightest - darkest
        let sharpness = contrast > 90 ? Double(edge) / Double(contrast) : nil

        let rows = pixels((centre.y - 2)...(centre.y + 2)).clamped(to: 0..<height)
        func rim(_ range: ClosedRange<CGFloat>) -> (x: Int, step: Int) {
            var best = (x: 0, step: 0)
            for x in pixels(range).clamped(to: 1..<(width - 1)) {
                let step = abs(rows.reduce(0) { $0 + sum(x + 1, $1) - sum(x - 1, $1) }) / max(1, rows.count)
                if step > best.step { best = (x, step) }
            }
            return best
        }
        let left = rim((centre.x - 34)...(centre.x - 12))
        let right = rim((centre.x + 12)...(centre.x + 33))
        guard min(left.step, right.step) > 60, min(left.step, right.step) * 2 > max(left.step, right.step) else {
            return BarButton(sharpness: sharpness, width: nil)
        }
        return BarButton(sharpness: sharpness, width: CGFloat(right.x - left.x) / scale)
    }
}
