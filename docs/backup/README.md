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
