import Foundation
import Testing

@testable import Klassik
@testable import KlassikEngine

/// The engine names a failure as a kind, and the app words it in its language.
struct PlaybackFailureTests {
    @Test func theEngineNamesItsErrors() {
        let named: [(any Error, PlaybackFailure)] = [
            (PlaybackFailure.unsupportedFormat(.ogg), .unsupportedFormat(.ogg)),
            (TrackTransfer.Failure.exceedsStorage, .transfer(.exceedsStorage)),
            (PCMReader.Failure.format, .unplayableFormat),
            (PCMReader.Failure.allocation, .noAudioBuffer),
            (PCMReader.Failure.prematureEnd(expected: 10, actual: 4), .readingEnded(after: 4, of: 10)),
            (StreamDecoder.Failure.unsupported, .undecodable),
            (StreamDecoder.Failure.unknownLength, .undecodable),
            (StreamDecoder.Failure.status(-1), .undecodable),
            (StreamDecoder.Failure.allocation, .noAudioBuffer),
            (StreamDecoder.Failure.prematureEnd(expected: 2, actual: 1), .endedEarly),
            (PartialAudioFile.Failure.full, .transfer(.storage)),
            (PartialAudioFile.Failure.incomplete, .transfer(.invalidRead)),
        ]
        for (error, failure) in named { #expect(PlaybackFailure(error) == failure) }
    }

    /// The host words its own errors, and iOS words its errors in the app language.
    @Test func anErrorOfAnotherOwnerKeepsItsWords() {
        let error = TrackStore.Failure.offline
        #expect(PlaybackFailure(error).text == error.localizedDescription)
    }

    @Test func eachFailureHasItsWords() {
        let texts: [(PlaybackFailure, String)] = [
            (.unsupportedFormat(.opus), "Opus is not supported on iOS."),
            (.unsupportedFormat(.ogg), "Ogg is not supported on iOS."),
            (.unplayableFormat, "The audio format cannot be played."),
            (.noAudioBuffer, "This iPhone cannot allocate an audio buffer."),
            (.undecodable, "This iPhone could not decode the track."),
            (.endedEarly, "The track ended before its declared length."),
            (.readingEnded(after: 4, of: 10), "Audio reading ended after 4 of 10 frames."),
            (.transfer(.truncated), "The server stopped sending this track."),
            (.transfer(.timedOut), "The server stopped sending this track."),
            (.transfer(.cancelled), "Loading this track stopped."),
            (.transfer(.invalidRead), "This iPhone could not read the track."),
            (.transfer(.http(503)), "The server answered with HTTP 503."),
        ]
        for (failure, text) in texts { #expect(failure.text == text) }
    }

    @Test func eachFailureHasAGermanText() {
        let plain: [PlaybackFailure] = [
            .unsupportedFormat(.opus), .unsupportedFormat(.ogg), .unplayableFormat, .noAudioBuffer, .undecodable,
            .endedEarly, .transfer(.storage), .transfer(.exceedsStorage), .transfer(.requiresCompleteFile),
            .transfer(.timedOut), .transfer(.cancelled), .transfer(.invalidRead),
        ]
        let loc = Localization.shared
        for failure in plain {
            #expect(loc.string(String.LocalizationValue(failure.text), in: .german) != failure.text, "\(failure)")
        }
        let status = 503
        #expect(
            loc.string("The server answered with HTTP \(status).", in: .german)
                == "Der Server antwortete mit HTTP 503.")
        let (actual, expected) = (Int64(4), Int64(10))
        #expect(
            loc.string("Audio reading ended after \(actual) of \(expected) frames.", in: .german)
                == "Das Lesen der Audiodaten endete nach 4 von 10 Frames.")
    }
}
