import Darwin
import MachO
import ObjectiveC
import UIKit

nonisolated(unsafe) private var gnphFrames = UnsafeMutablePointer<UnsafeMutableRawPointer?>.allocate(capacity: 160)
nonisolated(unsafe) private var gnphSampling = false
nonisolated(unsafe) private var gnphMain: pthread_t?
nonisolated(unsafe) private var gnphFile: Int32 = -1

/// [DEBUG-gnph] Samples the main thread every 40 ms while a Back drag runs.
enum GnphSampler {
    static func start(_ path: String) {
        gnphMain = pthread_self()
        gnphFile = open(path, O_WRONLY | O_APPEND)
        signal(
            SIGUSR1,
            { _ in
                let count = backtrace(gnphFrames, 160)
                let head: StaticString = "[DEBUG-gnph] stack\n"
                _ = write(gnphFile, head.utf8Start, head.utf8CodeUnitCount)
                backtrace_symbols_fd(gnphFrames, count, gnphFile)
                let tail: StaticString = "[DEBUG-gnph] end\n"
                _ = write(gnphFile, tail.utf8Start, tail.utf8CodeUnitCount)
            })
        let thread = Thread {
            while true {
                usleep(40_000)
                if gnphSampling, let main = gnphMain { pthread_kill(main, SIGUSR1) }
            }
        }
        thread.qualityOfService = .userInteractive
        thread.start()
    }
    static func sample(_ on: Bool) { gnphSampling = on }
}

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
        GnphSampler.start(path)
        let header = _dyld_get_image_header(0).map { UInt(bitPattern: $0) } ?? 0
        log("installed image 0x\(String(header, radix: 16)) slide \(_dyld_get_image_vmaddr_slide(0))")
    }

    static let keys = ProcessInfo.processInfo.environment["KLASSIK_GNPH_KEYS"] ?? ""
    private static var taps = 0
    private static let stalls = ProcessInfo.processInfo.environment["KLASSIK_GNPH_STALL"] != nil

    /// Blocks the main thread around a tap on the right part of the bar, a new way for each tap.
    static func stall(_ touch: UITouch, before: Bool) {
        guard stalls, touch.location(in: nil).x > 250 else { return }
        if touch.phase == .began, before { taps += 1 }
        let plan: [(UITouch.Phase, Bool, Double)] = [
            (.began, true, 0.6), (.began, false, 0.2), (.began, false, 0.45), (.began, false, 0.7),
            (.began, false, 1.5), (.ended, true, 0.6), (.ended, false, 0.6), (.began, true, 2),
        ]
        let step = plan[(taps - 1 + plan.count) % plan.count]
        guard touch.phase == step.0, before == step.1 else { return }
        log("block \(step)")
        Thread.sleep(forTimeInterval: step.2)
        log("unblock")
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
        let touch = event.allTouches?.first
        if let touch { GnphProbe.stall(touch, before: true) }
        gnphSendEvent(event)
        if let touch { GnphProbe.stall(touch, before: false) }
    }
}
