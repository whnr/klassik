import AVFoundation

/// The parts of `AVAudioTime` that decide whether a position can be read. AVFAudio gives no invalid time on demand, so
/// a test brings its own.
protocol RenderTime {
    var isSampleTimeValid: Bool { get }
    var isHostTimeValid: Bool { get }
    var sampleTime: Int64 { get }
}

extension AVAudioTime: RenderTime {}

/// The sample time of `time` after `convert`, or nil when either side holds no usable value. `convert` never gets a
/// time that holds neither a sample time nor a host time: `playerTime(forNodeTime:)` raises an exception for it, which
/// Swift cannot catch.
func convertedSampleTime<Time: RenderTime>(of time: Time?, by convert: (Time) -> Time?) -> Int64? {
    guard let time, time.isSampleTimeValid || time.isHostTimeValid,
        let converted = convert(time), converted.isSampleTimeValid
    else {
        return nil
    }
    return converted.sampleTime
}

extension AVAudioPlayerNode {
    /// The frame that the node plays, or nil while it has no usable render time.
    var playedSampleTime: Int64? {
        convertedSampleTime(of: lastRenderTime) { playerTime(forNodeTime: $0) }
    }
}
