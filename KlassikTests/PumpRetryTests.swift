import AVFoundation
import Testing

@testable import KlassikEngine

/// The pump of the test engine renders offline. A pass that the engine cannot do now is tried again a few times;
/// any other status that is not a success ends the pump.
struct PumpRetryTests {
    @Test func aSuccessAdvances() {
        var retry = PumpRetry()
        #expect(retry.step(after: .success) == .advance)
    }

    @Test func aRefusedPassIsTriedAgainUpToTheLimit() {
        var retry = PumpRetry()
        for _ in 0..<PumpRetry.limit {
            #expect(retry.step(after: .cannotDoInCurrentContext) == .retry)
        }
        let rawValue = AVAudioEngineManualRenderingStatus.cannotDoInCurrentContext.rawValue
        #expect(
            retry.step(after: .cannotDoInCurrentContext)
                == .fail("Offline render ended with status \(rawValue) after \(PumpRetry.limit) retries"))
    }

    @Test func aSuccessStartsTheCountAgain() {
        var retry = PumpRetry()
        for _ in 0..<PumpRetry.limit { _ = retry.step(after: .cannotDoInCurrentContext) }
        #expect(retry.step(after: .success) == .advance)
        #expect(retry.step(after: .cannotDoInCurrentContext) == .retry)
    }

    @Test(arguments: [AVAudioEngineManualRenderingStatus.error, .insufficientDataFromInputNode])
    func anyOtherStatusFailsAtOnce(status: AVAudioEngineManualRenderingStatus) {
        var retry = PumpRetry()
        #expect(retry.step(after: status) == .fail("Offline render ended with status \(status.rawValue)"))
    }
}

/// The silent block after the final audio lets the node report the end of its last buffer.
struct PumpTailTests {
    @Test func queuedAudioRendersAsItIs() {
        let tail = PumpTail()
        #expect(tail.frames(waiting: 300, decoding: false, playing: true, block: 512) == 300)
    }

    @Test func aRefusedTailPassIsSetUpAgain() {
        var tail = PumpTail()
        #expect(tail.frames(waiting: 0, decoding: false, playing: true, block: 512) == 512)
        var retry = PumpRetry()
        #expect(retry.step(after: .cannotDoInCurrentContext) == .retry)
        #expect(tail.frames(waiting: 0, decoding: false, playing: true, block: 512) == 512)
        #expect(retry.step(after: .success) == .advance)
        tail.advanced(after: 0)
        #expect(tail.frames(waiting: 0, decoding: false, playing: true, block: 512) == 0)
    }

    @Test func noTailWhileTheDecoderRunsOrTheNodeStands() {
        let tail = PumpTail()
        #expect(tail.frames(waiting: 0, decoding: true, playing: true, block: 512) == 0)
        #expect(tail.frames(waiting: 0, decoding: false, playing: false, block: 512) == 0)
    }
}
