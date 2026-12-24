import AVFoundation

/// The decoded audio at the end of a stream that waits off the node, in order. The last buffer of a track carries its
/// end callback, and the padding trim reads and cuts an edge before its frames reach the node.
struct HeldAudio {
    /// The frames that stay here behind every released buffer. Zero keeps only the latest buffer.
    let reserve: Int
    private var buffers: [AVAudioPCMBuffer] = []

    init(reserve: Int) { self.reserve = reserve }

    var frames: Int { buffers.reduce(0) { $0 + Int($1.frameLength) } }
    var isEmpty: Bool { buffers.isEmpty }

    mutating func append(_ buffer: AVAudioPCMBuffer) { buffers.append(buffer) }

    /// The oldest buffer, once the reserve lies after it.
    mutating func release() -> AVAudioPCMBuffer? {
        guard buffers.count > 1, let first = buffers.first, frames - Int(first.frameLength) >= reserve else {
            return nil
        }
        return buffers.removeFirst()
    }

    /// Every buffer, at the end of the track.
    mutating func drain() -> [AVAudioPCMBuffer] {
        defer { buffers = [] }
        return buffers
    }

    /// The first `count` frames of every channel, or all of them when fewer wait.
    func head(_ count: Int) -> [[Float]] { samples(from: 0, count: min(count, frames)) }

    /// The last `count` frames of every channel, or all of them when fewer wait.
    func tail(_ count: Int) -> [[Float]] {
        let count = min(count, frames)
        return samples(from: frames - count, count: count)
    }

    /// Removes frames from the start. The caller leaves at least one frame.
    mutating func cutHead(_ count: Int) {
        var left = count
        while left > 0, let first = buffers.first {
            let length = Int(first.frameLength)
            if length <= left {
                buffers.removeFirst()
                left -= length
            } else {
                // Without memory for the copy, the padding stays and the music is whole.
                if let rest = StreamDecoder.slice(first, from: AVAudioFrameCount(left)) { buffers[0] = rest }
                return
            }
        }
    }

    /// Removes frames from the end. The caller leaves at least one frame.
    mutating func cutTail(_ count: Int) {
        var left = count
        while left > 0, let last = buffers.last {
            let length = Int(last.frameLength)
            if length <= left {
                buffers.removeLast()
                left -= length
            } else {
                last.frameLength = AVAudioFrameCount(length - left)
                return
            }
        }
    }

    private func samples(from start: Int, count: Int) -> [[Float]] {
        guard let channels = buffers.first.map({ Int($0.format.channelCount) }) else { return [] }
        return (0..<channels).map { channel in
            var result: [Float] = []
            result.reserveCapacity(count)
            var offset = 0
            for buffer in buffers {
                let length = Int(buffer.frameLength)
                let range = max(start - offset, 0)..<max(min(start + count - offset, length), max(start - offset, 0))
                if !range.isEmpty, let data = buffer.floatChannelData {
                    result += UnsafeBufferPointer(start: data[channel] + range.lowerBound, count: range.count)
                }
                offset += length
            }
            return result
        }
    }
}
