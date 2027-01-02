import Foundation
import Testing

@testable import Klassik

struct ListDateOrderTests {
    private var songs: [Song] {
        var songs = SearchTests.songs
        for i in [0, 2, 4] {
            songs[i].playCount = 1
            songs[i].played = "2026-01-02T12:00:00.123456789Z"
            songs[i].created = "2026-01-02T12:00:00Z"
        }
        songs[3].playCount = 1
        songs[3].played = "invalid"
        songs[3].created = "2026-01-01T12:00:00Z"
        // Equal album titles from distinct releases must use their IDs to break ties.
        var extra = songs[4]
        extra.id = "second-suite"
        extra.albumId = "second-suite"
        songs.append(extra)
        return songs
    }

    @Test func dateOrdersMatchSortingAfterFilteringAcrossIndexChanges() {
        var changed = songs
        changed[5].playCount = 1
        changed[5].played = "2026-02-01T12:00:00Z"
        changed[5].created = "2026-02-01T12:00:00Z"
        changed[1].works = [.init(name: "A different work")]
        for snapshot in [songs, changed] {
            let index = WorkIndex(songs: snapshot)
            let filters = SearchFilters(index: index)
            for onlyUnheard in [false, true] {
                let conditions = onlyUnheard ? [Search.Condition(terms: [.neverHeard])] : []
                let listener = ListPage.Listener(
                    albums: ["Cello Suites"], isFavouriteRecording: { $0.album == "New World" })
                let albums = ListPage.albums(index.albums.filter { !onlyUnheard || !$0.isHeard }, by: .newest)
                let recordings = ListPage.recordings(
                    ListPage.recordings(in: index).filter { !onlyUnheard || !$0.recording.isHeard }, by: .heard)
                let albumPage = ListPage(
                    index: index, listener: listener, visit: .init(kind: .albums, conditions: conditions),
                    date: .now, searchFilters: filters)
                let recordingPage = ListPage(
                    index: index, listener: listener, visit: .init(kind: .recordings, conditions: conditions),
                    date: .now, searchFilters: filters)
                let albumLines = albums.map { PageLine.album($0, isFavourite: listener.albums.contains($0.id)) }
                let recordingLines = recordings.map {
                    PageLine.recording(
                        $0.recording, work: $0.work, isFavourite: listener.isFavouriteRecording($0.recording))
                }
                #expect(albumPage.sections.flatMap(\.lines) == albumLines)
                #expect(recordingPage.sections.flatMap(\.lines) == recordingLines)
                for page in [albumPage, recordingPage] {
                    let pool = filters.pool(rows: page.findRows, people: page.findPeople, states: page.findStates)
                    #expect(filters.count(conditions, in: pool) == page.count)
                }
            }
        }
        let updated = WorkIndex(songs: changed)
        let page = ListPage(index: updated, listener: .init(), visit: .init(kind: .recordings), date: .now)
        #expect(page.sections.first?.lines.first?.name == "Nocturne No. 1")
    }

    @Test func localPlayMovesOnlyItsRecordingAndLeavesNeverHeard() {
        var index = WorkIndex(songs: songs)
        var played = songs[5]
        played.playCount = 1
        played.played = "2027-01-02T12:00:00Z"
        let id = WorkIndex.recordingID(of: played)
        let before = index.listHeardRecordingOrder.map { index.listRecordings[$0].recording.id }
        index.updatePlay(played)
        let after = index.listHeardRecordingOrder.map { index.listRecordings[$0].recording.id }
        #expect(after == [id] + before.filter { $0 != id })
        let visit = ListPageVisit(kind: .recordings, conditions: [.init(terms: [.neverHeard])])
        let page = ListPage(index: index, listener: .init(), visit: visit, date: .now)
        #expect(!page.sections.flatMap(\.lines).contains { $0.name == "Nocturne No. 1" })
        played.playCount = 2
        played.played = "2027-01-02T13:00:00Z"
        index.updatePlay(played)
        #expect(index.listHeardRecordingOrder.map { index.listRecordings[$0].recording.id } == after)
        #expect(index.album(played.albumKey)?.isHeard == true)
        #expect(index.work(WorkIndex.workKey(played))?.isHeard == true)
        #expect(index.performer(named: "Pia Nissimo")?.isHeard == true)
        #expect(index.composer(named: played.composerName)?.isHeard == true)
    }

    @Test func twoPlaysInTheSameSecondFollowTheirOrder() {
        var index = WorkIndex(songs: songs)
        var first = songs[4]
        first.playCount = 2
        first.played = "2027-01-02T12:00:00.100Z"
        index.updatePlay(first)
        var second = songs[5]
        second.playCount = 1
        second.played = "2027-01-02T12:00:00.200Z"
        index.updatePlay(second)
        let order = index.listHeardRecordingOrder.map { index.listRecordings[$0].recording.id }
        #expect(Array(order.prefix(2)) == [WorkIndex.recordingID(of: second), WorkIndex.recordingID(of: first)])
    }

    @Test func albumFilterFactsFollowReplacementTracks() throws {
        let index = WorkIndex(songs: songs)
        var album = try #require(index.album("Dvořák Symphonies"))
        #expect(album.isHeard)
        #expect(Set(album.recordingIDs) == Set(album.tracks.map(WorkIndex.recordingID(of:))))
        var tracks = album.tracks
        for i in tracks.indices {
            tracks[i].playCount = nil
            tracks[i].works = [.init(name: "New work")]
        }
        album.recording.songs = tracks
        #expect(!album.isHeard)
        #expect(Set(album.recordingIDs) == Set(tracks.map(WorkIndex.recordingID(of:))))
        #expect(album.recordingIDs.count == 1)
    }
}
