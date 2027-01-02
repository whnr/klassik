import Foundation

/// What the playback session needs from the server. Production uses `SubsonicClient`; tests use an in-memory server.
protocol ServerPort: Sendable {
    var listeningDataKey: String { get }
    /// Whether the server keeps the queue of the listener. The sample server keeps none, so the device does.
    var keepsQueue: Bool { get }
    func getPlayQueue() async throws -> ServerPlayQueue?
    func savePlayQueue(ids: [String], current: String?, position: Int64) async throws
    func scrobble(id: String, time: Date) async throws
    func song(_ id: String) async throws -> Song?

    /// The address of the original file of a track. A transcoded stream loses the MP3 gapless header.
    func streamURL(songID: String) -> URL
}

extension ServerPort {
    var keepsQueue: Bool { true }
}

extension SubsonicClient: ServerPort {
    var keepsQueue: Bool { !credentials.isSample }

    func song(_ id: String) async throws -> Song? {
        try await get("getSong", [URLQueryItem(name: "id", value: id)]).song
    }
}
