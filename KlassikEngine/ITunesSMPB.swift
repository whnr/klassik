import Foundation

/// The `iTunSMPB` gapless tag: encoder delay, final padding and the samples of the recording.
/// iTunes writes it into an ID3 comment of an MP3 file, and remuxers write it as a user text frame.
public struct ITunesSMPB: Equatable, Sendable {
    public var delay: Int64
    public var padding: Int64
    public var count: Int64

    public init(delay: Int64, padding: Int64, count: Int64) {
        self.delay = delay
        self.padding = padding
        self.count = count
    }

    /// Apple's decoder removes this many samples of its own delay before the app sees the first frame.
    static let decoderDelay: Int64 = 529

    /// Invalid or overflowing encoder counts supply no gapless data.
    public var isConsistent: Bool { encodedLength != nil }

    private var encodedLength: Int64? {
        guard delay >= 0, padding >= 0, count > 0 else { return nil }
        let (end, endOverflow) = delay.addingReportingOverflow(count)
        let (total, totalOverflow) = end.addingReportingOverflow(padding)
        return endOverflow || totalOverflow ? nil : total
    }

    /// Encoder counts exclude decoder delay. Apple's decoder removes its own delay independently of these counts.
    /// Native decoding can preserve the encoded frame count or shorten it by decoder delay.
    /// Unknown lengths keep every frame, including files whose decoder already applied the complete tag.
    public func playableRange(decodedLength: Int64) -> Range<Int64> {
        let whole = 0..<max(0, decodedLength)
        guard let total = encodedLength else { return whole }
        guard
            decodedLength == total
                || (total >= Self.decoderDelay && decodedLength == total - Self.decoderDelay)
        else { return whole }
        let (end, overflow) = delay.addingReportingOverflow(count)
        guard !overflow, end <= decodedLength else { return whole }
        return delay..<end
    }

    /// Reads the tag from the bytes of an ID3v2.3 or v2.4 tag, or nil when it holds none or a field is short.
    public static func parse(tag: [UInt8]) -> ITunesSMPB? {
        guard tag.count >= 10, tag[0..<3] == [0x49, 0x44, 0x33], tag[3] == 3 || tag[3] == 4 else { return nil }
        let isV24 = tag[3] == 4
        var offset = 10
        // An extended header sits before the first frame of a v2.4 tag.
        if tag[5] & 0x40 != 0, tag.count >= 14 {
            let size = number(tag[10..<14], syncsafe: isV24)
            offset += isV24 ? size : size + 4
        }
        while offset + 10 <= tag.count {
            let id = String(decoding: tag[offset..<offset + 4], as: UTF8.self)
            let size = number(tag[offset + 4..<offset + 8], syncsafe: isV24)
            guard size > 0, offset + 10 + size <= tag.count, id.first != "\0" else { return nil }
            if id == "COMM" || id == "TXXX", let found = fields(of: tag[offset + 10..<offset + 10 + size], id: id) {
                return found
            }
            offset += 10 + size
        }
        return nil
    }

    /// A frame size: four bytes, 7 bits each in a v2.4 tag and 8 bits each in a v2.3 tag.
    private static func number(_ bytes: ArraySlice<UInt8>, syncsafe: Bool) -> Int {
        var value = 0
        for byte in bytes { value = syncsafe ? value << 7 | Int(byte & 0x7F) : value << 8 | Int(byte) }
        return value
    }

    private static func fields(of body: ArraySlice<UInt8>, id: String) -> ITunesSMPB? {
        guard let encoding = body.first else { return nil }
        // COMM has a three-byte language before the description. TXXX has none.
        let text = body.dropFirst(id == "COMM" ? 4 : 1)
        let string: String?
        switch encoding {
        case 1: string = String(data: Data(text), encoding: .utf16)
        case 2: string = String(data: Data(text), encoding: .utf16BigEndian)
        case 3: string = String(data: Data(text), encoding: .utf8)
        default: string = String(data: Data(text), encoding: .isoLatin1)
        }
        guard let string, let name = string.range(of: "iTunSMPB") else { return nil }
        // A UTF-16 frame can start its text with a second byte order mark, which decodes to U+FEFF.
        let values = string[name.upperBound...]
            .split(whereSeparator: { $0.isWhitespace || $0 == "\0" || $0 == "\u{FEFF}" })
            .compactMap { Int64($0, radix: 16) }
        // Reserved field, delay, padding, count.
        guard values.count >= 4 else { return nil }
        return ITunesSMPB(delay: values[1], padding: values[2], count: values[3])
    }
}

extension MP3GaplessInfo {
    /// Reads `iTunSMPB` from the ID3v2 tag at the start of an MP3 file. `data` must hold the whole tag.
    public static func iTunesSMPB(in data: Data) -> ITunesSMPB? {
        let size = id3Size([UInt8](data.prefix(10)))
        guard size > 0, data.count >= size else { return nil }
        return ITunesSMPB.parse(tag: [UInt8](data.prefix(size)))
    }
}
