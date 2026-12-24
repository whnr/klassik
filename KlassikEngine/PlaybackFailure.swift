import Foundation

/// A format that iOS cannot decode.
public enum UnsupportedFormat: Equatable, Sendable, CaseIterable {
    case opus
    case ogg
}

/// Why playback cannot go on, as a kind. The engine holds no catalog, so the host words each kind in its language.
public enum PlaybackFailure: Error, Equatable, Sendable {
    case unsupportedFormat(UnsupportedFormat)
    case transfer(TrackTransfer.Failure)
    /// The decoded audio has a format that the graph cannot take.
    case unplayableFormat
    case noAudioBuffer
    case undecodable
    /// The stream ended before the declared length of the track.
    case endedEarly
    /// The file gave fewer frames than it declares.
    case readingEnded(after: Int64, of: Int64)
    /// An error of iOS or of the host. Its owner already worded it.
    case other(String)

    /// Names any error that ends playback.
    public init(_ error: any Error) {
        switch error {
        case let failure as PlaybackFailure: self = failure
        case let failure as TrackTransfer.Failure: self = .transfer(failure)
        case let failure as PCMReader.Failure:
            switch failure {
            case .format: self = .unplayableFormat
            case .allocation: self = .noAudioBuffer
            case .prematureEnd(let expected, let actual): self = .readingEnded(after: actual, of: expected)
            }
        case let failure as StreamDecoder.Failure:
            switch failure {
            case .unsupported, .unknownLength, .status: self = .undecodable
            case .allocation: self = .noAudioBuffer
            case .prematureEnd: self = .endedEarly
            }
        case let failure as PartialAudioFile.Failure:
            switch failure {
            case .storage, .full: self = .transfer(.storage)
            case .invalidRange, .incomplete: self = .transfer(.invalidRead)
            }
        default: self = .other(error.localizedDescription)
        }
    }
}
