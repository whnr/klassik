// swift-format-ignore-file
import Darwin
import Foundation
import MachO
import ObjectiveC
import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass

/// Throwaway probe of sz-1ytd. It writes what the system pop recognizer and every other recognizer of an edge touch
/// do. `-swipeLog <path>` starts it. Lines stay in memory until the touch is over, so the log does not slow a drag.
@MainActor
final class SwipeProbe: NSObject {
    static let shared: SwipeProbe? = {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: "-swipeLog"), arguments.indices.contains(index + 1) else { return nil }
        let probe = SwipeProbe(path: arguments[index + 1])
        probe.install()
        return probe
    }()
    /// `-swipeHold <ms>` keeps the main thread from work from 110 ms after touch down until that many ms after it.
    private static let hold: Double? = {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: "-swipeHold"), arguments.indices.contains(index + 1) else { return nil }
        return Double(arguments[index + 1])
    }()
    private static let writer = DispatchQueue(label: "swipe-probe", qos: .utility)

    private struct Entry: Sendable {
        let time: Double
        let text: String
        let stack: [UInt]
    }

    /// What one edge swipe did. The times are those of `CACurrentMediaTime`.
    private struct Swipe {
        var down = 0.0
        var x = 0.0
        var firstMove: Double?
        var firstLate = 0.0
        var worstLate = 0.0
        var stateBegan: (time: Double, x: Double)?
        var actionBegan: (time: Double, x: Double)?
        var lift = 0.0
        var liftMotion = ""
        var decision = "no pop"
        var judge = "judge not called"
        var values = ""
        var busy: [(start: Double, end: Double, cpu: Double)] = []
        var marks: [String: Int] = [:]
    }

    private struct Report: Sendable {
        let head: String
        let down: Double
        /// The pop reported its start here. Work before it can move the start point of the pop.
        let start: Double
        let samples: [MainWatch.Sample]
    }

    private let path: String
    private var entries: [Entry] = []
    private var flushing = false
    private var number = 0
    private weak var edgeTouch: UITouch?
    private var active = false
    private var known: [ObjectIdentifier: Int] = [:]
    private weak var pop: UIGestureRecognizer?
    private weak var navigation: UINavigationController?
    private var hookedDriver = false
    private weak var seenCoordinator: AnyObject?
    private weak var driver: NSObject?
    private var swipe = Swipe()

    private init(path: String) {
        self.path = path
        FileManager.default.createFile(atPath: path, contents: nil)
    }

    // MARK: Log

    func note(_ text: String, stack: Bool = false) {
        let addresses = stack ? Thread.callStackReturnAddresses.map { $0.uintValue } : []
        entries.append(Entry(time: CACurrentMediaTime(), text: "#\(number) \(text)", stack: addresses))
        guard !flushing else { return }
        flushing = true
        Task { @MainActor in
            repeat { try? await Task.sleep(for: .seconds(1.5)) } while self.active && self.edgeTouch != nil
            self.flush()
        }
    }

    /// For the frequent callers: only while an edge touch is down or its transition runs.
    func noteDuringTouch(_ text: @autoclosure () -> String) {
        if active || navigation?.transitionCoordinator != nil { note(text()) }
    }

    /// The names of the frames are looked up off the main thread, so the probe itself never makes a swipe late.
    private func flush() {
        flushing = false
        let batch = entries
        let path = path
        entries = []
        Self.writer.async { SwipeProbe.write(batch, to: path) }
    }

    private nonisolated static func write(_ batch: [Entry], to path: String) {
        var text = ""
        for entry in batch {
            text += "PROBE " + String(format: "%.4f", entry.time) + " " + entry.text
            if !entry.stack.isEmpty {
                let names = entry.stack.dropFirst(2).prefix(22).map { String(symbol($0).prefix(130)) }
                text += " | " + names.joined(separator: " < ")
            }
            text += "\n"
        }
        append(text, to: path)
    }

    private nonisolated static func append(_ text: String, to path: String) {
        guard let file = FileHandle(forWritingAtPath: path) else { return }
        _ = try? file.seekToEnd()
        try? file.write(contentsOf: Data(text.utf8))
        try? file.close()
    }

    private nonisolated static func symbol(_ address: UInt) -> String {
        var info = Dl_info()
        guard let pointer = UnsafeRawPointer(bitPattern: address), dladdr(pointer, &info) != 0 else { return "?" }
        let symbol = info.dli_sname.map { String(cString: $0) } ?? "?"
        let image = info.dli_fname.map { String(cString: $0).split(separator: "/").last.map(String.init) ?? "" } ?? ""
        return image + ":" + symbol
    }

    // MARK: Report of one swipe

    /// Counts a named piece of app work while an edge swipe runs, and writes a line with its time.
    func mark(_ name: String) {
        guard active else { return }
        swipe.marks[name, default: 0] += 1
        note("mark \(name)")
    }

    private func finishReport() {
        let swipe = swipe
        func after(_ time: Double) -> String { String(format: "%.0f", (time - swipe.down) * 1000) }
        var head = "RESULT #\(number) \(swipe.decision)"
        head += " hold=\(Self.hold.map { "\($0)" } ?? "none")"
        head += " firstMove=" + (swipe.firstMove.map { after($0) } ?? "none")
        head += String(format: " firstLate=%.0f worstLate=%.0f", swipe.firstLate * 1000, swipe.worstLate * 1000)
        if let state = swipe.stateBegan { head += " stateBegan=" + after(state.time) + String(format: "@x%.0f", state.x) }
        if let action = swipe.actionBegan { head += " actionBegan=" + after(action.time) + String(format: "@x%.0f", action.x) }
        head += " lift=" + after(swipe.lift) + swipe.liftMotion
        head += " | JUDGE \(swipe.judge) | VALUES \(swipe.values) | BUSY"
        for busy in swipe.busy {
            head += " " + after(busy.start) + "-" + after(busy.end) + String(format: "(cpu %.0f)", busy.cpu * 1000)
        }
        head += " | MARKS " + swipe.marks.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", ")
        let report = Report(
            head: head, down: swipe.down, start: swipe.actionBegan?.time ?? swipe.lift, samples: MainWatch.samples())
        let path = path
        Self.writer.async { SwipeProbe.write(report, to: path) }
    }

    private nonisolated static func write(_ report: Report, to path: String) {
        var work: [Bool: [String: Int]] = [:]
        var stacks = ""
        for sample in report.samples {
            var names = sample.frames.map { symbol($0) }
            // The handler of the signal comes first, then the work that it stopped.
            if let gate = names.firstIndex(where: { $0.contains("_sigtramp") }) { names.removeFirst(gate + 1) }
            // Each stack ends in the start of the app, which names SwiftUI but no work.
            if let root = names.firstIndex(where: { $0.contains("GSEventRunModal") }) { names.removeSubrange(root...) }
            let kind = Self.work(of: names)
            work[sample.time < report.start, default: [:]][kind, default: 0] += 1
            let own = names.dropFirst(14).filter { $0.hasPrefix("Klassik") && !$0.contains("hookEvents") }.prefix(12)
            stacks += String(format: "STACK %.0f ", (sample.time - report.down) * 1000) + "[\(kind)] "
            stacks += (names.prefix(14) + own).map { String($0.prefix(130)) }.joined(separator: " < ") + "\n"
        }
        func list(_ counts: [String: Int]?) -> String {
            (counts ?? [:]).sorted { $0.value > $1.value }.map { "\($0.key) \($0.value)" }.joined(separator: ", ")
        }
        append(
            report.head + " | WORK before pop: " + list(work[true]) + " | WORK after: " + list(work[false]) + "\n" + stacks,
            to: path)
    }

    /// The name of the work, from the innermost frame that tells it. Mangled names hold the type names in clear.
    private nonisolated static func work(of frames: [String]) -> String {
        let app: [(String, [String])] = [
            ("hold of the test", ["SwipeProbeC4wait"]),
            ("probe", ["SwipeProbeC4note", "SwipeProbeC4mark", "SwipeProbeC5flush", "SwipeProbeC6motion", "SwipeProbeC4name"]),
            ("test runner", ["XCTAutomationSupport:", "AXRuntime:"]),
            ("timeline", ["TimelineBar", "TimelineTouch"]),
            ("covers", ["CoverImage", "CoverArt", "CoverWash", "CoverHue", "AlbumCovers", "10ImageStore", "ImageIO:"]),
            ("player", ["PlaybackSession", "GaplessEngine", "10MiniPlayer", "PlayerOverlay", "NowPlaying"]),
            ("lookups and library", ["PersonSweep", "PersonFacts", "MusicBrainz", "10Enrichment", "TrackStore", "PullSync"]),
            ("order of recordings", ["RecordingOrder", "RowDimming"]),
            ("back gesture layout", ["PlacesController"]),
            (
                "page build",
                [
                    "8WorkView", "WorkHeader", "RecordingRow", "RecordingView", "FavouriteTitle", "PageList", "PageMenu",
                    "8PageView", "PlaceInsets", "PlaceStack", "RoleLines", "MovementRow",
                ]
            ),
        ]
        for frame in frames {
            for (name, marks) in app where marks.contains(where: { frame.contains($0) }) { return name }
        }
        let system: [(String, [String])] = [
            ("list layout", ["UICollectionView", "UITableView"]),
            ("navigation bar", ["UINavigationBar", "UIBarButton", "_UIButtonBar"]),
            ("SwiftUI update", ["SwiftUI:", "SwiftUICore:", "AttributeGraph:"]),
            ("navigation", ["UINavigation", "_UIParallax", "_UIViewControllerTransition"]),
            ("gestures", ["Gestures:", "UIGesture"]),
            ("draw", ["QuartzCore:", "RenderBox:"]),
        ]
        for (name, marks) in system where frames.contains(where: { frame in marks.contains { frame.contains($0) } }) {
            return name
        }
        return "other"
    }

    private func name(_ recognizer: UIGestureRecognizer) -> String {
        let id = String(UInt(bitPattern: ObjectIdentifier(recognizer).hashValue) & 0xffffff, radix: 16)
        return (recognizer === pop ? "POP " : "") + "\(type(of: recognizer))@" + id
    }

    private static func state(_ raw: Int) -> String {
        let names = ["possible", "began", "changed", "ended", "cancelled", "failed"]
        return names.indices.contains(raw) ? names[raw] : "\(raw)"
    }

    private func motion(_ recognizer: UIGestureRecognizer) -> String {
        guard let pan = recognizer as? UIPanGestureRecognizer else { return "" }
        let window = pan.view?.window
        let move = pan.translation(in: window)
        let speed = pan.velocity(in: window)
        return String(format: " t=(%.1f,%.1f) v=(%.0f,%.0f) touches=%ld", move.x, move.y, speed.x, speed.y, pan.numberOfTouches)
    }

    // MARK: What the app reports

    func watch(_ controller: UINavigationController?) {
        guard let controller, let recognizer = controller.interactivePopGestureRecognizer else { return }
        navigation = controller
        guard recognizer !== pop else { return }
        pop = recognizer
        driver = recognizer.delegate as? NSObject
        note("watch \(name(recognizer)) view=\(kind(recognizer.view)) delegate=\(kind(recognizer.delegate)) enabled=\(recognizer.isEnabled)")
        recognizer.removeTarget(self, action: #selector(popMoved(_:)))
        recognizer.addTarget(self, action: #selector(popMoved(_:)))
        if let content = controller.interactiveContentPopGestureRecognizer {
            note("content pop \(name(content)) view=\(kind(content.view)) enabled=\(content.isEnabled)")
        }
        hookDriver(of: recognizer.delegate)
    }

    private func kind(_ object: Any?) -> String {
        object.map { "\(type(of: $0))" } ?? "nil"
    }

    @objc private func popMoved(_ recognizer: UIGestureRecognizer) {
        let begins = recognizer.state == .began
        if begins { swipe.actionBegan = (CACurrentMediaTime(), swipe.x) }
        note(
            "action \(name(recognizer)) \(Self.state(recognizer.state.rawValue))\(motion(recognizer)) \(driverValues())",
            stack: begins)
        // A start that waits after its state has a recognizer that it waits for.
        if begins { note("at the start: " + touchStates()) }
        watchTransition()
    }

    private func touchStates() -> String {
        (edgeTouch?.gestureRecognizers ?? [])
            .map { "\(name($0))=\(Self.state($0.state.rawValue))" }.joined(separator: ", ")
    }

    /// The numbers that UIKit keeps of the drag, from which it judges the lift.
    private func driverValues() -> String {
        guard let driver else { return "no driver" }
        let keys = [
            "sampleCount", "totalDistance", "averageVelocity", "averageAcceleration", "startingVelocity", "previousVelocity",
            "isInEdgeFlickPhase", "percentComplete", "_useAugmentedShouldPopDecisionProcedure",
        ]
        let values = keys.compactMap { (key: String) -> String? in
            guard driver.responds(to: NSSelectorFromString(key)) else { return nil }
            return "\(key)=" + (driver.value(forKey: key).map { "\($0)" } ?? "nil")
        }
        return values.joined(separator: " ")
    }

    private func watchTransition() {
        guard let coordinator = navigation?.transitionCoordinator, seenCoordinator !== coordinator else { return }
        seenCoordinator = coordinator
        let from = navigation?.viewControllers.count ?? 0
        note("transition starts interactive=\(coordinator.isInteractive) controllers=\(from)")
        coordinator.notifyWhenInteractionChanges { [weak self] context in
            self?.swipe.decision =
                (context.isCancelled ? "LOST" : "back") + String(format: " percent=%.1f", Double(context.percentComplete) * 100)
            self?.note(
                "interaction changes cancelled=\(context.isCancelled) percent=\(context.percentComplete) velocity=\(context.completionVelocity)",
                stack: true)
        }
        coordinator.animate(alongsideTransition: nil) { [weak self] context in
            let count = self?.navigation?.viewControllers.count ?? 0
            self?.note("TRANSITION END cancelled=\(context.isCancelled) controllers=\(count)")
        }
    }

    // MARK: Hooks

    private func install() {
        hookState()
        hookEnabled()
        hookMoves("addGestureRecognizer:")
        hookMoves("removeGestureRecognizer:")
        hookEvents()
        MainWatch.start { [weak self] start, end, cpu in
            guard let self, self.active, self.swipe.lift == 0, end - start > 0.012 else { return }
            self.swipe.busy.append((start, end, cpu))
        }
    }

    private func hookState() {
        let selector = NSSelectorFromString("setState:")
        guard let method = class_getInstanceMethod(UIGestureRecognizer.self, selector) else { return note("no setState:") }
        typealias Original = @convention(c) (UIGestureRecognizer, Selector, Int) -> Void
        let original = unsafeBitCast(method_getImplementation(method), to: Original.self)
        let block: @convention(block) (UIGestureRecognizer, Int) -> Void = { [weak self] recognizer, state in
            if let self, self.active || recognizer === self.pop {
                let old = recognizer.state.rawValue
                if recognizer === self.pop, state == 1 { self.swipe.stateBegan = (CACurrentMediaTime(), self.swipe.x) }
                if old != state || recognizer === self.pop {
                    let ends = recognizer === self.pop ? state != 2 : state >= 4
                    self.note(
                        "setState \(self.name(recognizer)) \(Self.state(old))>\(Self.state(state))\(self.motion(recognizer))",
                        stack: ends)
                }
            }
            original(recognizer, selector, state)
        }
        method_setImplementation(method, imp_implementationWithBlock(block))
    }

    private func hookEnabled() {
        let selector = NSSelectorFromString("setEnabled:")
        guard let method = class_getInstanceMethod(UIGestureRecognizer.self, selector) else { return note("no setEnabled:") }
        typealias Original = @convention(c) (UIGestureRecognizer, Selector, Bool) -> Void
        let original = unsafeBitCast(method_getImplementation(method), to: Original.self)
        let block: @convention(block) (UIGestureRecognizer, Bool) -> Void = { [weak self] recognizer, enabled in
            if let self, self.active || recognizer === self.pop, recognizer.isEnabled != enabled {
                self.note("setEnabled \(self.name(recognizer)) \(enabled)", stack: true)
            }
            original(recognizer, selector, enabled)
        }
        method_setImplementation(method, imp_implementationWithBlock(block))
    }

    /// Each move of the pop recognizer between views, by the app or by UIKit.
    private func hookMoves(_ name: String) {
        let selector = NSSelectorFromString(name)
        guard let method = class_getInstanceMethod(UIView.self, selector) else { return note("no \(name)") }
        typealias Original = @convention(c) (UIView, Selector, UIGestureRecognizer) -> Void
        let original = unsafeBitCast(method_getImplementation(method), to: Original.self)
        let block: @convention(block) (UIView, UIGestureRecognizer) -> Void = { [weak self] view, recognizer in
            if let self, recognizer === self.pop {
                self.note(
                    "MOVE \(name) to \(type(of: view)) from \(self.kind(recognizer.view)) state=\(Self.state(recognizer.state.rawValue))",
                    stack: true)
            }
            original(view, selector, recognizer)
        }
        method_setImplementation(method, imp_implementationWithBlock(block))
    }

    private func hookEvents() {
        let selector = NSSelectorFromString("sendEvent:")
        guard let method = class_getInstanceMethod(UIWindow.self, selector) else { return note("no sendEvent:") }
        typealias Original = @convention(c) (UIWindow, Selector, UIEvent) -> Void
        let original = unsafeBitCast(method_getImplementation(method), to: Original.self)
        let block: @convention(block) (UIWindow, UIEvent) -> Void = { [weak self] window, event in
            self?.before(event, in: window)
            original(window, selector, event)
            self?.after(event, in: window)
        }
        method_setImplementation(method, imp_implementationWithBlock(block))
    }

    private func before(_ event: UIEvent, in window: UIWindow) {
        guard event.type == .touches, let touches = event.allTouches else { return }
        for touch in touches {
            let point = touch.location(in: window)
            if touch.phase == .began, point.x < 30, edgeTouch !== touch || !active {
                number += 1
                edgeTouch = touch
                active = true
                known = [:]
                swipe = Swipe()
                swipe.down = touch.timestamp
                MainWatch.begin()
                holdMain(after: touch.timestamp)
                note("=== edge touch, controllers=\(navigation?.viewControllers.count ?? 0) pop view=\(kind(pop?.view)) transition=\(navigation?.transitionCoordinator != nil)")
            }
            guard touch === edgeTouch, touch.phase != .stationary else { continue }
            swipe.x = Double(point.x)
            let late = CACurrentMediaTime() - touch.timestamp
            if touch.phase == .moved, swipe.firstMove == nil {
                swipe.firstMove = CACurrentMediaTime()
                swipe.firstLate = late
            }
            swipe.worstLate = max(swipe.worstLate, late)
            if touch.phase == .ended || touch.phase == .cancelled {
                swipe.lift = CACurrentMediaTime()
                swipe.liftMotion = pop.map { motion($0) } ?? ""
                swipe.values = driverValues()
                MainWatch.end()
            }
            note(
                "touch \(phase(touch)) " + String(format: "(%.1f,%.1f)", point.x, point.y)
                    + String(format: " late=%.4f", CACurrentMediaTime() - touch.timestamp)
                    + " coalesced=\(event.coalescedTouches(for: touch)?.count ?? 0)")
        }
    }

    private func after(_ event: UIEvent, in window: UIWindow) {
        guard event.type == .touches, let touch = edgeTouch, active, event.allTouches?.contains(touch) == true else { return }
        if touch.phase == .began {
            note("hit \(kind(touch.view))")
            for recognizer in touch.gestureRecognizers ?? [] {
                note("on touch \(name(recognizer)) name=\(recognizer.name ?? "-") view=\(kind(recognizer.view)) delegate=\(kind(recognizer.delegate))")
            }
        }
        var changes: [String] = []
        for recognizer in touch.gestureRecognizers ?? [] {
            let id = ObjectIdentifier(recognizer)
            let state = recognizer.state.rawValue
            if known[id] != state {
                known[id] = state
                changes.append("\(name(recognizer))=\(Self.state(state))")
            }
        }
        if !changes.isEmpty { note("states after \(phase(touch)): " + changes.joined(separator: ", ")) }
        watchTransition()
        if touch.phase == .ended || touch.phase == .cancelled {
            note("touch over, pop=\(pop.map { Self.state($0.state.rawValue) + motion($0) } ?? "nil")")
            // The settling after the lift belongs to the swipe.
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(1))
                self.active = false
                self.finishReport()
            }
        }
    }

    /// The late main thread of the lost swipe of the first run, made on purpose.
    private func holdMain(after down: Double) {
        guard let hold = Self.hold else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(max(0, down + 0.110 - CACurrentMediaTime())), tolerance: Duration.zero)
            self.wait(until: down + hold / 1000)
        }
    }

    private func wait(until end: Double) {
        let start = CACurrentMediaTime()
        // A signal of the watcher ends a sleep early, so the loop asks the clock.
        while CACurrentMediaTime() < end { usleep(1_000) }
        note(String(format: "held the main thread for %.0f ms", (CACurrentMediaTime() - start) * 1000))
    }

    private func phase(_ touch: UITouch) -> String {
        switch touch.phase {
        case .began: "began"
        case .moved: "moved"
        case .stationary: "stationary"
        case .ended: "ENDED"
        case .cancelled: "CANCELLED"
        default: "other"
        }
    }

    /// The private object that drives the pop. Its method names and its calls show who decides at the lift.
    private func hookDriver(of delegate: AnyObject?) {
        guard !hookedDriver, let delegate else { return }
        hookedDriver = true
        var type: AnyClass? = object_getClass(delegate)
        while let current = type, current != NSObject.self {
            var count: UInt32 = 0
            var names: [String] = []
            if let methods = class_copyMethodList(current, &count) {
                for index in 0..<Int(count) { names.append(NSStringFromSelector(method_getName(methods[index]))) }
                free(methods)
            }
            note("driver class \(NSStringFromClass(current)): " + names.joined(separator: " "))
            type = class_getSuperclass(current)
        }
        hookJudge(of: delegate)
        for name in ["cancelInteractiveTransition", "finishInteractiveTransition"] {
            let selector = NSSelectorFromString(name)
            guard let method = class_getInstanceMethod(object_getClass(delegate), selector) else {
                note("driver has no \(name)")
                continue
            }
            typealias Original = @convention(c) (NSObject, Selector) -> Void
            let original = unsafeBitCast(method_getImplementation(method), to: Original.self)
            let block: @convention(block) (NSObject) -> Void = { [weak self] object in
                self?.note("DRIVER \(name) on \(Swift.type(of: object))", stack: true)
                original(object, selector)
            }
            method_setImplementation(method, imp_implementationWithBlock(block))
        }
    }

    /// The method that decides at the lift. The hook goes in only when the arguments are the expected ones.
    private func hookJudge(of delegate: AnyObject) {
        let selector = NSSelectorFromString("popGesture:withRemainingDuration:shouldPopWithVelocity:")
        guard let method = class_getInstanceMethod(object_getClass(delegate), selector),
            let encoding = method_getTypeEncoding(method).map({ String(cString: $0) })
        else { return note("driver has no judge") }
        note("judge encoding \(encoding)")
        let implementation = method_getImplementation(method)
        switch encoding.filter({ !$0.isNumber }) {
        case "B@:@d^d":
            typealias Original = @convention(c) (NSObject, Selector, NSObject?, Double, UnsafeMutablePointer<Double>?) -> Bool
            let original = unsafeBitCast(implementation, to: Original.self)
            let block: @convention(block) (NSObject, NSObject?, Double, UnsafeMutablePointer<Double>?) -> Bool = {
                [weak self] object, gesture, duration, velocity in
                let given = velocity?.pointee ?? .nan
                let pops = original(object, selector, gesture, duration, velocity)
                self?.judged("remaining=\(duration) velocity=\(given)>\(velocity?.pointee ?? .nan) pops=\(pops)")
                return pops
            }
            method_setImplementation(method, imp_implementationWithBlock(block))
        case "B@:@dd":
            typealias Original = @convention(c) (NSObject, Selector, NSObject?, Double, Double) -> Bool
            let original = unsafeBitCast(implementation, to: Original.self)
            let block: @convention(block) (NSObject, NSObject?, Double, Double) -> Bool = {
                [weak self] object, gesture, duration, velocity in
                let pops = original(object, selector, gesture, duration, velocity)
                self?.judged("remaining=\(duration) velocity=\(velocity) pops=\(pops)")
                return pops
            }
            method_setImplementation(method, imp_implementationWithBlock(block))
        default:
            note("judge not hooked")
        }
    }

    private func judged(_ text: String) {
        swipe.judge = text
        note("JUDGE \(text) \(driverValues())")
    }
}

