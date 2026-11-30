import AVFoundation
import KlassikEngine

extension LabPadding {
    /// Reads only the two windows from the complete cached file, at its native sample rate.
    static func inspect(_ url: URL, suffix: String) throws -> Input {
        let file = try AVAudioFile(forReading: url)
        let format = GaplessGate.Format(suffix: suffix)
        var evidence = GaplessGate.Evidence(format: format)
        var range = 0..<file.length
        if format == .mp3 {
            let data = try Data(contentsOf: url, options: .mappedIfSafe)
            evidence.mp3Header = MP3GaplessInfo.parse(data)
            evidence.iTunesSMPB = MP3GaplessInfo.iTunesSMPB(in: data)
            if let header = evidence.mp3Header, header.encoderDelay > 0 || header.padding > 0 {
                range = header.playableRange(decodedLength: file.length)
            } else if let tag = evidence.iTunesSMPB {
                range = tag.playableRange(decodedLength: file.length)
            }
        }
        // Only MP3 is part of this experiment. Other formats retain their engine path.
        let gate = format == .m4a ? GaplessGate.skip(.unsupportedFormat) : GaplessGate.evaluate(evidence)
        let rate = file.processingFormat.sampleRate
        var result = Input(
            gate: gate, range: range, sampleRate: rate,
            channels: Int(file.processingFormat.channelCount), scan: nil)
        guard gate == .workaround else { return result }
        let count = min(file.length, Int64((settings.windowMs / 1000 * rate).rounded()))
        guard count > 0 else { return result }
        let head = try samples(file, at: 0, count: AVAudioFrameCount(count))
        let tail = try samples(file, at: file.length - count, count: AVAudioFrameCount(count))
        result.scan = StoredScan(
            settings: settings, sampleRate: rate,
            head: PaddingDetector.scanHead(head, sampleRate: rate, settings: settings),
            tail: PaddingDetector.scanTail(tail, sampleRate: rate, settings: settings))
        return result
    }

    private static func samples(_ file: AVAudioFile, at offset: Int64, count: AVAudioFrameCount) throws -> [[Float]] {
        file.framePosition = offset
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: count) else {
            throw CocoaError(.fileReadUnknown)
        }
        try file.read(into: buffer, frameCount: count)
        guard buffer.frameLength == count, let channels = buffer.floatChannelData else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return (0..<Int(buffer.format.channelCount)).map {
            Array(UnsafeBufferPointer(start: channels[$0], count: Int(buffer.frameLength)))
        }
    }
}
