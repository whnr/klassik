# Klassik data file

Klassik writes the listener's own data into one YAML file: a full backup, or the listening notes of one recording.
[`klassik-data.cue`](klassik-data.cue) is the CUE schema of the format. It defines every field and rule.
Every file names it in its `schema` field.

Examples that pass and fail the schema are in [`KlassikTests/Fixtures/Backup`](../../KlassikTests/Fixtures/Backup).

## Check a file

```sh
cue vet -c -d '#File' docs/backup/klassik-data.cue my-notes.yaml
```

## Fill in a notes file

Export Notes on a recording page writes every movement with its position, title, duration and MusicBrainz ID.
A recording without notes gives a template. Add notes to the `notes` list of a movement:

```yaml
notes:
  - at: 61
    end: 74
    text: Horns
```

`at` and `end` are seconds into the movement. Leave out `end` for a note on one moment. Leave out `id`: the import
gives each new note one. Import Notes on the same recording adds the notes. It skips a note that is already there.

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

## Version 1

Version 1 wrote a condition as a bare list of terms (`- - kind: genre`) and a setting under its key with dots
(`player.tintStrength`). Version 2 writes `- anyOf:` and nested maps. The text fallback is `textFallback`, and the
classical filter is `classicalFilter`. Klassik reads both versions and writes version 2.
