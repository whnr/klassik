import QuartzCore
import UIKit

#if DEBUG
    // [DEBUG-p43] Temporary probe for the edit sheet drag. Never merged.
    @MainActor
    enum P43Probe {
        static let path = ProcessInfo.processInfo.environment["KLASSIK_P43_LOG"]
        private static var timer: Timer?
        private static var last = ""
        private static var lastTick = CACurrentMediaTime()
        private static var lastRows = ""
        private static var proxies: [ObjectIdentifier: P43DragProxy] = [:]
        private static var lastCells: [ObjectIdentifier: String] = [:]
        private static var bodies = 0

        static func body() {
            guard path != nil else { return }
            bodies += 1
            log("body \(bodies)")
        }

        static func start() {
            guard let path, timer == nil else { return }
            FileManager.default.createFile(atPath: path, contents: nil)
            freopen(path, "a", stdout)
            freopen(path, "a", stderr)
            setvbuf(stdout, nil, _IOLBF, 0)
            log("start pid \(ProcessInfo.processInfo.processIdentifier)")
            timer = Timer.scheduledTimer(withTimeInterval: 0.01, repeats: true) { _ in
                MainActor.assumeIsolated { tick() }
            }
            RunLoop.main.add(timer!, forMode: .common)
        }

        static func log(_ text: String) {
            guard path != nil else { return }
            let stamp = Date().formatted(.iso8601.time(includingFractionalSeconds: true))
            print("[DEBUG-p43] \(stamp) \(text)")
        }

        static func rows(_ text: String) {
            guard path != nil, text != lastRows else { return }
            lastRows = text
            log("rows \(text)")
        }

        private static func tick() {
            let now = CACurrentMediaTime()
            if now - lastTick > 0.2 { log("stall \(Int((now - lastTick) * 1000)) ms") }
            lastTick = now
            var found: [String] = []
            for scene in UIApplication.shared.connectedScenes {
                guard let scene = scene as? UIWindowScene else { continue }
                for window in scene.windows { walk(window, into: &found) }
            }
            let line = found.joined(separator: " | ")
            if line != last {
                log("state \(line.isEmpty ? "idle" : line)")
                last = line
            }
        }

        private static func walk(_ view: UIView, into found: inout [String]) {
            for recognizer in view.gestureRecognizers ?? [] where recognizer.state != .possible {
                found.append("\(type(of: view))/\(type(of: recognizer))=\(recognizer.state.rawValue)")
            }
            if view.isFirstResponder { found.append("fr \(type(of: view))") }
            if let list = view as? UICollectionView, list.window != nil {
                if let delegate = list.dragDelegate, !(delegate is P43DragProxy) {
                    let proxy = P43DragProxy(target: delegate)
                    proxies[ObjectIdentifier(list)] = proxy
                    list.dragDelegate = proxy
                    log("dd install \(type(of: delegate))")
                }
                var cells = (0..<list.numberOfSections).map { "\(list.numberOfItems(inSection: $0))" }
                    .joined(separator: "/")
                cells +=
                    " "
                    + list.visibleCells.map { "\(ObjectIdentifier($0).hashValue % 10000)" }
                    .joined(separator: ",")
                let key = ObjectIdentifier(list)
                if lastCells[key] != cells {
                    lastCells[key] = cells
                    log("cells \(key.hashValue % 10000) \(cells)")
                }
                let active = (list.gestureRecognizers ?? []).contains { $0.state != .possible }
                if list.hasActiveDrag || list.hasActiveDrop || active {
                    let drags = list.interactions.compactMap { $0 as? UIDragInteraction }
                    let flags = drags.map { "\($0.isEnabled)" }.joined(separator: ",")
                    found.append(
                        "cv drag=\(list.hasActiveDrag) drop=\(list.hasActiveDrop) enabled=\(list.dragInteractionEnabled) "
                            + "ints=[\(flags)] offset=\(Int(list.contentOffset.y)) dragging=\(list.isDragging) "
                            + "tracking=\(list.isTracking) decel=\(list.isDecelerating) alpha=\(list.alpha)")
                }
            }
            for sub in view.subviews { walk(sub, into: &found) }
        }
    }

    /// Logs the drag delegate calls of a list and forwards every call to the list's own delegate.
    @MainActor
    final class P43DragProxy: NSObject, UICollectionViewDragDelegate {
        nonisolated(unsafe) weak var target: AnyObject?

        init(target: any UICollectionViewDragDelegate) {
            self.target = target
        }

        private var real: (any UICollectionViewDragDelegate)? { target as? any UICollectionViewDragDelegate }

        func collectionView(
            _ collectionView: UICollectionView, itemsForBeginning session: UIDragSession, at indexPath: IndexPath
        ) -> [UIDragItem] {
            let items = real?.collectionView(collectionView, itemsForBeginning: session, at: indexPath) ?? []
            P43Probe.log("dd items \(indexPath) -> \(items.count) real=\(real != nil)")
            return items
        }

        func collectionView(_ collectionView: UICollectionView, dragSessionWillBegin session: UIDragSession) {
            P43Probe.log("dd willBegin")
            real?.collectionView?(collectionView, dragSessionWillBegin: session)
        }

        func collectionView(_ collectionView: UICollectionView, dragSessionDidEnd session: UIDragSession) {
            P43Probe.log("dd didEnd")
            real?.collectionView?(collectionView, dragSessionDidEnd: session)
        }

        nonisolated override func responds(to aSelector: Selector!) -> Bool {
            super.responds(to: aSelector) || target?.responds(to: aSelector) == true
        }

        nonisolated override func forwardingTarget(for aSelector: Selector!) -> Any? { target }
    }
#endif
