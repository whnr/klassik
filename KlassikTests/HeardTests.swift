import Foundation
import Testing

@testable import Klassik

struct HeardTests {
    private static func recording(plays: [Int?], played: [String?] = []) -> WorkIndex.Recording {
        let songs = plays.enumerated().map { offset, count in
            Song(
                id: "s\(offset)", title: "T\(offset)", track: offset + 1, playCount: count,
                played: offset < played.count ? played[offset] : nil)
        }
        return WorkIndex.Recording(id: "r", album: "A", songs: songs)
    }

    @Test func heardNeedsMoreThanHalfTheMovements() {
        let heard: [[Int?]] = [[1, 1, nil], [2, 1, 0, 1], [1, 1, 1, nil, nil], [3]]
        let notHeard: [[Int?]] = [[1, nil, nil], [1, 1, nil, nil], [1, 1, nil, nil, nil], [nil, nil], [0]]
        for plays in heard { #expect(Self.recording(plays: plays).isHeard, "\(plays)") }
        for plays in notHeard { #expect(!Self.recording(plays: plays).isHeard, "\(plays)") }
    }

    @Test func aRecordingWithoutTracksIsNotHeard() {
        #expect(!WorkIndex.Recording(id: "r", album: "A", songs: []).isHeard)
    }

    @Test func lastHeardIsTheNewestPlayedOfTheTracks() throws {
        let recording = Self.recording(
            plays: [1, 1, 1],
            played: ["2026-03-01T10:00:00Z", "2026-05-02T08:30:00.123456789Z", "2026-04-01T00:00:00Z"])
        let expected = try #require(ISO8601DateFormatter().date(from: "2026-05-02T08:30:00Z"))
        let last = try #require(recording.lastHeard)
        #expect(abs(last.timeIntervalSince(expected)) < 1)
    }

    @Test func lastHeardIsNilWithoutPlayedDates() {
        #expect(Self.recording(plays: [1, 1]).lastHeard == nil)
        #expect(Self.recording(plays: [nil], played: ["not a date"]).lastHeard == nil)
    }

    @Test func playedDatesKeepTheServerParsingRules() {
        let stamps = [
            "2026-05-02T08:30:00Z", "2026-05-02T08:30:00.123456789Z", "2026-05-02T08:30:00.5+01:00",
            "2026-05-02T08:30:00.Z", "invalid", "2026-05-02T08:30:00.123.45Z",
        ]
        for stamp in stamps {
            let song = Song(id: "a", title: "A", played: stamp)
            let expected = try? Date(stamp.replacing(/\.\d+/, with: ""), strategy: .iso8601)
            #expect(song.lastPlayed == expected)
        }
    }

    @Test func songDecodesPlayedFromTheServer() throws {
        let json = Data(
            #"{"id":"a","title":"T","playCount":2,"played":"2026-05-02T08:30:00.5Z"}"#.utf8)
        let song = try JSONDecoder().decode(Song.self, from: json)
        #expect(song.playCount == 2)
        #expect(song.played == "2026-05-02T08:30:00.5Z")
        #expect(song.lastPlayed != nil)
    }

    @Test func songsFromAnOlderCacheStillDecode() throws {
        let song = try JSONDecoder().decode(Song.self, from: Data(#"{"id":"a","title":"T"}"#.utf8))
        #expect(song.played == nil)
        #expect(song.lastPlayed == nil)
    }
}
