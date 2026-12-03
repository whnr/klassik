import QuartzCore
import UIKit

#if DEBUG
    // [DEBUG-q88c] Temporary probe for the stalled page menu. Never merged.
    @MainActor
    enum Q88CProbe {
        static let path = ProcessInfo.processInfo.environment["KLASSIK_Q88C_LOG"]
        private static var timer: Timer?
        private static var last = ""
        private static var beat = 0
        private static var frames = 0
        private static var link: CADisplayLink?
        private final class Tick: NSObject {
            @objc func step(_ link: CADisplayLink) { MainActor.assumeIsolated { Q88CProbe.frames += 1 } }
        }
        private static let tick = Tick()

        static func start() {
            guard let path, timer == nil else { return }
            FileManager.default.createFile(atPath: path, contents: nil)
            freopen(path, "a", stdout)
            freopen(path, "a", stderr)
            setvbuf(stdout, nil, _IOLBF, 0)
            log("start pid \(ProcessInfo.processInfo.processIdentifier)")
            Q88CWatchdog.start()
            link = CADisplayLink(target: tick, selector: #selector(Tick.step(_:)))
            link?.add(to: .main, forMode: .common)
            timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { _ in
                MainActor.assumeIsolated { dump() }
            }
        }

        static func log(_ text: String) {
            guard path != nil else { return }
            let stamp = Date().formatted(.iso8601.time(includingFractionalSeconds: true))
            print("[DEBUG-q88c] \(stamp) \(text)")
        }

        private static func dump() {
            var found: [String] = []
            let now = CACurrentMediaTime()
            for scene in UIApplication.shared.connectedScenes {
                guard let scene = scene as? UIWindowScene else { continue }
                for window in scene.windows {
                    walk(window.layer, window: String(describing: type(of: window)), now: now, into: &found)
                }
            }
            beat += 1
            let states = UIApplication.shared.connectedScenes.map { "\($0.activationState.rawValue)" }.joined(
                separator: ",")
            log("tick frames=\(frames) scenes=\(states) anims=\(found.count)")
            frames = 0
            let line = found.filter { !$0.contains("CAMatch") }.sorted().joined(separator: " | ")
            if line != last {
                log("finite: \(line.isEmpty ? "none" : line)")
                last = line
            }
        }

        private static func walk(_ layer: CALayer, window: String, now: CFTimeInterval, into found: inout [String]) {
            if let keys = layer.animationKeys(), !keys.isEmpty {
                let owner =
                    layer.delegate.map { String(describing: type(of: $0)) } ?? String(describing: type(of: layer))
                for key in keys {
                    guard let anim = layer.animation(forKey: key) else { continue }
                    var text = "\(window)/\(owner) \(key) \(type(of: anim)) d=\(anim.duration) r=\(anim.repeatCount)"
                    if let basic = anim as? CABasicAnimation { text += " kp=\(basic.keyPath ?? "-")" }
                    if anim.isRemovedOnCompletion == false { text += " keep" }
                    text += " age=\(String(format: "%.1f", now - layer.convertTime(anim.beginTime, to: nil)))"
                    found.append(text)
                }
            }
            for sub in layer.sublayers ?? [] { walk(sub, window: window, now: now, into: &found) }
        }
    }
#endif