/// The main thread writes these and the watcher thread reads them. A stale read costs one sample, so there is no lock.
nonisolated(unsafe) private var busySince = 0.0
nonisolated(unsafe) private var busyCPU: UInt64 = 0
nonisolated(unsafe) private var isWatching = false
nonisolated(unsafe) private var mainThread: pthread_t?
nonisolated(unsafe) private var sampleTotal = 0
nonisolated(unsafe) private var sampleFrames = UnsafeMutablePointer<UnsafeMutableRawPointer?>.allocate(capacity: 96 * 400)
nonisolated(unsafe) private var sampleSizes = UnsafeMutablePointer<Int32>.allocate(capacity: 400)
nonisolated(unsafe) private var sampleTimes = UnsafeMutablePointer<Double>.allocate(capacity: 400)

/// Takes the stack of the main thread every 4 ms while one piece of its work runs longer than 12 ms. An idle main
/// thread gives no sample: a late touch with no busy time was late before it reached the app.
private enum MainWatch {
    struct Sample: Sendable {
        let time: Double
        let frames: [UInt]
    }

    /// Call it on the main thread. `report` gets the start, the end and the CPU seconds of each piece of work.
    static func start(report: @escaping @MainActor (Double, Double, Double) -> Void) {
        mainThread = pthread_self()
        // The first use of a global can take a lock, which a signal handler must not do.
        sampleFrames[0] = nil
        sampleSizes[0] = 0
        sampleTimes[0] = 0
        sampleTotal = 0
        signal(
            SIGUSR1,
            { _ in
                let slot = sampleTotal
                guard slot < 400 else { return }
                sampleTimes[slot] = CACurrentMediaTime()
                sampleSizes[slot] = backtrace(sampleFrames + slot * 96, 96)
                sampleTotal = slot + 1
            })
        let wake = CFRunLoopObserverCreateWithHandler(
            nil, CFRunLoopActivity.afterWaiting.rawValue, true, CFIndex.min
        ) { _, _ in
            busyCPU = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
            busySince = CACurrentMediaTime()
        }
        // The last observer before the sleep, so the drawing of the frame counts as work.
        let sleep = CFRunLoopObserverCreateWithHandler(
            nil, CFRunLoopActivity.beforeWaiting.rawValue, true, CFIndex.max
        ) { _, _ in
            let start = busySince
            busySince = 0
            guard start > 0 else { return }
            let cpu = Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - busyCPU) / 1_000_000_000
            let end = CACurrentMediaTime()
            MainActor.assumeIsolated { report(start, end, cpu) }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), wake, .commonModes)
        CFRunLoopAddObserver(CFRunLoopGetMain(), sleep, .commonModes)
        let thread = Thread {
            while true {
                usleep(4_000)
                let since = busySince
                guard isWatching, since > 0, CACurrentMediaTime() - since > 0.012, let main = mainThread else { continue }
                pthread_kill(main, SIGUSR1)
            }
        }
        thread.qualityOfService = .userInteractive
        thread.start()
    }

    static func begin() {
        sampleTotal = 0
        isWatching = true
    }

    static func end() {
        isWatching = false
    }

    static func samples() -> [Sample] {
        (0..<sampleTotal).map { slot in
            let frames = (0..<Int(sampleSizes[slot])).map { UInt(bitPattern: sampleFrames[slot * 96 + $0]) }
            return Sample(time: sampleTimes[slot], frames: frames)
        }
    }
}
