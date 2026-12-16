import AVFoundation
import Testing

@testable import KlassikEngine

/// The pump of the test engine renders offline. A pass that the engine cannot do now is tried again a few times;
/// any other status that is not a success ends the pump.
struct PumpRetryTests {
    @Test func aSuccessAdvancesByTheRequestedFrames() {
        var retry = PumpRetry()
        #expect(retry.step(after: .success, requested: 1_024, moved: 1_024) == .advance(1_024))
    }

    @Test func aRefusedPassIsTriedAgainUpToTheLimit() {
        var retry = PumpRetry()
        for _ in 0..<PumpRetry.limit {
            #expect(retry.step(after: .cannotDoInCurrentContext, requested: 1_024, moved: 0) == .retry)
        }
        let rawValue = AVAudioEngineManualRenderingStatus.cannotDoInCurrentContext.rawValue
        #expect(
            retry.step(after: .cannotDoInCurrentContext, requested: 1_024, moved: 0)
                == .fail("Offline render ended with status \(rawValue) after \(PumpRetry.limit) retries"))
    }

    @Test func aSuccessStartsTheCountAgain() {
        var retry = PumpRetry()
        for _ in 0..<PumpRetry.limit { _ = retry.step(after: .cannotDoInCurrentContext, requested: 1_024, moved: 0) }
        #expect(retry.step(after: .success, requested: 1_024, moved: 1_024) == .advance(1_024))
        #expect(retry.step(after: .cannotDoInCurrentContext, requested: 1_024, moved: 0) == .retry)
    }

    /// A refused pass that moved the engine clock rendered the node's audio. A retry of the same frames would render
    /// silence in their place, and the next buffer would play that much late.
    @Test func aRefusedPassThatRenderedAdvancesByTheFramesItRendered() {
        var retry = PumpRetry()
        #expect(retry.step(after: .cannotDoInCurrentContext, requested: 765, moved: 765) == .advance(765))
        #expect(retry.refused == 1)
        #expect(retry.rendered == 1)
    }

    @Test func theCountsNameEveryRefusedPass() {
        var retry = PumpRetry()
        _ = retry.step(after: .cannotDoInCurrentContext, requested: 1_024, moved: 0)
        _ = retry.step(after: .success, requested: 1_024, moved: 1_024)
        _ = retry.step(after: .cannotDoInCurrentContext, requested: 512, moved: 512)
        #expect(retry.refused == 2)
        #expect(retry.rendered == 1)
    }

    @Test(arguments: [AVAudioEngineManualRenderingStatus.error, .insufficientDataFromInputNode])
    func anyOtherStatusFailsAtOnce(status: AVAudioEngineManualRenderingStatus) {
        var retry = PumpRetry()
        #expect(
            retry.step(after: status, requested: 1_024, moved: 0)
                == .fail("Offline render ended with status \(status.rawValue)"))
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
        #expect(retry.step(after: .cannotDoInCurrentContext, requested: 512, moved: 0) == .retry)
        #expect(tail.frames(waiting: 0, decoding: false, playing: true, block: 512) == 512)
        #expect(retry.step(after: .success, requested: 512, moved: 512) == .advance(512))
        tail.advanced(after: 0)
        #expect(tail.frames(waiting: 0, decoding: false, playing: true, block: 512) == 0)
    }

    @Test func noTailWhileTheDecoderRunsOrTheNodeStands() {
        let tail = PumpTail()
        #expect(tail.frames(waiting: 0, decoding: true, playing: true, block: 512) == 0)
        #expect(tail.frames(waiting: 0, decoding: false, playing: false, block: 512) == 0)
    }
}
