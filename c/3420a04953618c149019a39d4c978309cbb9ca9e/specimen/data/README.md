# Specimen data

`specimen.json` is the data for the design specimen of Klassik. It holds the OpenSubsonic responses of Navidrome 0.64.2, so the specimen sees the same fields as the app.

- `albums`: `getAlbum` for each album, with its songs. Field `set` is `flo` or `weak`.
- `artists`: `getArtists`.
- `covers`: album ID to a public-domain painting from Wikimedia Commons, with its credit. Load the `url` at runtime. Two albums have `null`: they show the state without a cover.

## Sets

- `flo`: Flo's own tags. All of Chopin, for a long list, and about 30 works from Gabrieli to Zender. Flo allows his tags in the public prototypes.
- `weak`: three recordings in another tagging style. No work, movement or role tags. All performers are in one artist string. One album has a surname-only composer, one has no composer, one has no genre.

## Regenerate

```
python3 make_data.py "<library>/Classical" <work dir>
```

It needs ffmpeg, mutagen and network access. It links the chosen folders into a throwaway Navidrome, so no audio is copied. It writes the weak set as silent MP3 files. It drops file paths, server URLs and the embedded covers. Each painting is the one nearest to the composition year of the album's works. `paintings.rq` is the Wikidata query for the paintings.

## Chronology

`chronology.json` is the outside data that the Chronology needs: composer birth, death and work period start (P569, P570, P2031), and a year for each work (P571). It comes from Wikidata (CC0), through the MusicBrainz work ID or, for Chopin, the catalogue number. A work without a date has `null`. `python3 make_chronology.py` writes it again; it needs network access.

## Work texts

`works.json` holds the Wikipedia lead (CC BY-SA 4.0) of each work that its MusicBrainz work ID matches: the ID names one Wikidata item (P435), and that item links the article. A work without such a match has no entry. `uv run --script make_works.py` writes it again; it needs network access.

## Invented Library data

`library.json` is invented. It gives the Library tab what the Navidrome responses do not hold: favourites, the day an album was added, the day a recording was heard, the Best known value of some people (a person without a value has no data and sorts last), and the number of playlists. Keys use the ids of the specimen data. Edit it by hand.

The invented `sortNames` tags in `library.json` let the list frame show surname sorting. The invented `contributors` tag makes Hans Zender the conductor of Fantasia on Greensleeves on Tea Time Classics. That album tags no other conductor. He composes Winterreise on another album, so a performer line shows Composer and Conductor from different recordings. Every page applies the tag when it loads the data. The source responses stay unchanged.

`matches` holds the Wikidata name search for a tag, as the person page lists it in Choose Another Person. The items and descriptions are real Wikidata results (CC0). The first item is the match in `people.json`. A name without an entry lists only its match.
