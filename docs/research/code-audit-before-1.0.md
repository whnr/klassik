# Code audit before Klassik 1.0

- The base is sound: the engine seam, the design tokens, the localization check and the tests need no rework.
- 14 findings follow, ranked by value. Each one is one proposed bead. No bead exists yet, and no code changed.
- Finding 1 is a speed problem: Library compares every work with every other work each time it draws.
- Findings 2 and 3 are rules with several copies that already disagree: server failures and role tags.
- Findings 4 to 6 remove yes/no flags and texts that stand for a type: person, favourite, row kind.
- Findings 7 and 8 sort the views into files by area, then share the rows and buttons that repeat.
- Findings 9 to 13 split the largest modules and give stored state, web requests and settings one home each.
- Finding 14 cleans up. One part needs an answer from Flo: which Player Tint strength stays?
- `CODING_STANDARDS.md` has one section today. The proposed rules are at the end and form bead 0.
- Suggested start: beads 0, 1, 2 and 3. They wait for nothing and touch different code.

Audited commit: `10ea1d220dfa18d057c701e32342904569dcb2c3` (main, 2026-12-22).

## How to read this

The words come from the codebase-design skill:

- **Module**: anything with an interface and an implementation.
- **Interface**: everything that a caller must know, also order and error rules.
- **Depth**: how much behaviour a caller gets for each thing that it must learn.
- **Seam**: the place where an interface lives.
- **Adapter**: a concrete thing that fills a seam.
- **Locality**: a change stays in one place.
- **Deletion test**: delete the module in your mind. If its complexity comes back in many callers, it earned its place.

File names without a folder are in `Klassik/`. Files marked "engine" are in `KlassikEngine/`.
The effects come from reading the code. Nothing was measured or run on a device.

I read all Swift files of `Klassik/` (except the generated `Tokens.swift`) and `KlassikEngine/`, and `TaskRegistry/`.
Of the Lab I read the server client, the credential store and the model. Of the tests I read only the structure and the shared helpers.

## Ranked findings

### 1. Library scans the whole index for each work

**Places.** `WorkIndex.swift:617-635` finds a composer, a work and a performer by a scan. Albums already use a dictionary.
`RecordingOrder.swift:49-53` calls `rows(of:)` for every work, and `rows(of:)` scans all works again (line 126).
`LibraryView.swift:17-20` asks for that list on each draw, before its page cache. `LibraryEditSheet.swift:453-456` builds the same value again.
`RowDimming.swift:16-29` scans once for each visible row while the app is offline.
The recording ID `"\(workKey)|\(albumKey)"` is built by hand at `WorkIndex.swift:226, 270, 375`, `Offline.swift:127`, `ListeningNotes.swift:28` and `SearchFilters.swift:213`.
Views and stores test the prefixes `album|`, `mbid:` and `work:` themselves: `Pages.swift:58`, `RawTagsView.swift:25, 43-45`, `Enrichment.swift:416`, `DeviceStore.swift:109`.

**Smell.** The interface of `WorkIndex` hides its cost, and its ID format leaks to the callers.

**Effect.** A library of 1,000 works needs about 500,000 text comparisons on the main thread for each draw of Library. That works against the rule that everything feels instant.
A change of the ID format must also reach eight files, or notes and downloads lose their recording.

**Proposal.** Dictionaries behind the same three functions. One function makes a recording ID, and a type names the kind of a work ID. The stored text stays the same. The favourites of Library are built once for each change.

**Bead 1:** Klassik: find works by ID without scanning the library

### 2. Online, offline and server failure have no single owner

**Places.** `AppModel.swift` combines `staysOffline` and `dataMode` by hand at 45, 133 and 167, and again in the guards at 143, 170, 193, 355, 384, 406, 418, 430, 451 and 473.
Three path monitors run: `DataModeMonitor` (`ReadAhead.swift:39`, used at `AppModel.swift:164`) and `ConnectionMonitor` twice (`PersonSweep.swift:384`, used at `AppModel.swift:121` and 191).
Four places turn an error into "no answer" or "refused": `ServerTrouble.swift:15`, `ServerAccess.swift:18-21`, `PlaybackTrackMapping.swift:61-72` and engine `PlaybackTrack.swift:116-124`.
Cancellation is tested by hand at `TrackStore.swift:476, 624, 761` and `ServerAccess.swift:20`.

**Smell.** One rule, several copies. `AppModel` is shallow here: each new request must remember the guard.

