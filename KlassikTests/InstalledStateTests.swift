import Foundation
import Testing

@testable import Klassik

/// What Klassik 0.32.0 leaves on an iPhone. The keys, the types, the file names and the JSON are written out here,
/// so that an update which loses one of them fails a test.
@MainActor
struct InstalledStateTests {
    private let listener = ServerCredentials(
        url: URL(string: "https://music.example.org")!, username: "joe", password: "secret")
    private let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)

    private func clean() { try? FileManager.default.removeItem(at: root) }

    private func json(_ text: String) -> Data { Data(text.utf8) }

    private func write(_ text: String, to path: String) throws {
        let file = root.appending(path: path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try json(text).write(to: file)
    }

    // MARK: Settings

    private static let answer = #"{"apiVersion":"1.16.1","openSubsonic":true,"extensions":[]}"#

    /// The settings that a backup carries.
    private var choices: [String: Any] {
        [
            "accentFamily": "Plum", "timeline.side": "left", "composerWorks.separatePartial": false,
            "swipe.leading": ["playNext", ""], "swipe.trailing": ["reference", "download"],
            "player.scrobbles": false, "player.volumeLeveling": "album",
            "player.showsAudioQuality": true, "player.closesMP3Gaps": true, "player.movementNumbers": "roman",
            "settings.textFallback": "off", "library.classicalFilter": json(#"{"conditions":[]}"#),
        ]
    }

    /// The settings that stay on the device.
    private var state: [String: Any] {
        [
            "store.cacheLimit": Int64(5_000_000_000), "offline.stay": true, "showTaps": true,
            "library.classicalFilterSet": true, "library.classicalFilterFirstComposer": true,
            "lookups.firstPassDone": "account", "tips.shown": ["one"], "backTipShown": true,
            "chronology.position": json(#"{"level":"overview","composer":"Johannes Brahms"}"#),
            "library.dailyPick": ["day": "2026-12-28", "identity": "album|a"], "library.rows": ["favourites"],
            "server.url": listener.url, "server.username": "joe",
            "server.accounts": json(#"[{"url":"https://music.example.org","username":"joe","isSample":true}]"#),
            "server.info": json(#"{"url":"https://music.example.org","info":\#(Self.answer)}"#),
        ]
    }

    private func isValue(_ value: Any?, of entry: Setting.Entry) -> Bool {
        switch entry {
        case .backup(.string), .device(.string): value is String
        case .backup(.bool), .device(.bool): value is Bool
        case .device(.integer): value is Int64
        case .backup(.strings), .device(.strings): value is [String]
        case .device(.texts): value is [String: String]
        case .device(.url): value is URL
        case .backup(.json), .device(.json): value is Data
        }
    }

    @Test func theListHoldsEverySettingWithItsTypeAndItsPlaceInTheBackup() {
        let stored = choices.merging(state) { choice, _ in choice }
        #expect(Set(Setting.allCases.map(\.rawValue)) == Set(stored.keys))
        #expect(Set(BackupSettings.all.map { $0.setting.rawValue }) == Set(choices.keys))
        for setting in Setting.allCases {
            #expect(isValue(stored[setting.rawValue], of: setting.entry), "\(setting)")
        }
    }

    @Test func aSettingOfAnAccountKeepsItsKey() {
        let account = "https://music.example.org|joe"
        #expect(Setting.classicalFilter.key(of: listener) == "library.classicalFilter.\(account)")
        #expect(Setting.classicalFilterSet.key(of: listener) == "library.classicalFilterSet.\(account)")
        #expect(Setting.firstComposer.key(of: listener) == "library.classicalFilterFirstComposer.\(account)")
    }

    @Test func anUpdateKeepsTheSettings() async throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer {
            defaults.removePersistentDomain(forName: suite)
            clean()
        }
        for (key, value) in choices.merging(state, uniquingKeysWith: { choice, _ in choice }) {
            if let url = value as? URL { defaults.set(url, forKey: key) } else { defaults.set(value, forKey: key) }
        }
        defaults.set(json(#"{"conditions":[]}"#), forKey: Setting.classicalFilter.key(of: listener))
        defaults.set(2.5, forKey: Self.tintStrength)

        let swipes = SwipeSettings(defaults: defaults)
        #expect(swipes.leading == [.playNext, nil])
        #expect(swipes.trailing == [.favourite, .download])
        #expect(ServerConnection(defaults: defaults).staysOffline)
        let tracks = TrackStore(
            cacheFolder: root.appending(path: "tracks"), downloadFolder: root.appending(path: "downloads"),
            defaults: defaults)
        #expect(tracks.cacheLimit == 5_000_000_000)
        #expect(ChronologyPlace(defaults: defaults).lastOpened == "Johannes Brahms")
        #expect(SavedServerAnswer(defaults: defaults).load(for: listener.url)?.apiVersion == "1.16.1")
        #expect(CredentialStore(defaults: defaults).recognized(listener, sample: nil).isSample)
        let lookups = LookupProgress(defaults: defaults)
        lookups.attach("account") { nil }
        #expect(!lookups.isUnfinished)
        let library = Library(cacheURL: root.appending(path: "library.json"), defaults: defaults)
        await library.load(for: listener)
        #expect(library.filter == ClassicalFilter([]))
        #expect(library.filter != library.defaultFilter)
        #expect(
            BackupSettings.read(defaults, of: listener) == [
                "accentFamily": .string("Plum"), "timeline.side": .string("left"),
                "composerWorks.separatePartial": .bool(false),
                "swipe.leading": .array([.string("playNext"), .string("")]),
                "swipe.trailing": .array([.string("reference"), .string("download")]),
                "player.scrobbles": .bool(false),
                "player.volumeLeveling": .string("album"), "player.showsAudioQuality": .bool(true),
                "player.closesMP3Gaps": .bool(true), "player.movementNumbers": .string("roman"),
                "settings.textFallback": .string("off"), "library.classicalFilter": .object(["conditions": .array([])]),
            ])
    }

    /// A key that Klassik 0.32.0 and earlier wrote. An installed app can hold it, and nothing reads it.
    private static let tintStrength = "player.tintStrength"

    /// The strength was from 0 to 5. The player takes 3.0, whatever the listener stored.
    @Test(arguments: [0.0, 2.5, 5.0])
    func anUpdateShowsTheTintAtItsOneStrength(stored: Double) {
        UserDefaults.standard.set(stored, forKey: Self.tintStrength)
        defer { UserDefaults.standard.removeObject(forKey: Self.tintStrength) }
        #expect(!Setting.allCases.map(\.rawValue).contains(Self.tintStrength))
        #expect(CoverWash.strength == 3)
        // 0.935 of lightness less 0.03 for each strength above 1, and three times the chroma of the cover.
        let expected = OKLCH(lightness: 0.875, chroma: 0.06, hue: 40)
        let ground = OKLCH(CoverWash.ground(CoverHue.Pick(hue: 40, chroma: 0.02), in: .light))
        #expect(abs(ground.lightness - expected.lightness) < 0.001)
        #expect(abs(ground.chroma - expected.chroma) < 0.001)
        #expect(abs(ground.hue - expected.hue) < 1)
    }

    // MARK: Files

    @Test func anUpdateKeepsTheLibrary() async throws {
        defer { clean() }
        let file = #"""
            {"server":"https://music.example.org","username":"joe","syncedAt":700000000,"marker":"1|-","format":3,
            "songs":[{"id":"a-1","title":"Allegro","genre":"Classical"}]}
            """#
        try write(file, to: "library.json")
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let library = Library(cacheURL: root.appending(path: "library.json"), defaults: defaults)
        await library.load(for: listener)
        #expect(library.songs.map(\.id) == ["a-1"])
        #expect(library.syncedAt == Date(timeIntervalSinceReferenceDate: 700_000_000))
    }

    /// The file holds `composers`, the life dates from MusicBrainz, which this version neither asks for nor reads.
    @Test func anUpdateKeepsTheMatchesOfTheWorks() throws {
        defer { clean() }
        let file = #"""
            {"works":{},"unknownIDs":[],"links":{"work":"id"},"candidates":{},"unmatched":["other"],
            "composers":{"artist":{"id":"artist","name":"Composer","born":1810,"died":1849}},
            "composerIDs":{"Composer":"artist"},"unknownComposers":[],"askedWikidata":["id"],"rejected":["other"],
            "confirmed":["work"]}
            """#
        try write(file, to: "enrichment.json")
        let cache = Enrichment(cacheURL: root.appending(path: "enrichment.json")).cache
        #expect(cache.links == ["work": "id"])
        #expect(cache.confirmed == ["work"])
        #expect(cache.rejected == ["other"])
        #expect(cache.composerIDs == ["Composer": "artist"])
    }

    /// Up to 0.32.0 a failed list could leave a work without a match that nobody looked up.
    @Test func anUpdateAsksOnceMoreForTheWorksWithoutAMatch() throws {
        defer { clean() }
        let url = root.appending(path: "enrichment.json")
        let file = #"{"links":{"work":"id"},"unmatched":["missed","refused"],"rejected":["refused"]}"#
        try write(file, to: "enrichment.json")
        var cache = Enrichment(cacheURL: url).cache
        #expect(cache.unmatched == ["refused"])
        #expect(cache.links == ["work": "id"])
        cache.unmatched.insert("unknown")
        try JSONFile.write(cache, to: url)
        #expect(Enrichment(cacheURL: url).cache.unmatched == ["refused", "unknown"])
    }

    /// Without the decisions of the listener, nothing tells which works the app may ask for again.
    @Test func aFileWithoutDecisionsKeepsItsWorksWithoutAMatch() throws {
        defer { clean() }
        try write(#"{"unmatched":["other"]}"#, to: "enrichment.json")
        #expect(Enrichment(cacheURL: root.appending(path: "enrichment.json")).cache.unmatched == ["other"])
    }

    @Test func anUpdateKeepsTheChoicesOfThePeople() throws {
        defer { clean() }
        let file = #"""
            {"version":3,"people":{},"composers":{"Strauss":{"person":{"_0":"Q13894"}}},"artists":{},
            "chosen":["Strauss"],"openChoices":[],"reopenedPickers":[],"inputs":{},"performers":{"Trio":{"unknown":{}}},
            "chosenPerformers":["Trio"],"checked":{"composer:Strauss":700000000},"due":{},"picturePending":{},
            "pictureWait":{},"pictureFailures":{}}
            """#
        try write(file, to: "person-facts.json")
        let store = PersonFactsStore(cacheURL: root.appending(path: "person-facts.json"))
        #expect(store.resolution(of: .composer("Strauss")) == .person("Q13894"))
        #expect(store.resolution(of: .performer("Trio")) == .unknown)
        #expect(store.cache.chosen == ["Strauss"])
        #expect(store.cache.chosenPerformers == ["Trio"])
        #expect(store.cache.checked["composer:Strauss"] == Date(timeIntervalSinceReferenceDate: 700_000_000))
    }

    @Test func anUpdateKeepsTheLinksOfTheCovers() throws {
        defer { clean() }
        let name = ImageStore.name("https://music.example.org\njoe")
        try write(
            #"{"discs":{"disc":{"hash":"file","source":"cover"}},"tracks":{"a-1":"file"},"refresh":["disc"]}"#,
            to: "covers/\(name).json")
        let covers = AlbumCovers(
            store: ImageStore(folder: root.appending(path: "art")), folder: root.appending(path: "covers"))
        covers.attach(listener)
        #expect(covers.links.discs == ["disc": .init(hash: "file", source: "cover")])
        #expect(covers.links.tracks == ["a-1": "file"])
        #expect(covers.links.refresh == ["disc"])
    }

    /// The server can supply the music again, so a backup of the iPhone leaves it out.
    @Test func theMusicStaysOutOfTheBackupOfTheDevice() throws {
        defer { clean() }
        let files = TrackFiles(cache: root.appending(path: "tracks"), downloads: root.appending(path: "downloads"))
        try files.publishManifest([String]())
        #expect(files.manifest == root.appending(path: "downloads.json"))
        let folder = root.appending(path: "downloads")
        #expect(try folder.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
    }
}
