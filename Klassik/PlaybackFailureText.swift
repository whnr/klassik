import Foundation
import KlassikEngine

extension UnsupportedFormat {
    /// The words for the listener, in the app language.
    var text: String {
        switch self {
        case .opus: L("Opus is not supported on iOS.")
        case .ogg: L("Ogg is not supported on iOS.")
        }
    }
}

extension PlaybackFailure {
    /// The words for the listener, in the app language.
    var text: String {
        switch self {
        case .unsupportedFormat(let format): format.text
        case .transfer(let failure): failure.text
        case .unplayableFormat: L("The audio format cannot be played.")
        case .noAudioBuffer: L("This iPhone cannot allocate an audio buffer.")
        case .undecodable: L("This iPhone could not decode the track.")
        case .endedEarly: L("The track ended before its declared length.")
        case .readingEnded(let actual, let expected):
            L("Audio reading ended after \(actual) of \(expected) frames.")
        case .other(let text): text
        }
    }
}

extension TrackTransfer.Failure {
    /// The words for the listener, in the app language. Storage failures are the listener's to fix, so they name
    /// Local Storage (ADR 0060).
    var text: String {
        switch self {
        case .storage: L("The device could not store this track. Free some space and play again.")
        case .exceedsStorage: L("This track is larger than the Music limit. Raise the limit in Local Storage.")
        // Playback meets this only when a rolling window cannot serve a decoder that needs the whole file.
        case .requiresCompleteFile:
            L("This track must load whole, and it is larger than the Music limit. Raise the limit in Local Storage.")
        case .timedOut, .truncated: L("The server stopped sending this track.")
        case .http(let status): L("The server answered with HTTP \(status).")
        case .cancelled: L("Loading this track stopped.")
        case .invalidRead: L("This iPhone could not read the track.")
        }
    }
}
