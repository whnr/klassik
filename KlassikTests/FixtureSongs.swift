@testable import Klassik

extension SubsonicClient {
    private struct NoFixtureAlbum: Error {
        var name: String
    }

    /// The tracks of one album of the fixture server, in disc and track order. The app itself asks for no album: it
    /// reads the whole library.
    func fixtureSongs(ofAlbum name: String) async throws -> [Song] {
        let pageSize = 500
        var library: [Song] = []
        var page: [Song]
        repeat {
            page = try await songs(offset: library.count, count: pageSize)
            library += page
        } while page.count == pageSize
        let found = library.filter { $0.album == name }
            .sorted { ($0.discNumber ?? 0, $0.track ?? 0) < ($1.discNumber ?? 0, $1.track ?? 0) }
        guard !found.isEmpty else { throw NoFixtureAlbum(name: name) }
        return found
    }
}