**Effect.** The copies disagree today. A Wi-Fi login page answers in place of the server (`SubsonicError.notSubsonic`).
`ServerAccess` counts that as no answer. Favourites (`RecordingOrder.swift:296`), scrobbles (`PlaybackHistory.swift:222`) and playback count it as a refusal.
A cancelled favourite request counts as "no answer". A new request without the guard would break Stay Offline.

**Proposal.** One connection module owns the path monitor, Stay Offline and the last trouble. Its interface says whether requests may go, which data mode holds, and what an error means. `AppModel` and `PlaybackSession` only read it.

**Bead 2:** Klassik: one module decides offline, data mode and server trouble

### 3. Seven places read the role tags, with different rules

**Places.** `WorkIndex.swift:414-421` lowers the case but does not trim. `RoleTags.swift:36-46`, `Roles.swift:110-114` and `RecordingOrder.swift:133-137` do both.
`Roles.swift:79-80` (lock screen) lowers the case only. `WorkIndex.swift:549` and `ClassicalFilter.swift:47` compare with `composer` exactly.
The most common spelling is chosen in three ways: `WorkIndex.swift:425-431`, `RoleTags.swift:30-32`, `SearchFilters.swift:240-255`.
The capital first letter is made three times. `PerformerPage.swift:26-27` leaves out the app language that `PageLine.swift:181-184` and `SearchFilters.swift:45-46` pass.

**Smell.** The same knowledge in many callers. `Song.Contributor` has no interface for "which role is this?".

**Effect.** The tag `conductor ` with a space at its end gives a role filter hit, but no name on the lock screen. Without a composer text, the role `Composer` with a capital gives "Unknown Composer".
Navidrome sends clean roles, so this shows with other OpenSubsonic servers or with odd tags. A new role needs seven edits.

**Proposal.** `Song.Contributor` gets one typed role and one cleaned instrument text. One function picks a spelling and one makes a role word.

**Bead 3:** Klassik: read contributor roles in one place

### 4. Composer or performer is a yes/no flag or a text

**Places.** `PersonSweep.swift:11-16` has the right type, but only the sweep uses it.
Flags: `PageLine.swift:6`, `LibraryView.swift:416`, `PersonPage.swift:4, 11, 37`, `PersonFactsStore.swift:393`, `PortraitLoader.swift:19`, `ListPage.swift:243`.
Texts: `PersonPage.swift:148, 174`, `PerformerPage.swift:52, 105`, and the keys at `PersonFactsStore.swift:80-81, 94-97, 332-335`.
`PersonFactsStore` has twin functions: facts (149, 155), item (242, 247), lookup (176, 208). "Nobody found" is `.unknown` for a composer and an empty text for a performer.
Two functions take the listener's choice: `choosePerson` (393) and `choose` (413).

**Smell.** A flag in place of a type. The interface has twice the functions that it needs.

**Effect.** Views branch again for each question (`PersonPage.swift:41, 68`, `Pages.swift:293-296`). A fix for composers can miss performers, because their code differs.

**Proposal.** Use the person type of the sweep everywhere. The store gets one function for each question and one state for "nobody found". The cache file still reads the old form.

**Bead 4:** Klassik: use one person type for composers and performers

### 5. The target of a favourite has no type

**Places.** `DeviceStore.swift:35-60` stores songs, an optional album and an optional artist, and tells them apart by which one is empty.
`RecordingOrder.swift:301-314, 340-350` branch on the same fields. `SubsonicClient.swift:312-334` has six functions for one request.
`ItemMenu` carries three flags (`WorkViews.swift:14-16`), and `ItemFavouriteButton` branches twice on them (`WorkViews.swift:69-83`).
`RecordingOrder.isSaving` is always false (line 97), but the favourite buttons still read it.

**Smell.** An illegal state can exist, for example an album and an artist in one change. The knowledge repeats in each caller.

**Effect.** A new favourite kind needs about eight edits. A missed branch sends a wrong star, or none.

**Proposal.** One `FavouriteTarget` type: songs, album, artist or work. The server seam gets one function. The stored JSON stays the same.

**Bead 5:** Klassik: give favourites one target type

### 6. A new Library row or list page needs edits in many switches

**Places.** Library rows: `LibraryPage.swift:110, 243, 266, 528`, `LibraryEditing.swift:41, 50, 109`, `LibraryRows.swift:72`, `LibraryTitles.swift`.
The link tiles have their IDs and titles twice: `LibraryEditing.swift:180-192` and `LibraryPage.swift:548-564`. The allowed counts are twice: `LibraryEditing.swift:136` and `LibraryPage.swift:338`.
List pages: `ListPage.swift:20, 176, 221`, `ListPageFrame.swift:97, 135`. `ListPage.init` (212-373) builds every kind in one function.
`ListPage.noun` (176-187) returns an English word, and `WorkIndex.swift:589-607` switches on it. A capital letter selects another text.
Unused preparation for unbuilt work sits in between: `unbuiltLinks` (`LibraryPage.swift:96-101`).

