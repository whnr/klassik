# Klassik data file

Klassik writes the listener's own data into one JSON file: a full backup, or the listening notes of one recording.
Both use this format. Every file names this page in its `documentation` field. `Klassik/Backup.swift` reads and
writes it.

The file is plain `.json`, UTF-8. A person or another program can read and edit it.

## Example

```json
{
  "app" : "0.30.0",
  "documentation" : "https://github.com/whnr/klassik/blob/main/docs/backup/README.md",
  "exported" : "2026-11-27T10:00:00Z",
  "favouriteWorks" : ["mbid:6ad2b2c5-…"],
  "format" : "de.whnr.klassik.data",
  "listener" : { "server" : "https://music.example.org", "username" : "flo" },
  "notes" : [
    {
      "at" : 61,
      "end" : 74,
      "id" : "6F1C2A4E-0D1B-4C47-9A0E-6E1F7B9E2C11",
      "movement" : 1,
      "recording" : {
        "album" : "Kleiber conducts Beethoven",
        "key" : "mbid:6ad2b2c5-…|al-123",
        "movements" : [
          { "musicBrainz" : "1b2c…", "title" : "I. Allegro con brio" },
          { "musicBrainz" : "9f8e…", "title" : "II. Andante con moto" }
        ],
        "performers" : ["Carlos Kleiber", "Wiener Philharmoniker"],
        "work" : { "composer" : "Ludwig van Beethoven", "musicBrainz" : "6ad2b2c5-…", "title" : "Symphony No. 5" },
        "year" : 1975
      },
      "text" : "Horns"
    }
  ],
  "recentSearches" : [{ "conditions" : [], "id" : "…", "text" : "Kleiber" }],
  "scope" : "device",
  "settings" : { "accentFamily" : "warm", "timeline.side" : "left" },
  "version" : 1
}
```

## Fields

| Field            | Meaning |
|------------------|---------|
| `format`         | Always `de.whnr.klassik.data`. |
| `version`        | The format version, an integer. This page describes version 1. |
| `documentation`  | The address of this page. |
| `exported`       | When the file was written, ISO 8601 in UTC. |
| `app`            | The Klassik version that wrote the file. |
| `scope`          | `device` for a full backup, `notes` for the notes of one recording. |
| `listener`       | Only in a full backup: the server address and the user name. Never a password. |
| `notes`          | Listening notes. Each note carries a description of its recording. |
| `favouriteWorks` | The favourite works, by work key. Stars of albums, artists and tracks stay on the server. |
| `recentSearches` | Recent searches, newest first. |
| `library`        | The rows of the Library tab, as [docs/library-setup](../library-setup/README.md) describes them. |
| `settings`       | The settings that the listener changed, by their key. |

A notes file holds `notes` only. It names no server and no user.

### Note

| Field       | Meaning |
|-------------|---------|
| `id`        | A UUID. It stays the same in every file and on every device. |
| `recording` | The recording that the note sits on. |
| `movement`  | The position of the movement in `recording.movements`, from 0. |
| `at`        | Seconds into the movement. |
| `end`       | The end of a span, in seconds. Missing for a note on one moment. |
| `text`      | The note. |

### Recording

| Field        | Meaning |
|--------------|---------|
| `key`        | The recording ID on the server that wrote the file: the work key, `|`, and the server's album ID. |
| `work`       | `composer`, `title`, and `musicBrainz`, the MusicBrainz work ID when the tags give one. |
| `album`      | The album title. |
| `year`       | The earliest year of the tracks. |
| `performers` | The conductor, soloists and ensembles. |
| `movements`  | Each movement in order: `title`, and `musicBrainz`, the MusicBrainz recording ID of the track. |

### Settings

Only these keys travel. Any other key in a file is ignored.

| Key | Value |
|-----|-------|
| `accentFamily` | string |
| `timeline.side` | `left` or `right` |
| `composerWorks.separatePartial` | boolean |
| `swipe.leading`, `swipe.trailing` | array of strings: the swipe actions, `""` for an empty slot |
| `player.tintStrength` | number |
| `player.scrobbles`, `player.showsAudioQuality`, `player.closesMP3Gaps` | boolean |
| `player.volumeLeveling` | string |
| `settings.textFallback` | string |
| `library.filter.rules` | object: the classical filter rules |

## Never in a file

Passwords, tokens, the last server answer, the library, covers, pictures, music, downloads, the cache size, the
playback position, star changes that wait for the server, and the scrobble queue.

## Reading

- A reader refuses a file whose `format` is not `de.whnr.klassik.data`, or whose `version` it does not know. It
  changes nothing.
- A reader ignores a field that it does not know. A missing section changes nothing.
- A notes import adds notes. It never changes or deletes a note on the device.
  - A note whose `id` the device holds is skipped.
  - The reader looks for the recording: the same `key`; else a track with the MusicBrainz recording ID of the note's
    movement, which also gives the movement; else the same MusicBrainz work ID with the same album and year.
  - A note with no recording on this server waits in an unplaced list, with its description. A later sync or another
    server can place it.
  - A note with the same movement, times and text as a note on the recording is skipped.
- A full restore imports the notes as above, adds the favourite works and the recent searches, and replaces the
  Library rows. When the file holds `settings`, it replaces every setting of the table: a key that the file leaves
  out goes back to its default.

## Changing the format

A new optional field or section keeps the version: older readers ignore it. Any other change raises `version`,
updates this page and keeps a reader for the old version.
