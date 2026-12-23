import ObjectiveC
import UIKit

/// [DEBUG-gnph] Throwaway probe of the lost touches in the walk.
@MainActor
enum GnphProbe {
    static let path = ProcessInfo.processInfo.environment["KLASSIK_GNPH_LOG"]
    private static var file: FileHandle?
    private static var ticker: Ticker?

    static func install() {
        guard let path, file == nil else { return }
        if !FileManager.default.fileExists(atPath: path) { FileManager.default.createFile(atPath: path, contents: nil) }
        file = FileHandle(forWritingAtPath: path)
        _ = try? file?.seekToEnd()
        let old = class_getInstanceMethod(UIWindow.self, #selector(UIWindow.sendEvent(_:)))
        let new = class_getInstanceMethod(UIWindow.self, #selector(UIWindow.gnphSendEvent(_:)))
        if let old, let new { method_exchangeImplementations(old, new) }
        ticker = Ticker()
        log("installed")
    }

    static func log(_ text: @autoclosure () -> String) {
        guard let file else { return }
        let line = String(format: "[DEBUG-gnph] %.3f ", ProcessInfo.processInfo.systemUptime) + text() + "\n"
        _ = try? file.seekToEnd()
        try? file.write(contentsOf: Data(line.utf8))
    }

    @MainActor final class Ticker: NSObject {
        private var last = 0.0
        private var link: CADisplayLink?
        override init() {
            super.init()
            let link = CADisplayLink(target: self, selector: #selector(tick))
            link.add(to: .main, forMode: .common)
            self.link = link
        }
        @objc private func tick() {
            let now = ProcessInfo.processInfo.systemUptime
            if last > 0, now - last > 0.15 { GnphProbe.log(String(format: "stall %.3f", now - last)) }
            last = now
        }
    }
}

extension UIWindow {
    @objc fileprivate func gnphSendEvent(_ event: UIEvent) {
        for touch in event.allTouches ?? [] where touch.phase != .stationary {
            let point = touch.location(in: nil)
            GnphProbe.log(
                String(
                    format: "touch phase=%d at=%.0f,%.0f stamp=%.3f tap=%d recognizers=%d view=", touch.phase.rawValue,
                    point.x, point.y, touch.timestamp, touch.tapCount, touch.gestureRecognizers?.count ?? 0)
                    + (touch.view.map { String(describing: type(of: $0)).prefix(60).description } ?? "nil"))
        }
        gnphSendEvent(event)
    }
}