**Smell.** The knowledge about one kind has no locality. A text stands for a type, so a typing error falls to `default` and shows English.

**Effect.** The open list page beads each pay this cost.

**Proposal.** One description for each kind: title, icon, forms, sorts, noun, empty text. The switches read it. Counted nouns become an enum. `ListPage.init` becomes one function for each kind.

**Bead 6:** Klassik: describe each Library row and list page once

### 7. Shared views sit in files of other pages

**Places.** `WorkViews.swift` has 2,097 lines and 31 types: work page, recording page, player, notes, menus and swipe actions.
Shared parts hide in page files: `CoverImage` in `MiniPlayer.swift`, `PageTabs` and `FlatPress` in `PerformerViews.swift`, `PersonHero`, `CreditRow` and `WholePicture` in `ComposerPage.swift`.
Also `FaceImage` in `LibraryView.swift`, `SearchField` and `FiltersButton` in `SearchView.swift`, `AlbumsView` in `SettingsView.swift`, `ConnectionMonitor` in `PersonSweep.swift`.
`PerformerViews.swift` holds no performer view.

**Smell.** No locality. The file name does not say what the file holds.

**Effect.** An agent does not find the shared part and writes a second one. Finding 8 is the result. Two PRs on different pages meet in one file.

**Proposal.** Move code only, with no other change: work, recording, player, notes and item actions each get a file. Shared views get files with their names. The review then checks only that nothing changed.

**Bead 7:** Klassik: split WorkViews and give shared views their own files

### 8. Rows, buttons and sheets repeat instead of sharing one view

**Places.**

- **Disclosure row.** `DisclosureRow` exists (`Pages.swift:211`). Copies: `ChronologyView.swift:171`, `ComposerPage.swift:143`, `LibraryEditSheet.swift:379`, `LibraryView.swift:236`, `PageLines.swift:142`. The last one has a thinner arrow.
- **Choice row with a check.** `PersonPage.swift:83-113`, `ListPageFrame.swift:327-345`, `LibraryEditSheet.swift:415-440`. The last one has a bolder check.
- **Setting line of a sheet.** `ListPageFrame.swift:306-325` and `LibraryEditSheet.swift:366-402`, with the same filter label (`ListPageFrame.swift:300`, `LibraryEditSheet.swift:359`).
- **Play and pause.** The word and the icon are chosen again at `WorkViews.swift:394, 658, 1015, 1267, 1313`, `MiniPlayer.swift:27` and `PageMenu.swift:94`. The round button exists twice: `WorkViews.swift:653` and 1261.
- **Find page.** The find row, filter sheet and heading are in `ResultsPageView.swift:34-69` and `ListPageFrame.swift:21-94`.
- **Jump to a section.** The link sentence and the jump are in `ListPageFrame.swift:34-47, 127-133` and `SearchView.swift:409-445`. The two use different fold states. "No work, name or album matches." is twice in `SearchView.swift` (69, 394).

**Smell.** Repetition. The specimen draws each of these once.

**Effect.** The copies drift, as the arrow and the check show. A specimen change needs up to six edits.

**Proposal.** One view for each entry above. The walk of the changed areas proves the look. The open bead "share Search's find row styles with list pages" does the same for the specimen, so it goes first.

**Bead 8:** Klassik: share the rows, play buttons and find page

### 9. TrackStore mixes files, transfers and download jobs

**Places.** `TrackStore.swift` has 764 lines. `download` is one task of about 130 lines (352-499).
The path of a track in two folders, plus the test that the file exists, repeats at 324, 337-343, 390-393, 403-408, 433-448, 507-510 and 675-681.
The set of running downloads is built at 266, 283, 553 and 601. The set of files to keep is built at 479, 532 and 543.
`PlaybackSession.swift:952-973` must set `pinned`, `wanted` and `playing` and then call `cancelTransfers`, in that order.

**Smell.** A wide interface with an order rule that only the caller knows.

**Effect.** A mistake in one copy deletes a downloaded file or loads it twice. Each change to downloads must read the whole file.

**Proposal.** An inner module for track files: where is it, is it complete, keep it, remove it. A second one runs one download. Playback hands over one plan in one call.

**Bead 9:** Klassik: split track files and download jobs out of TrackStore

### 10. PlaybackSession holds six jobs

