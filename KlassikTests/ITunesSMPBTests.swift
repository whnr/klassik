import Foundation
import Testing

@testable import KlassikEngine

struct ITunesSMPBTests {
    static let text = " 00000000 00000240 000002F3 0000000000020B8D 00000000 00000000"

    /// An ID3v2.4 tag with one frame. `body` is the frame content after the 10-byte frame header.
    static func tag(frame id: String, body: [UInt8], version: UInt8 = 4) -> [UInt8] {
        let size = body.count
        let frameSize: [UInt8] =
            version == 4
            ? [21, 14, 7, 0].map { UInt8(size >> $0 & 0x7F) }
            : [24, 16, 8, 0].map { UInt8(size >> $0 & 0xFF) }
        let frame = Array(id.utf8) + frameSize + [0, 0] + body
        let total = frame.count
        let syncsafe = [21, 14, 7, 0].map { UInt8(total >> $0 & 0x7F) }
        return [0x49, 0x44, 0x33, version, 0, 0] + syncsafe + frame
    }

    static func comment(encoding: UInt8 = 3, text: String = text) -> [UInt8] {
        [encoding] + Array("eng".utf8) + Array("iTunSMPB".utf8) + [0] + Array(text.utf8)
    }

    @Test func readsCommentFrame() {
        let tag = Self.tag(frame: "COMM", body: Self.comment())
        #expect(ITunesSMPB.parse(tag: tag) == ITunesSMPB(delay: 576, padding: 755, count: 134_029))
    }

    @Test func readsCommentFrameOfVersion23() {
        let tag = Self.tag(frame: "COMM", body: Self.comment(encoding: 0), version: 3)
        #expect(ITunesSMPB.parse(tag: tag)?.delay == 576)
    }

    @Test func readsUserTextFrame() {
        let body: [UInt8] = [3] + Array("iTunSMPB".utf8) + [0] + Array(Self.text.utf8)
        #expect(ITunesSMPB.parse(tag: Self.tag(frame: "TXXX", body: body))?.padding == 755)
    }

    @Test func readsUTF16Comment() {
        let units = Array(("iTunSMPB\0" + Self.text).utf16)
        var bytes: [UInt8] = [0xFF, 0xFE]
        for unit in units { bytes += [UInt8(unit & 0xFF), UInt8(unit >> 8)] }
        let body: [UInt8] = [1] + Array("eng".utf8) + bytes
        #expect(ITunesSMPB.parse(tag: Self.tag(frame: "COMM", body: body))?.count == 134_029)
    }

    /// Mutagen 1.47 output of `ID3().add(COMM(encoding=1, lang="eng", desc="iTunSMPB", text=...))`, saved as v2.3.
    /// The description and the text each start with their own UTF-16 BOM.
    static let mutagenComment =
        "4944330300000000007c434f4d4d00000072000001656e67fffe6900540075006e0053004d00500042000000fffe3000300030"
        + "0030003000300030003000200030003000300030003000320034003000200030003000300030003000320046003300200030"
        + "003000300030003000300030003000300030003000320030004200380044000000"

    @Test func readsUTF16CommentWithASecondByteOrderMark() throws {
        let hex = Array(Self.mutagenComment)
        let tag = try stride(from: 0, to: hex.count, by: 2).map {
            try #require(UInt8(String(hex[$0...$0 + 1]), radix: 16))
        }
        #expect(ITunesSMPB.parse(tag: tag) == ITunesSMPB(delay: 576, padding: 755, count: 134_029))
    }

    /// A stream supplies the tag in parts, and a large picture must not enter a rolling window.
    @Test func skipsAPictureWithoutReadingIt() {
        func frame(_ id: String, _ body: [UInt8]) -> [UInt8] { Array(Self.tag(frame: id, body: body).dropFirst(10)) }
        let picture = [UInt8](repeating: 7, count: 100_000)
        let tag =
            Self.tag(frame: "TIT2", body: [3, 65]) + frame("APIC", picture) + frame("COMM", Self.comment())
        var longest = 0
        let found = ITunesSMPB.parse(tagLength: tag.count) { offset, count in
            longest = max(longest, count)
            return Array(tag[offset..<offset + count])
        }
        #expect(found?.delay == 576)
        #expect(longest < 1000)
    }

