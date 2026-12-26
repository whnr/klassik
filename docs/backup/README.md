# Klassik data file

Klassik writes the listener's own data into one YAML file: a full backup, or the listening notes of one
recording or one work.
[`klassik-data.cue`](klassik-data.cue) is the CUE schema of the format. It defines every field and rule.
Every file names it in its `schema` field.

Examples that pass and fail the schema are in [`KlassikTests/Fixtures/Backup`](../../KlassikTests/Fixtures/Backup).

## Check a file

```sh
cue vet -c -d '#File' docs/backup/klassik-data.cue my-notes.yaml
```

## Fill in a notes file

Export Notes on a recording page writes every movement with its position, title, duration and MusicBrainz ID.
Export Notes on a work page does the same for every recording of the work, in one file.
A recording without notes gives a template. Add notes to the `notes` list of a movement:

```yaml
notes:
  - at: 61
    end: 74
    text: Horns
```

`at` and `end` are seconds into the movement. Leave out `end` for a note on one moment. Leave out `id`: the import
gives each new note one. Import Notes on the same recording or work adds the notes. It skips a note that is already
there.

Text over several lines is a YAML block. It keeps each line break:

```yaml
notes:
  - at: 120
    text: |
      Horns.
      Then the strings answer.
```

The `id` names a note. Change the text, the times or the movement of a note with an `id`, and the import updates
that note on the device.

## Where a file imports

- On a work page, each recording of the file finds its own recording, because a note fits one recording only. The file
  of one recording of the work imports there too. A file of another work changes nothing.
- On a recording page, only a file of that one recording imports. A file with several recordings belongs on the work
  page, so that no note is left out.
- An import adds and updates notes. It removes none. It also updates a note on this iPhone whose recording is no
  longer on the server.
- On a work page, a note waits when its recording or its movement is not on the server. It gets its place when a sync
  brings them. On a recording page, a note on a movement that the recording does not have is left out, and the result
  says so.
- MusicBrainz track IDs find a recording first. Without them, the work and the album name it. When several recordings
  fit, the performers and then the year decide. A recording with other performers and another year is never the one.
  When it stays unclear, the notes wait, and the result says so.
- When two recordings of one file fit one recording on the server by name, the performers and then the year decide. The
  notes of the other one wait. When neither decides, the notes of both wait.
- A full backup also lists the other recordings of such a file, without notes. It leaves out one that a recording with
  notes describes already.
- A full restore uses the same rules. To place notes that wait although their recording is on the server, export
  them from one recording and import them on the page of the right recording.
- A file that breaks one rule of the schema imports nothing.

## Decisions about matches

A full backup holds the matches that the listener decided by hand, in the optional `decisions` section. A match that
Klassik found by itself stays out, because a lookup finds it again. `none` means that no offered match is right:

```yaml
decisions:
  composers:
    - name: Strauss
      wikidata: Q13894
  performers:
    - name: Maria Example
      wikidata: none
```

Klassik 0.30.0 and earlier saved two kinds of decisions without a mark that the listener made them:

- a confirmed MusicBrainz match of a work
- an answer to a pick list for a composer whose works had no MusicBrainz IDs

These decisions stay out of the file until the listener makes them again.

Restore Backup replaces a decision about the same name or work. It keeps the other decisions on the device.

## Versions 1 and 2

Before version 3 a notes file held exactly one recording. Version 3 allows several recordings of one work.

Version 1 wrote a condition as a bare list of terms (`- - kind: genre`) and a setting under its key with dots
(`player.tintStrength`). Version 2 writes `- anyOf:` and nested maps. The text fallback is `textFallback`, and the
classical filter is `classicalFilter`. Klassik reads versions 1 to 3 and writes version 3.

The classical filter holds `conditions`. Klassik 0.30.0 and earlier wrote `rules`. Klassik does not convert them: a
file with `rules` is valid and gives the default filter.