**Places.** `PlaybackSession.swift` has 1,164 lines: queue and transport, history, offline choice (713-749), waiting and read-ahead (899-1022), lock screen and audio session (1024-1163), settings.
The four settings are read by the same code twice (264-267, 279-282). Clearing the lock screen repeats at 181-183 and 490-492.
The `State` value (24-40, 196) has no reader in the app, only in tests.

**Smell.** Low locality. The tests look past the interface that the views use.

**Effect.** Each playback bug starts in a file of 1,164 lines. The lock screen code cannot be tested without a queue.

**Proposal.** Three inner modules: lock screen and remote commands, read-ahead, playback settings. The interface for the views stays. The tests then read what the views read.

**Bead 10:** Klassik: split lock screen, read-ahead and settings out of PlaybackSession

### 11. Web requests to Wikidata, Commons and MusicBrainz have no shared module

**Places.** `MusicBrainz.Fetch`, `MusicBrainz.network` and `MusicBrainz.Failure` serve every other source: `Wikidata.swift:10, 29`, `PersonFacts.swift:283, 433, 505, 514-521`, `PortraitLoader.swift:218, 235`.
The User-Agent is made twice (`MusicBrainz.swift:66`, `PersonFacts.swift:264`), and the picture request twice (`PortraitLoader.swift:285, 349`).
`PersonFacts.swift:580-604` picks the best statement twice from untyped JSON. Lines 317 and 339 clean a search text twice. MusicBrainz and Wikidata dates decode into types.

**Smell.** The seam is right, but it has the name of one adapter. The pictures send the MusicBrainz User-Agent to Wikimedia.

**Effect.** [Wikimedia person requests](../wikimedia-requests.md) specifies a User-Agent with "bot" on person requests to Commons. The picture downloads do not send it. A reader cannot tell which rules hold for which server.

**Proposal.** A small web module: fetch, status check, failure, User-Agent. Each source keeps its own pace, as ADR 0011 and [Wikimedia person requests](../wikimedia-requests.md) describe. Person facts decode into types.

**Bead 11:** Klassik: one web request module for facts and pictures

### 12. Stored files and settings have no common rule

**Places.** Seven JSON files have their own write code: `Enrichment.swift:399`, `PersonFactsStore.swift:530`, `CoverArt.swift:593`, `Library.swift:350`, `DeviceStore.swift:86`, `TrackStore.swift:167, 699`.
The first three keep the writes in order. The others write where the caller runs. Three report a failure. Four drop it with `try?`, also the download list of `TrackStore`.
22 setting keys are spread over 17 files. `Backup.swift:839-852` lists 12 of them by hand, and `Backup.swift:267` maps their names.
11 launch arguments and the test variables are read in 10 files, and `-resetServer` alone in seven places.

**Smell.** Repetition with different error rules. The backup list depends on memory.

**Effect.** A new setting can miss the backup, and no test fails. Nothing says whether the missing `store.cacheLimit` and `offline.stay` are left out on purpose. A full disk can lose the download list without a sign.

**Proposal.** One module writes JSON files, in order, off the main thread, and reports a failure. One list holds every setting with its type and "in the backup: yes or no". One list holds the launch arguments.

**Bead 12:** Klassik: one home for JSON files, settings and launch arguments

### 13. GaplessEngine is one class with about 60 stored values

**Places.** Engine `GaplessEngine.swift` has 1,607 lines. Most of the state sits in lines 21-196. `reset` clears each value by hand (355-409).
The offline rendering for tests is in the shipped class: 161-198, 664-787 and 1555-1607. The padding trim (789-909) and the output tap (605-723) are jobs of their own.

**Smell.** The interface is deep and good. The implementation has no inner seams.

**Effect.** A new value that `reset` forgets leaks from one track selection into the next. That gives wrong positions or silence, which are hard to find.

**Proposal.** The values of one load become one value that `reset` replaces. Padding trim, output tap and offline rendering move into inner modules. No behaviour changes, and the engine tests stay as they are.
This is the riskiest bead. I suggest it last, or after 1.0.

**Bead 13:** Klassik engine: keep the state of one load in one value

### 14. Small leftovers

- **Player Tint.** Settings still shows "a temporary comparison" (`SettingsView.swift:126-143`, `CoverWash.swift:262`). A listener of 1.0 would see it. **Flo must name the strength to keep.** Then the setting goes.
- **Life dates from MusicBrainz.** `Enrichment.swift:359-364` makes up to one request for each composer. Only a count in Settings reads the answer (`EnrichmentViews.swift:97`). Person pages use Wikidata. Remove the request and the count.
- **Unused code.** `SubsonicClient.searchAlbums` and `album(id:)` serve only tests. `FilePCMDecoder` (engine `PCMReader.swift:84`) has no user at all.
- **Comments.** Eight name a bead, and six name Flo or the owner, against `AGENTS.md`. Examples: `LibraryEditing.swift:28`, engine `PaddingTrim.swift:7`. The comment for `start()` sits on `serverTrouble` (`AppModel.swift:336`).
- **Names.** `CONTEXT.md` says Tab, and the code says `Place`, `PlacesView`, `PlaceStack`.

