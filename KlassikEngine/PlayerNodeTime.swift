import AVFoundation

extension AVAudioPlayerNode {
    /// The frame that the node plays, or nil while it has no usable render time. `playerTime(forNodeTime:)` raises an
    /// exception, which Swift cannot catch, for a time that holds neither a sample time nor a host time.
    var playedSampleTime: Int64? {
        guard let time = lastRenderTime, time.isSampleTimeValid || time.isHostTimeValid else { return nil }
        return playerTime(forNodeTime: time)?.sampleTime
    }
}
