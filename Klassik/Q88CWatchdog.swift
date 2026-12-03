import Darwin
import Foundation
import MachO

#if DEBUG
    // [DEBUG-q88c] Samples the main thread when it is late. Never merged.
    nonisolated(unsafe) private var q88cFrames = UnsafeMutablePointer<UnsafeMutableRawPointer?>.allocate(capacity: 128)
    nonisolated(unsafe) private var q88cBeat = 0
    nonisolated(unsafe) private var q88cMain: pthread_t?

    enum Q88CWatchdog {
        static func start() {
            q88cMain = pthread_self()
            signal(
                SIGUSR1,
                { _ in
                    let count = backtrace(q88cFrames, 128)
                    let head: StaticString = "[DEBUG-q88c] main stack\n"
                    _ = write(1, head.utf8Start, head.utf8CodeUnitCount)
                    backtrace_symbols_fd(q88cFrames, count, 1)
                    let tail: StaticString = "[DEBUG-q88c] end stack\n"
                    _ = write(1, tail.utf8Start, tail.utf8CodeUnitCount)
                })
            let header = _dyld_get_image_header(0).map { UInt(bitPattern: $0) } ?? 0
            print(
                "[DEBUG-q88c] image Klassik at 0x\(String(header, radix: 16)) slide \(_dyld_get_image_vmaddr_slide(0))")
            let thread = Thread {
                var seen = -1
                var late = 0
                while true {
                    usleep(50_000)
                    DispatchQueue.main.async { q88cBeat &+= 1 }
                    let beat = q88cBeat
                    if beat == seen {
                        late += 1
                        // 250 ms late, then every 250 ms while it stays late.
                        if late % 5 == 0, let main = q88cMain {
                            let stamp = Date().formatted(.iso8601.time(includingFractionalSeconds: true))
                            print("[DEBUG-q88c] \(stamp) main late \(late * 50) ms")
                            pthread_kill(main, SIGUSR1)
                        }
                    } else {
                        seen = beat
                        late = 0
                    }
                }
            }
            thread.qualityOfService = .userInteractive
            thread.start()
        }
    }
#endif
