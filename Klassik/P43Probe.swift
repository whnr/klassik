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
            if let list = view as? UICollectionView, list.window != nil {
                let active = (list.gestureRecognizers ?? []).contains { $0.state != .possible }
                if list.hasActiveDrag || list.hasActiveDrop || active {
                    let drags = list.interactions.compactMap { $0 as? UIDragInteraction }
                    let flags = drags.map { "\($0.isEnabled)/\($0.allowsSimultaneousDragSessions)" }
                        .joined(separator: ",")
                    found.append(
                        "cv drag=\(list.hasActiveDrag) drop=\(list.hasActiveDrop) enabled=\(list.dragInteractionEnabled) "
                            + "ints=[\(flags)] offset=\(Int(list.contentOffset.y)) dragging=\(list.isDragging) "
                            + "tracking=\(list.isTracking) decel=\(list.isDecelerating) alpha=\(list.alpha)")
                }
            }
            for sub in view.subviews { walk(sub, into: &found) }
        }
    }
#endif
