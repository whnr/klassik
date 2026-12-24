# Tagging

Klassik reads the tags that the server sends and never changes them. Your tags are the truth. MusicBrainz and Wikidata only fill gaps, such as composition dates. Klassik keeps no catalogue of its own. When data is missing, fix it in your files or upstream.

This page names the tags that Klassik expects. It tells how Klassik groups tracks and what a missing tag does. The tag names are those of [Picard](https://picard-docs.musicbrainz.org/en/appendices/tag_mapping.html). Klassik reads only OpenSubsonic standard fields. We verified the facts below on Navidrome 0.64.2.

## Terms

- **Work**: a composition that one composer wrote, such as a symphony or one étude. Klassik is built around the work.
- **Movement**: one part of a work that has its own track.
- **Recording**: one performance of a work, as the tracks of that work on one album.
- **Album**: the release that a recording comes from. One album can hold several works, and one work can be on several albums.
- **Set**: works that share a GROUPING tag, such as the Nocturnes, Op. 9.

## Tags

| Tag | MP3 (ID3v2.4) | FLAC | M4A | Example |
| --- | --- | --- | --- | --- |
| COMPOSER | TCOM | COMPOSER | ©wrt | `Johannes Brahms` |
| WORK | TIT1 and TXXX:WORK | WORK | ©wrk and freeform WORK | `Symphony No. 4 in E minor, Op. 98` |
| MOVEMENTNAME | MVNM | MOVEMENTNAME | ©mvn and freeform MOVEMENTNAME | `Allegro non troppo` |
| MOVEMENT | TXXX:MOVEMENT | MOVEMENT | freeform MOVEMENT | `1` |
| MOVEMENTTOTAL | TXXX:MOVEMENTTOTAL | MOVEMENTTOTAL | freeform MOVEMENTTOTAL | `4` |
| TITLE | TIT2 | TITLE | ©nam | `Symphony No. 4 in E minor, Op. 98: I. Allegro non troppo` |
| CONDUCTOR | TPE3 | CONDUCTOR | freeform CONDUCTOR | `John Eliot Gardiner` |
| PERFORMER | TMCL, role and name | PERFORMER=`Name (role)` | freeform PERFORMER, `Name (role)` | `orchestra`: `Orchestre Révolutionnaire et Romantique` |
| ARRANGER | TIPL `arranger` | ARRANGER | freeform ARRANGER | `Franz Liszt` |
| GROUPING | GRP1 | GROUPING | ©grp | `Nocturnes, Op. 9` |
| DATE | TDRC | DATE | ©day | `1999-11`, the recording date |
| GENRE | TCON, one value each | GENRE, one field each | ©gen, one value each | `Classical`, `Orchestral`, `Romantic` |
| MusicBrainz Work Id | TXXX:MusicBrainz Work Id | MUSICBRAINZ_WORKID | freeform MusicBrainz Work Id | the ID of the whole work |
| ALBUM, ALBUMARTIST, DISC, TRACK | TALB, TPE2, TPOS, TRCK | same names | ©alb, aART, disk, trkn | |

Rules for each tag:

- **COMPOSER**: one composer per work, with one spelling across the library. Two composers on one track make a third composer, named with both names. For an arrangement, COMPOSER is the original composer and ARRANGER the arranger.
- **WORK**: the same text on every track of the work, on every album. `Symphony No. 4` and `Symphony no. 4` are two works.
- **MOVEMENTNAME**: the name alone, with no number and no work. An oratorio number can stay in the name: `17a. "Glory to God"`.
- **MOVEMENT**: the position of the movement in the work, a whole number. Navidrome reads `17a` as 17.
- **MOVEMENTTOTAL**: the number of movements of the whole work, not of the tracks that you have.
- **PERFORMER**: give each performer a role, such as `violin`, `soprano`, `orchestra` or `choir`. Navidrome sends the role as the subRole.
- **DATE**: the recording date or year, not the release date. Put the release date into RELEASEDATE.
- **GENRE**: several values are fine. Klassik gives no meaning to their order. Put `Classical` first: clients that read one genre only see the first value.
- **MusicBrainz Work Id**: the ID of the whole work, not of a movement. Put it on all tracks of the work or on none. It works only with a WORK tag and a composer.

Pitfalls:

- MP3: write the movement number as TXXX:MOVEMENT and the total as TXXX:MOVEMENTTOTAL. Navidrome drops the standard MVIN frame.
- M4A: write the freeform MOVEMENT and MOVEMENTTOTAL atoms. Navidrome ignores ©mvi and ©mvc.
- MP3 needs ID3v2.4 for several values in one frame. Navidrome splits a v2.4 frame at its null separators.
- Navidrome does not send COMPOSERSORT, and a track names its composer with no sort name. So Klassik sorts a composer by the last word of the name: `Ludwig van Beethoven` sorts under B. A sort name from the server wins over this rule.
- Navidrome does not send a composition date. Klassik looks it up in MusicBrainz and Wikidata.

## Grouping

Klassik builds its index on the phone from the tags of the classical tracks.

- **Work**: tracks with the same MusicBrainz Work Id are one work. A track without a composer ignores the ID. Without an ID, tracks with the same composer and the same WORK text are one work. Without a WORK tag, each album of a composer is one work.
- **Recording**: the tracks of one work on one album, in disc and track order. A track that the server holds twice, with the same disc, track and title, plays once.
- **Movement**: one track of a recording. Its row shows MOVEMENTNAME, else TITLE.
- **Composer**: the composer name that the server sends. Without one, the track has no work page and no composer page, only its album (see [Tracks without a composer](#tracks-without-a-composer)).
- **Set**: the tagged works of one composer that share a GROUPING tag fold into one row. A set of one work shows as a work.
- **Album**: the tracks of one server album. Navidrome can split one album when its tracks carry different release dates. Klassik joins these parts again when they share ALBUM and ALBUMARTIST and no disc and track number occurs twice.
- **Performers**: a recording shows its conductor, soloists and ensembles. A performer is an ensemble when the role or the name holds a group word. Examples: orchestra, choir, quartet, consort, Philharmoniker. Arranger and lyricist show below them. A track with no performer tag shows its ARTIST as tagged. Klassik adds ARTIST only when it holds no name that a role tag already gives.
- **Recording year**: the earliest DATE of the tracks. The work page lists recordings newest first, after your favourites.

## Classical tracks

Klassik shows only classical tracks. A list of classical rules in Settings decides which tracks count. A track matches when one rule matches. A rule matches when all of its checks match. The default rules:

1. Genre contains `Classical`.
2. Genre contains `Klassik`.
3. Has a work and has a movement.

The genre text matches anywhere in a value and ignores case, so `Classical > Orchestral` matches. An album counts when more than half of its tracks match. Then all of its tracks count, and no other track counts. So the album decides, not the single track.

## Complete and partial recordings

Klassik tells from MOVEMENT and MOVEMENTTOTAL whether a recording holds the whole work. Track numbers decide nothing.

- **Complete**: the recording is one track without movement tags. Or the tags give a total, and every movement number from 1 to the total is there.
- **Partial**: the tags give a total, and a movement number from 1 to the total is missing. Each partial recording says `3 of 5 movements`. With the default settings, the work page lists partial recordings below the others. A composer page lists a work whose recordings are all partial under Partial works. A set stays under Works, also when all its recordings are partial.
- **Neither**: without MOVEMENTTOTAL, Klassik cannot tell. The recording stays in the main list, but it does not count as complete.

So always set MOVEMENT and MOVEMENTTOTAL. Only then does Klassik show which recordings lack movements. The Daily pick takes only complete recordings and albums.

## Missing tags

| Tag missing | What Klassik does |
| --- | --- |
| COMPOSER | The track has no work page and no composer page, also with a WORK tag or a MusicBrainz Work Id. Search finds its album, not a work. It is not in the Chronology. |
| WORK | Each album of a composer becomes one work, named after the album. The composer page says so under its works. The work is not in the Chronology and gets no composition date. |
| MOVEMENTNAME | The movement row shows TITLE. |
| MOVEMENT or MOVEMENTTOTAL | Klassik cannot tell complete from partial (see above). |
| MOVEMENTNAME, MOVEMENT and MOVEMENTTOTAL | The track has no movement. The default rule "Has a work and has a movement" does not match. One of the three tags is enough for it. |
| Genre with `Classical` | The track matches only through another rule, such as WORK and MOVEMENT tags. It also counts when its album counts. |
| CONDUCTOR, PERFORMER | The recording shows ARTIST as tagged, with no role. Performer pages and roles do not know the names. |
| DATE | The recording has no year. It sorts after the dated recordings. |
| GROUPING | Each work of the set shows as a work of its own. |
| MusicBrainz Work Id | Klassik looks for the work in MusicBrainz by its WORK tag. For a composer with several such works, it first compares the tag with the composer's listed works. It matches by catalogue number, such as `Op. 98`, else by the words of the title. Without a match there, it searches by the composer's surname and the catalogue number. An unclear match waits in Settings under To Confirm. |

## Titles

A classical TITLE tag often holds the work and the movement in one line, such as `Symphonie Nr.3 Es-Dur "Eroica": I. Allegro con brio`. Klassik does not edit this line. It takes each name from its own tag:

| Name in the app | Tag | Example |
| --- | --- | --- |
| Work title | WORK, as written | `Symphonie Nr. 3 Es-Dur, Op. 55` |
| Movement | MOVEMENTNAME; without it, TITLE | `Allegro con brio` |
| Track of an album without WORK tags | TITLE, as written | `Liebesleid` |
| Line under the work title | the part that all TITLE tags of the first recording share, when it differs from WORK | `Symphonie Nr.3 Es-Dur "Eroica"` |

So the movement row shows no work name, key or nickname. These stay in the TITLE tag, and the rules below use them.

## Nicknames

A nickname, such as "Eroica", is part of the work. Navidrome has no tag of its own for it: it adds TIT3 to the title.

- Klassik finds a nickname in quotes in the part that all TITLE tags of one recording share. A single track counts up to its first colon.
- The quotes can be `"…"`, `“…”`, `„…“`, `«…»`, `»…«` or `‘…’`.
- Quotes in a movement name, after the shared part, do not count. `Sonata: II. "Marcia funebre"` gives no nickname.
- Search finds the work by its nicknames as it does by its title. A row found only by a nickname shows `Nickname: …`.
- A WORK tag that holds the nickname, such as `Symphonie Nr. 3 Es-Dur „Eroica“, Op. 55`, needs none of this.

## Tracks without a composer

A work needs a composer, and Klassik never makes one up. So a track without a composer has no work page and no composer page, even with a WORK tag or a MusicBrainz work ID. The listener reaches it through its album. Klassik ignores the work ID, because the ID could put the track under the composer of another track.

## Search

Search matches the start of each word. It ignores case and diacritics.

- Sections run in this order: Composers, Works, Albums, Performers. Albums holds only albums. A recording shows only inside its work.
- Works rank in four steps: the title starts with the first word of the text; the title or a nickname holds every word; the composer or the set matches; a track title matches.
- A work or album found by a track title shows a line `Track: …`. A track with a WORK tag and a composer finds its work. Any other track finds its album.
- A nickname needs quotes in the title to be found (see [Nicknames](#nicknames)).
- Search has no alias list and no catalogue prefixes. `op67` does not find `Op. 67`, and `K. 626` does not find `KV 626`.
