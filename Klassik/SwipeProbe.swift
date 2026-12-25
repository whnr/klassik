// swift-format-ignore-file
import Darwin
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
    static let usesTimelineFix = ProcessInfo.processInfo.arguments.contains("-timelineFix")

    private struct Entry {
        let time: Double
        let text: String
        let stack: [UInt]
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

    private func flush() {
        flushing = false
        var text = ""
        for entry in entries {
            text += "PROBE " + String(format: "%.4f", entry.time) + " " + entry.text
            if !entry.stack.isEmpty { text += " | " + Self.frames(entry.stack) }
            text += "\n"
        }
        entries = []
        guard let file = FileHandle(forWritingAtPath: path) else { return }
        _ = try? file.seekToEnd()
        try? file.write(contentsOf: Data(text.utf8))
        try? file.close()
    }

    private static func frames(_ addresses: [UInt]) -> String {
        var names: [String] = []
        for address in addresses.dropFirst(2).prefix(22) {
            var info = Dl_info()
            guard let pointer = UnsafeRawPointer(bitPattern: address), dladdr(pointer, &info) != 0 else {
                names.append("?")
                continue
            }
            let symbol = info.dli_sname.map { String(cString: $0) } ?? "?"
            let image = info.dli_fname.map { String(cString: $0).split(separator: "/").last.map(String.init) ?? "" } ?? ""
            names.append(image + ":" + String(symbol.prefix(110)))
        }
        return names.joined(separator: " < ")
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
        note("action \(name(recognizer)) \(Self.state(recognizer.state.rawValue))\(motion(recognizer)) view=\(kind(recognizer.view))")
        watchTransition()
    }

    private func watchTransition() {
        guard let coordinator = navigation?.transitionCoordinator, seenCoordinator !== coordinator else { return }
        seenCoordinator = coordinator
        let from = navigation?.viewControllers.count ?? 0
        note("transition starts interactive=\(coordinator.isInteractive) controllers=\(from)")
        coordinator.notifyWhenInteractionChanges { [weak self] context in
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
    }

    private func hookState() {
        let selector = NSSelectorFromString("setState:")
        guard let method = class_getInstanceMethod(UIGestureRecognizer.self, selector) else { return note("no setState:") }
        typealias Original = @convention(c) (UIGestureRecognizer, Selector, Int) -> Void
        let original = unsafeBitCast(method_getImplementation(method), to: Original.self)
        let block: @convention(block) (UIGestureRecognizer, Int) -> Void = { [weak self] recognizer, state in
            if let self, self.active || recognizer === self.pop {
                let old = recognizer.state.rawValue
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
                note("=== edge touch, controllers=\(navigation?.viewControllers.count ?? 0) pop view=\(kind(pop?.view)) transition=\(navigation?.transitionCoordinator != nil)")
            }
            guard touch === edgeTouch, touch.phase != .stationary else { continue }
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
            }
        }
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
}

/// Holds no claim on the touch until it scrubs or lifts as a tap, so the system Back never meets a gesture that
/// has already begun.
final class TimelineTouchRecognizer: UIGestureRecognizer {
    private(set) var touch = TimelineTouch.undecided
    private(set) var dx = 0.0
    private var start = CGPoint.zero
    private var finger: UITouch?

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        for new in touches {
            if finger == nil {
                finger = new
                start = new.location(in: nil)
            } else {
                ignore(new, for: event)
            }
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let finger, touches.contains(finger) else { return }
        follow(finger)
        switch touch {
        case .undecided: break
        case .scrub: state = state == .possible ? .began : .changed
        case .sideways: state = .failed
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let finger, touches.contains(finger) else { return }
        follow(finger)
        state = touch == .sideways ? .failed : .ended
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let finger, touches.contains(finger) else { return }
        state = state == .possible ? .failed : .cancelled
    }

    override func reset() {
        super.reset()
        touch = .undecided
        dx = 0
        finger = nil
    }

    private func follow(_ finger: UITouch) {
        let now = finger.location(in: nil)
        dx = now.x - start.x
        touch = touch.moved(dx: dx, dy: now.y - start.y)
    }
}

struct TimelineTouchGesture: UIGestureRecognizerRepresentable {
    let scrub: (Double) -> Void
    let end: (TimelineTouch, Double, Double) -> Void
    let cancel: () -> Void

    func makeUIGestureRecognizer(context: Context) -> TimelineTouchRecognizer {
        TimelineTouchRecognizer()
    }

    func handleUIGestureRecognizerAction(_ recognizer: TimelineTouchRecognizer, context: Context) {
        let y = context.converter.localLocation.y
        switch recognizer.state {
        case .began, .changed: scrub(y)
        case .ended: end(recognizer.touch, y, recognizer.dx)
        default: cancel()
        }
    }
}
