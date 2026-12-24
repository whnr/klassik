import XCTest

@testable import Klassik

/// Syncs the fixture library from Navidrome. The screens workflow runs it against the fixture server.
final class LibrarySyncTests: XCTestCase {
    @MainActor
    func testSyncsFixtureLibraryAndFindsClassicalAlbums() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let server = env["KLASSIK_SERVER_URL"], let url = ServerCredentials.normalizedURL(from: server) else {
            throw XCTSkip("No fixture server configured")
        }
        let client = SubsonicClient(
            credentials: ServerCredentials(
                url: url, username: env["KLASSIK_USERNAME"] ?? "", password: env["KLASSIK_PASSWORD"] ?? ""))
        let cache = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).json")
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        let library = Library(cacheURL: cache, defaults: defaults)

        await library.sync(with: client)

        XCTAssertNil(library.syncError)
        XCTAssertEqual(library.songs.count, 48)
        XCTAssertEqual(library.albumCount, 12)
        XCTAssertEqual(library.classical.count, 41, "Jazz, FLAC and decoder probes remain outside the classical filter")
        XCTAssertEqual(library.classicalAlbumCount, 8)
        XCTAssertEqual(library.otherTrackCount, 7)
        let finale = try XCTUnwrap(
            library.songs.first { $0.movements?.first?.number == 3 && $0.album == "Mendelssohn: Violin Concerto" })
        XCTAssertEqual(finale.works?.first?.name, "Violin Concerto in E minor, Op. 64")
        XCTAssertEqual(finale.movements?.first?.count, 3)
        // Navidrome sends what the movement numbers need: twelve movements count in Arabic, and names with their own
        // numbers get none.
        let magnificat = try XCTUnwrap(library.index.albums.first { $0.title == "Bach: Magnificat" })
        let arabic: [String?] = (1...12).map { $0.localized() }
        XCTAssertEqual(magnificat.labels(numbering: .automatic).map(\.number), arabic + [nil, nil, nil])

        let composers = library.index.composers.map(\.name)
        XCTAssertEqual(
            composers,
            [
                "Johann Sebastian Bach", "Ludwig van Beethoven", "Johannes Brahms", "Frédéric Chopin",
                "Felix Mendelssohn", "Wolfgang Amadeus Mozart",
            ])
        // Each nocturne is its own work. The GROUPING tag makes the sets, and a piece without one stays loose.
        let chopin = try XCTUnwrap(library.index.composers.first { $0.name == "Frédéric Chopin" })
        XCTAssertEqual(chopin.sets.map(\.name), ["Nocturnes, Op. 9", "Nocturnes, Op. 15"])
        XCTAssertEqual(chopin.sets.first?.works.count, 2)
        XCTAssertEqual(chopin.looseWorks.map(\.title), ["Nocturne No. 20 in C-sharp minor, Op. posth."])
        let fifth = try XCTUnwrap(library.index.composers.first { $0.name == "Ludwig van Beethoven" }?.works.first)
        XCTAssertEqual(fifth.title, "Symphony No. 5 in C minor, Op. 67")
        XCTAssertEqual(fifth.recordings.map(\.year), [1990, 2015])
        XCTAssertEqual(
            fifth.recordings.first?.names.flatMap(\.names), ["Anna Probe", "Testing Philharmonic"])
        let encores = library.songs.filter { $0.album?.hasPrefix("Romantic Encores") == true }
        for tracks in [encores, Array(encores.reversed())] {
            let album = try XCTUnwrap(WorkIndex.album(tracks))
            XCTAssertEqual(
                album.recording.names.flatMap(\.names), ["Carl Fixture", "Daniel Keys", "Sine Wave Chamber Orchestra"])
        }
        let gain = try XCTUnwrap(fifth.recordings.first?.songs.first?.replayGain)
        XCTAssertEqual(gain, Song.ReplayGain(trackGain: 5, albumGain: 6, trackPeak: 0.7, albumPeak: 0.8))
        XCTAssertEqual(fifth.recordings.last?.songs.first?.replayGain, Song.ReplayGain())

        // A recording is a favourite only if Navidrome stars all its tracks.
        let reference = try XCTUnwrap(fifth.recordings.last)
        let ids = reference.songs.map(\.id)
        try await client.setStar(.songs(ids), isSet: true)
        await library.sync(with: client)
        let starred = try XCTUnwrap(library.index.composers.first { $0.name == "Ludwig van Beethoven" }?.works.first)
        XCTAssertEqual(RecordingOrder(library: library).reference(of: starred)?.album, reference.album)
        XCTAssertTrue(RecordingOrder(library: library).reference(of: starred).map { library.isFavourite($0) } == true)
        XCTAssertEqual(starred.recordings.filter { library.isFavourite($0) }.count, 1)
        let stars = try await client.getStarred()
        XCTAssertTrue(Set(stars.song?.map(\.id) ?? []).isSuperset(of: ids))
        try await client.setStar(.songs(ids), isSet: false)

        let composer = try XCTUnwrap(
            reference.songs.flatMap { $0.contributors ?? [] }.first { $0.role == "composer" }?.artist)
        let album = FavouriteTarget.album(try XCTUnwrap(reference.songs.first?.albumId))
        try await client.setStar(.artist(composer), isSet: true)
        try await client.setStar(album, isSet: true)
        let personAndAlbumStars = try await client.getStarred()
        XCTAssertTrue(personAndAlbumStars.artist?.contains { $0.id == composer.id } == true)
        XCTAssertTrue(personAndAlbumStars.album?.contains { $0.id == reference.songs.first?.albumId } == true)
        XCTAssertFalse(personAndAlbumStars.song?.contains { ids.contains($0.id) } == true)
        try await client.setStar(.artist(composer), isSet: false)
        try await client.setStar(album, isSet: false)

        let reloaded = Library(cacheURL: cache, defaults: defaults)
        await reloaded.load(for: client.credentials)
        XCTAssertEqual(reloaded.songs.count, 48)

        // Nothing changed on the server, so the next start keeps the cache and does not fetch again.
        let cachedAt = try XCTUnwrap(reloaded.syncedAt)
        await reloaded.syncIfChanged(with: client)
        XCTAssertEqual(reloaded.syncedAt, cachedAt)
        XCTAssertNil(reloaded.syncError)
    }
}
