// The Klassik data file, version 3: the full backup of one listener, or the listening notes of one recording or one
// work.
//
// This schema is the definition of the format. Every file names it in its `schema` field. A file is YAML.
// `Klassik/Backup.swift` reads and writes the files. It cannot run CUE, so its decoder repeats each rule below.
// The example files in `KlassikTests/Fixtures/Backup/` prove that both agree: `cue vet` in CI and `BackupTests`
// accept every `backup-valid-*` file and refuse every `backup-invalid-*` file.
//
// Check a file: cue vet -c -d '#File' docs/backup/klassik-data.cue my-notes.yaml
//
// A new optional field keeps the version, because a reader ignores a field that it does not know. Any other change
// raises `version` and keeps a reader for the old version.
//
// Version 2 writes nested maps: a condition is a map with `anyOf`, and each dot of a setting key is one level.
// Version 1 wrote a condition as a bare list of terms and a setting under its key with dots.
//
// In version 3 a notes file holds one recording or more, all of one work. In versions 1 and 2 it holds exactly one.
// Klassik reads all three.
package klassik

import "time"

#File: {
	format:  "de.whnr.klassik.data"
	version: 1 | 2 | 3
	// The address of this schema.
	schema: string
	// When the file was written, RFC 3339.
	exported: time.Time
	// The Klassik version that wrote the file.
	app: string
	// "device": a full backup. "notes": the notes of one recording or one work, to share or to fill in.
	scope: "device" | "notes"

	// The server address and the user name. Never a password.
	listener?: #Listener
	// The recordings that carry notes. A notes file also lists recordings and movements without notes: a
	// template that a person or a language model fills in. A backup also lists recordings without notes that a
	// recording with waiting notes must not be taken for.
	recordings?: [...#Recording]
	// Favourite works, by work key. Stars of albums, artists and tracks stay on the server.
	favouriteWorks?: [...#Text]
	// Recent searches, newest first.
	recentSearches?: [...#RecentSearch]
	// The rows of the Library tab, as docs/library-setup/schema.json describes them. In a setup of a version that
	// Klassik knows, the conditions of a row have the form of #Condition.
	library?: {
		version: int & >=1
		rows: [...]
		...
	}
	// The settings that the listener changed.
	settings?: #Settings
	// The matches of people and works that the listener decided by hand. An import replaces a decision about the
	// same name or work, and keeps the others.
	decisions?: #Decisions

	if scope == "device" {
		listener: #Listener
	}
	if scope == "notes" {
		if version < 3 {
			recordings: [#Recording]
		}
		if version >= 3 {
			recordings: [#Recording, ...#Recording]
			// Every recording names the work of the first one. The MusicBrainz ID may differ, because it comes from
			// the tags of each recording.
			_oneWork: [for r in recordings {
				named: (r.work != _|_) & (recordings[0].work != _|_)
				if r.work != _|_ && recordings[0].work != _|_ {
					composer: r.work.composer & recordings[0].work.composer
					title:    r.work.title & recordings[0].work.title
				}
			}]
		}
		listener?:       _|_
		favouriteWorks?: _|_
		recentSearches?: _|_
		library?:        _|_
		settings?:       _|_
		decisions?:      _|_
	}
	...
}

// Text with at least one character that is not white space.
#Text: string & =~"\\S"

#UUID: =~"^[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}$"

#Seconds: number & >=0

#Listener: {
	server:   #Text
	username: #Text
	...
}

// A recording, described so that another server, or a library scanned again, finds it.
#Recording: {
	// The recording ID on the server that wrote the file. The import tries it first, then the IDs and names.
	key: #Text
	work?: {
		composer: #Text
		title:    #Text
		// The MusicBrainz work ID, when the tags give one.
		musicBrainz?: #UUID
		...
	}
	album?:      string
	year?:       int & >=1 & <=9999
	performers?: [...#Text]
	// The total duration: the sum of the movements.
	duration?: #Seconds
	// Every movement, in the order of the recording.
	movements: [#Movement, ...#Movement]

	// Positions count 1, 2, 3 … in list order.
	_positions: [for i, m in movements {m.position & i + 1}]
	...
}

#Movement: {
	position: int & >=1
	title:    string
	duration?: #Seconds
	// The MusicBrainz recording ID of the track.
	musicBrainz?: #UUID
	// The notes on this movement. Empty or missing: no notes.
	notes?: [...#Note]

	if duration != _|_ {
		notes?: [...{
			at:   <=duration
			end?: <=duration
		}]
	}
	...
}

#Note: {
	// Klassik writes it. A note that a person adds may leave it out; the import then gives it one.
	id?: #UUID
	// Seconds into the movement.
	at: #Seconds
	// The end of a span, after `at`. Missing for a note on one moment.
	end?: number & >at
	text: #Text
	...
}

#RecentSearch: {
	id:   #UUID
	text: string
	// The conditions join with "and".
	conditions: [...#Condition]
	...
}

// The terms of one condition join with "or". Version 1 wrote the bare list of terms.
#Condition: {anyOf: [...#Term], ...} | [...#Term]

#Term: {
	kind: "genre" | "composer" | "conductor" | "performer" | "role" | "iphone" | "favourite" | "unheard"
	name: string
	...
}

// The classical filter. Its conditions join with "and", and the terms of one condition join with "or". Klassik
// ignores the `rules` of Klassik 0.30.0 and earlier: a filter without conditions gives the default.
#ClassicalFilter: {
	conditions?: [...{anyOf: [...#ClassicalTerm], ...}]
	...
}

#ClassicalTerm: {
	kind: "genre" | "genreContains" | "genreDoesNotContain"
	name: string
	...
} | {
	kind:  "hasWork" | "hasMovement" | "hasComposer"
	name?: string
	...
}

#Decisions: {
	composers?: [...#PersonDecision]
	performers?: [...#PersonDecision]
	works?: [...#WorkDecision]
	...
}

// "none": the listener said that no offered match is right.
#PersonDecision: {
	// The name as tagged.
	name: #Text
	// The Wikidata item.
	wikidata: =~"^Q[1-9][0-9]*$" | "none"
	...
}

#WorkDecision: {
	// The work key, as in `favouriteWorks`.
	key: #Text
	// The MusicBrainz work ID.
	musicBrainz: #UUID | "none"
	...
}

// Only these keys travel. Klassik ignores any other key.
#Settings: {
	accentFamily?: string
	timeline?: {
		side?: string
		...
	}
	composerWorks?: {
		separatePartial?: bool
		...
	}
	swipe?: {
		leading?: [...string]
		trailing?: [...string]
		...
	}
	player?: {
		tintStrength?:      number
		scrobbles?:         bool
		volumeLeveling?:    string
		showsAudioQuality?: bool
		closesMP3Gaps?:     bool
		movementNumbers?:   string
		...
	}
	textFallback?: string
	classicalFilter?: #ClassicalFilter

	// An earlier form: the stored key of each setting split at its dots.
	settings?: {
		textFallback?: string
		...
	}

	// Version 1: each key with its dots.
	"timeline.side"?:                 string
	"composerWorks.separatePartial"?: bool
	"swipe.leading"?: [...string]
	"swipe.trailing"?: [...string]
	"player.tintStrength"?:      number
	"player.scrobbles"?:         bool
	"player.volumeLeveling"?:    string
	"player.showsAudioQuality"?: bool
	"player.closesMP3Gaps"?:     bool
	"player.movementNumbers"?:   string
	"settings.textFallback"?:    string
	...
}
