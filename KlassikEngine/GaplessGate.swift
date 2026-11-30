import Foundation

/// Decides whether the padding workaround may look at a track at all. A track with gapless data, or in a format
/// without encoder padding, plays on the existing path: no scan, no cut, no stored result.
public enum GaplessGate: Equatable, Sendable {
    /// The track has no gapless information: the detector may scan it.
    case workaround
    case skip(Reason)

    public enum Reason: String, Equatable, Sendable, Codable {
        /// LAME or Xing delay and padding.
        case encoderHeader
        /// The ID3 `iTunSMPB` tag of an MP3 file.
        case iTunesSMPB
        /// The `iTunSMPB` tag or the edit list of an M4A file.
        case m4aTrim
        /// Lossless formats have no encoder padding.
        case lossless
        case unsupportedFormat
    }

    public enum Format: Equatable, Sendable {
        case mp3, m4a, lossless, other

        public init(suffix: String) {
            switch suffix.lowercased() {
            case "mp3": self = .mp3
            case "m4a", "aac", "mp4": self = .m4a
            case "flac", "wav", "aif", "aiff", "alac", "ape", "wv": self = .lossless
            default: self = .other
            }
        }
    }

    /// What the parsers found in the file.
    public struct Evidence: Sendable {
        public var format: Format
        public var mp3Header: MP3GaplessInfo?
        public var iTunesSMPB: ITunesSMPB?
        public var m4aInfo: M4AGaplessInfo?

        public init(
            format: Format, mp3Header: MP3GaplessInfo? = nil, iTunesSMPB: ITunesSMPB? = nil,
            m4aInfo: M4AGaplessInfo? = nil
        ) {
            self.format = format
            self.mp3Header = mp3Header
            self.iTunesSMPB = iTunesSMPB
            self.m4aInfo = m4aInfo
        }
    }

    public static func evaluate(_ evidence: Evidence) -> GaplessGate {
        switch evidence.format {
        case .lossless: return .skip(.lossless)
        case .other: return .skip(.unsupportedFormat)
        case .mp3, .m4a: break
        }
        // A Xing frame without the LAME extension reads as zero delay and padding. That is no gapless data.
        if let header = evidence.mp3Header, header.encoderDelay > 0 || header.padding > 0 {
            return .skip(.encoderHeader)
        }
        if let smpb = evidence.iTunesSMPB, smpb.isConsistent { return .skip(.iTunesSMPB) }
        if evidence.m4aInfo != nil { return .skip(.m4aTrim) }
        return .workaround
    }
}