    @Test func ignoresOtherComment() {
        let other: [UInt8] = [3] + Array("eng".utf8) + [0] + Array("hello".utf8)
        #expect(ITunesSMPB.parse(tag: Self.tag(frame: "COMM", body: other)) == nil)
    }

    @Test func ignoresTagWithoutFrames() {
        #expect(ITunesSMPB.parse(tag: [0x49, 0x44, 0x33, 4, 0, 0, 0, 0, 0, 0]) == nil)
        #expect(ITunesSMPB.parse(tag: []) == nil)
    }

    @Test func ignoresTruncatedFrame() {
        var tag = Self.tag(frame: "COMM", body: Self.comment())
        tag.removeLast(20)
        #expect(ITunesSMPB.parse(tag: tag) == nil)
    }

    @Test func ignoresShortField() {
        let tag = Self.tag(frame: "COMM", body: Self.comment(text: " 00000000 00000240"))
        #expect(ITunesSMPB.parse(tag: tag) == nil)
    }

    @Test func ignoresInconsistentCounts() {
        #expect(ITunesSMPB(delay: -1, padding: 0, count: 100).isConsistent == false)
        #expect(ITunesSMPB(delay: 576, padding: 755, count: 0).isConsistent == false)
        #expect(ITunesSMPB(delay: 576, padding: 755, count: 134_029).isConsistent)
    }

    @Test func cutsOnlyEncoderPrimingWhenDecoderPreservesFrameCount() {
        let smpb = ITunesSMPB(delay: 576, padding: 800, count: 100_000)
        #expect(smpb.playableRange(decodedLength: 101_376) == 576..<100_576)
    }

    @Test func keepsEncoderPrimingWhenDecoderRemovedItsOwnDelay() {
        let smpb = ITunesSMPB(delay: 576, padding: 800, count: 100_000)
        #expect(smpb.playableRange(decodedLength: 100_847) == 576..<100_576)
    }

    @Test func keepsAlreadyTrimmedAudio() {
        let smpb = ITunesSMPB(delay: 576, padding: 800, count: 100_000)
        #expect(smpb.playableRange(decodedLength: 100_000) == 0..<100_000)
    }

    @Test func keepsEverythingWhenLengthMatchesNeither() {
        let smpb = ITunesSMPB(delay: 576, padding: 800, count: 100_000)
        for length: Int64 in [90_000, 101_000, 102_000] {
            #expect(smpb.playableRange(decodedLength: length) == 0..<length)
        }
    }

    @Test func rejectsOverflowingCounts() throws {
        let tag = Self.tag(
            frame: "COMM", body: Self.comment(text: "00000000 00000240 000002F3 7FFFFFFFFFFFFFFF"))
        let smpb = try #require(ITunesSMPB.parse(tag: tag))
        #expect(!smpb.isConsistent)
        #expect(smpb.playableRange(decodedLength: 5_000) == 0..<5_000)
        let overflowingDelay = ITunesSMPB(delay: .max, padding: 1, count: 1)
        #expect(!overflowingDelay.isConsistent)
        #expect(overflowingDelay.playableRange(decodedLength: 5_000) == 0..<5_000)
    }

    @Test func keepsEverythingWhenTheTagIsInconsistent() {
        let smpb = ITunesSMPB(delay: 576, padding: 800, count: 0)
        #expect(smpb.playableRange(decodedLength: 5_000) == 0..<5_000)
    }

    @Test func readsTheTagFromAWholeFile() {
        let tag = Self.tag(frame: "COMM", body: Self.comment())
        let file = Data(tag + [0xFF, 0xFB, 0x50, 0xC0] + Array(repeating: 0, count: 100))
        #expect(MP3GaplessInfo.iTunesSMPB(in: file)?.delay == 576)
        #expect(MP3GaplessInfo.iTunesSMPB(in: Data(Array(repeating: 0, count: 50))) == nil)
    }
}