**Smell.** Dead code, history in comments, two words for one thing.

**Effect.** A temporary setting ships. The first lookup of a large library takes longer than needed, at 1.1 seconds for each request.

**Bead 14:** Klassik: remove the temporary tint setting, unused code and stale comments

## Order and blocking edges

| Bead | Topic | Priority | Waits for | Why it waits |
| --- | --- | --- | --- | --- |
| 0 | Write the Swift rules into `CODING_STANDARDS.md` | P2 | nothing | |
| 1 | Find works without a scan | P2 | nothing | |
| 2 | Offline and server trouble | P2 | nothing | |
| 3 | Role tags | P2 | nothing | |
| 4 | Person type | P2 | nothing | |
| 5 | Favourite target | P2 | nothing | |
| 6 | Row and list page kinds | P2 | 3, the list page release | Uses the typed role; the list page release changes the same files |
| 7 | Split view files | P2 | 4, 5 | They edit the same views; the move comes after them |
| 8 | Shared rows and buttons | P2 | 7, the specimen find row bead | The shared files must exist; the specimen styles come first |
| 9 | TrackStore | P3 | 2 | Uses its error rule |
| 10 | PlaybackSession | P3 | 2, 9 | Reads the connection module; hands over one plan |
| 11 | Web requests | P3 | 4 | Both change the person facts |
| 12 | Files, settings, arguments | P3 | 9, 10, 11, PR 497 | They move the code that writes and reads; the PR changes `Backup.swift` |
| 13 | GaplessEngine | P3 | nothing | Last by risk |
| 14 | Leftovers | P3 | 5, 12, an answer from Flo | 5 removes `isSaving`; the tint setting is also in the backup list |

Four lines can run side by side: 1, then 2-9-10, then 3-6, and 4-5-7-8. Bead 11 joins after 4.
Beads 6 and 8 both change `ListPageFrame.swift` and `LibraryEditSheet.swift`, so they do not run at the same time.

## Rules to write down (bead 0)

These rules hold in most of the code but are not written. The formatter and the scripts check none of them.

1. **Files.** One area in one file. A view that two areas use has its own file with its name. Above about 600 lines, the review asks for a split.
2. **Types before flags.** Two or more kinds are an enum. No flag parameter and no English word stands for a kind.
3. **One rule, one place.** A tag, an ID or an error is read by one function. Callers never parse it.
4. **Seams.** A module takes its server, clock, files and settings from outside. A protocol needs two adapters, and a test fake counts as one.
5. **Interface.** A caller never needs an order of calls. If an order matters, one function does all of it.
6. **Errors.** One function decides: cancelled, no answer, refused, or a device failure. `try?` needs a comment that says why the loss is harmless.
7. **Stored state.** JSON files go through the one file module. Each setting is in the one list, with its place in the backup.
8. **Threads.** `Mutex` guards shared state. `NSLock` and `@unchecked Sendable` need a comment with the reason. Render code keeps its own lock.
9. **Force unwrap.** Allowed for a constant that a test covers, such as a fixed URL. Never for data from a file or a server.
10. **Shared views.** Before a new row, button or sheet, look for the shared one. The review names the shared view that a copy repeats.
11. **Names.** Types use the words of `CONTEXT.md`.

**Bead 0:** Klassik: write the Swift rules into CODING_STANDARDS.md

## Looked at and left out

- **Work that exists.** Engine texts and plurals are in PR 498. Restore of notes is in PR 497. Compiler warnings and the split of the UI tests have open beads.
- **Two pacers for Wikimedia.** Person and work requests have separate limits in [Wikimedia person requests](../wikimedia-requests.md).
- **The Lab copies the credential store and a small server client.** It is a separate test app. A shared module would tie its releases to the app.
- **Each test file builds its own songs.** The builders differ on purpose, and a new field of `Song` breaks none of them.
- **Image decoding repeats its options five times** (`CoverArt.swift`, `PortraitLoader.swift`). The sizes and the caching differ, and no copy is wrong.
- **Two short polling loops** (`Enrichment.swift:98`, `PullSync.swift:71`). They run only while a sync or a lookup runs.
- **Many `L("...")` calls and text styles in views.** They are the plain way in SwiftUI. A wrapper would fail the deletion test.
