# How to Tag

Klassik is built around works: you pick a symphony, then one of your recordings of it. Your tags are the truth: Klassik shows what they say and never changes your files.

## The tags that matter

Needed:

- **Composer**: gives each composer a page with all their works.
- **Work**: joins the movements, and lists all your recordings of the work.
- **Genre**: an album shows when more than half of its tracks match. By default a track matches with `Classical` or `Klassik` in a genre, and with a work. Change this in Settings, under Classical Filter.

Nice to have:

- **Movement name**: names the movement in the track list, with or without its number.
- **Movement number and total**: show whether a recording is complete. The total counts the whole work, not your tracks.
- **Performers with a role**: show who plays what, and give each performer a page.
- **Date**: the year of the recording, not of the release.
- **Grouping**: folds works into one set, such as `Nocturnes, Op. 9`. Klassik orders by series number or opus and number (such as `Op. 8 No. 1`), then composition date and title.

A work in a single track needs no movement tags.

## Example

The first movement of a symphony in a tagger:

| Field | Value |
| --- | --- |
| Title | `Symphony No. 5 in C minor, Op. 67: I. Allegro con brio` |
| Composer | `Ludwig van Beethoven` |
| Work | `Symphony No. 5 in C minor, Op. 67` |
| Movement name | `Allegro con brio` |
| Movement number | `1` |
| Movement total | `4` |
| Conductor | `Carlos Kleiber` |
| Performer | `Wiener Philharmoniker (orchestra)` |
| Artist | `Wiener Philharmoniker, Carlos Kleiber` |
| Album | `Beethoven: Symphony No. 5` |
| Track number | `1` |
| Date | `1974` |
| Genre | `Classical` |

The other movements differ only in title, track number, movement name and movement number. Any language or style works, but set ordering reads only `Op.`, `Opus`, `No.` and `Nr.` for these numbers.

## What you lose without a tag

- **Composer**: the track is only on its album, with no work page.
- **Work**: the album stays hidden, unless you remove “has a work” from the Classical Filter. Then all tracks of a composer on one album become one work, named after the album.
- **Genre**: the album stays hidden, unless you add a term to the Classical Filter that lets it in.
- **Movement name**: the track list shows the title, and Navidrome drops the number and total.
- **Movement number or total**: without a total, Klassik cannot tell whether movements are missing. Without numbers, a total makes all of them count as missing.
- **Performers with a role**: you see only the artist tag, and its names get no page.

## Traps

- **Movement number and total in MP3 and M4A**: Navidrome ignores the standard fields. Use those in the table below. In every format, write `1`, not `1/4`.
- **Several performers in FLAC and M4A**: write one field for each performer.
- **Work names that differ**: `Symphony No. 5` and `Symphony no. 5` are two works. Use one spelling on every track and album, also for composers.
- **Two composers in one tag**: Klassik lists the pair as one more composer. For an arrangement, put the arranger into the arranger tag.
- **MusicBrainz work ID**: it wins over the work name. Give every track the ID of the whole work, or none. A movement ID makes the movement a work of its own.
- **Nicknames**: Search finds `"Eroica"` in the work name, or in quotes before the movement in every title.

## Tag names

We checked these names with Navidrome 0.64.2.

| Tag | MP3 (ID3v2.4) | FLAC | M4A |
| --- | --- | --- | --- |
| Composer | `TCOM` | `COMPOSER` | `©wrt` |
| Work | `TIT1` or `TXXX:WORK` | `WORK` | `©wrk` |
| Movement name | `MVNM` | `MOVEMENTNAME` | `©mvn` |
| Movement number | `TXXX:MOVEMENT` | `MOVEMENT` | custom `MOVEMENT` |
| Movement total | `TXXX:MOVEMENTTOTAL` | `MOVEMENTTOTAL` | custom `MOVEMENTTOTAL` |
| Genre | `TCON` | `GENRE` | `©gen` |
| Conductor | `TPE3` | `CONDUCTOR` | custom `CONDUCTOR` |
| Performer | `TMCL`, role and name | `PERFORMER`, `Name (role)` | custom `PERFORMER`, `Name (role)` |
| Arranger | `TIPL`, `arranger` and name | `ARRANGER` | custom `ARRANGER` |
| Date | `TDRC` | `DATE` | `©day` |
| Grouping | `GRP1` | `GROUPING` | `©grp` |
| MusicBrainz work ID | `TXXX:MusicBrainz Work Id` | `MUSICBRAINZ_WORKID` | custom `MusicBrainz Work Id` |

A custom M4A field is a freeform atom: `----:com.apple.iTunes:` and the name.
