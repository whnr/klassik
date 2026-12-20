import AVFoundation
import Testing

@testable import KlassikEngine

/// The audio of a stream that waits off the node. The buffers count their frames, so every lost or moved frame shows.
struct HeldAudioTests {
    private func buffer(_ range: Range<Int>) throws -> AVAudioPCMBuffer {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2))
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(range.count)))
        buffer.frameLength = buffer.frameCapacity
        let channels = try #require(buffer.floatChannelData)
        for (index, value) in range.enumerated() {
            channels[0][index] = Float(value)
            channels[1][index] = Float(-value)
        }
        return buffer
    }

    private func held(_ ranges: [Range<Int>], reserve: Int = 0) throws -> HeldAudio {
        var held = HeldAudio(reserve: reserve)
        for range in ranges { held.append(try buffer(range)) }
        return held
    }

    private func floats(_ range: Range<Int>) -> [[Float]] { [range.map { Float($0) }, range.map { Float(-$0) }] }

    @Test func withoutAReserveOnlyTheLatestBufferWaits() throws {
        var held = try self.held([0..<10])
        #expect(held.release() == nil)
        held.append(try buffer(10..<20))
        #expect(held.release()?.frameLength == 10)
        #expect(held.release() == nil)
        #expect(held.head(99) == floats(10..<20))
    }

    @Test func theReserveStaysBehindAReleasedBuffer() throws {
        var held = try self.held([0..<10, 10..<13], reserve: 5)
        #expect(held.release() == nil)
        held.append(try buffer(13..<15))
        #expect(held.release()?.frameLength == 10)
        #expect(held.frames == 5)
    }

    @Test func theEdgesReachAcrossBuffers() throws {
        let held = try self.held([0..<4, 4..<6, 6..<12])
        #expect(held.head(5) == floats(0..<5))
        #expect(held.tail(7) == floats(5..<12))
        #expect(held.tail(99) == floats(0..<12))
    }

    @Test(arguments: [(0, 0), (3, 2), (4, 6), (5, 7)]) func theCutsRemoveOnlyTheEdges(head: Int, tail: Int) throws {
        var held = try self.held([0..<4, 4..<8, 8..<14])
        held.cutHead(head)
        held.cutTail(tail)
        #expect(held.frames == 14 - head - tail)
        #expect(held.head(99) == floats(head..<(14 - tail)))
        #expect(held.drain().allSatisfy { $0.frameLength > 0 })
        #expect(held.isEmpty)
    }
}
