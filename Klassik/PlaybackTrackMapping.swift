import Foundation
import KlassikEngine

extension Song {
    /// What the playback engine reads of this track.
    var playbackTrack: PlaybackTrack {
        PlaybackTrack(
            id: id, duration: duration, suffix: suffix, bitRate: bitRate, samplingRate: samplingRate,
            bitDepth: bitDepth, channelCount: channelCount,
            replayGain: replayGain.map {
                PlaybackTrack.ReplayGain(
                    trackGain: $0.trackGain, albumGain: $0.albumGain, trackPeak: $0.trackPeak,
                    albumPeak: $0.albumPeak, fallbackGain: $0.fallbackGain)
            })
    }
}

extension WorkIndex.Recording {
    /// The tracks that play at one level with a movement. A recording is one work, so all its tracks do. A whole
    /// album holds several works: its tracks that name the same work do, and the tracks without a work tag do.
    func levelGroup(of movement: Int) -> [PlaybackTrack] {
        guard isAlbum, songs.indices.contains(movement) else { return songs.map(\.playbackTrack) }
        let key = Self.levelKey(songs[movement])
        return songs.filter { Self.levelKey($0) == key }.map(\.playbackTrack)
    }

    private static func levelKey(_ song: Song) -> String {
        song.works?.first == nil ? "" : WorkIndex.workKey(song)
    }

    /// True when the track `head` directly follows the track `tail` in this recording and the two belong together:
    /// both name one work, or their numbers follow each other on a whole album. A server can give one album several
    /// IDs, so a whole album vouches for the album itself. Missing metadata proves nothing.
    func joins(_ tail: String, _ head: String) -> Bool {
        zip(songs, songs.dropFirst()).contains { first, second in
            first.id == tail && second.id == head
                && (first.sharesWorkTag(with: second) || isAlbum && first.isNumberedBefore(second))
        }
    }
}

extension Song {
    /// True when `next` is the following track of the same disc of the same album.
    func precedesOnAlbum(_ next: Song) -> Bool {
        albumKey == next.albumKey && isNumberedBefore(next)
    }

    /// True when the track number of `next` follows this one on the same disc number.
    fileprivate func isNumberedBefore(_ next: Song) -> Bool {
        guard discNumber == next.discNumber, let track, let following = next.track else { return false }
        return following == track + 1
    }

    fileprivate func sharesWorkTag(with other: Song) -> Bool {
        works?.first != nil && other.works?.first != nil && WorkIndex.workKey(self) == WorkIndex.workKey(other)
    }
}

/// Names the server failures that the engine cannot know: the app's own errors.
struct AppFailureMapper: PlaybackFailureMapper {
    func serverFailure(for error: any Error) -> PlaybackServerFailure? {
        // A load that ends must name a cause. A cancelled request is no fault of the device, so it pauses without
        // an error text.
        if (error as? URLError)?.code == .cancelled { return .unreachable }
        return switch ServerTrouble(error) {
        case .unreachable: .unreachable
        case .refused: .refused
        case nil: nil
        }
    }
}
