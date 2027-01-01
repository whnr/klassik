# Klassik

An iPhone player for classical music on an OpenSubsonic server. The listener looks for a work first, then picks a performance of it.

## Language

### Music

**Work**:
A composition that a composer wrote, such as a symphony or one étude. It is the primary object of the app.
_Avoid_: Piece, song

**Movement**:
One part of a work that has its own track, such as the Adagio of a symphony.
_Avoid_: Track, part

**Movement name**:
The name of a movement alone, such as "Adagio - Allegro non troppo": no number and no work. A section of a larger movement is a movement of its own; a library that wants "Ib" puts it into the name. Sources: [OpenSubsonic Movement](https://opensubsonic.github.io/docs/responses/movement/), [Picard tag mapping](https://github.com/metabrainz/picard/blob/master/picard/formats/vorbis.py), [MARC 21 field 240 $n/$p](https://www.loc.gov/marc/bibliographic/bd240.html).
_Avoid_: Movement title, track title

**Movement number**:
The position of a movement in its work, a separate tag beside the movement name. It is never part of the name.
_Avoid_: Track number

**Numbered work**:
A work where at least half of the movement names begin with their own number, such as "Nr. 1, Chor" or "III. Allegro". Klassik adds no movement number to it.

**Recording**:
One performance of a work, as the tracks of that work on one album.
_Avoid_: Performance, version

**Album**:
The release that a recording comes from. The listener can browse the collection by album and make an album a favourite. The default way to a recording is still through its composer and work.
_Avoid_: Disc, CD

**Reference recording**:
The first recording in the list of a work: the first favourite recording, else the first that a favourite lifts, else the newest. It plays when the listener plays the work.
_Avoid_: Default recording

### Classical filter

**Classical filter**:
The conditions that decide which albums are classical. An album counts when most of its tracks match.
_Avoid_: Classical rules, rule, check

### Views

**Tab**:
One of the top-level parts of the app that the listener moves between: Library, Chronology and Search. Settings opens from the Library toolbar.
_Avoid_: Place, section, area

**Library**:
The tab that holds the listener's own collection. Its first page leads to every way through the collection. Everything on it comes from the listener's own collection, favourites and listening. The listener sets up what it shows. The default is calm.
_Avoid_: Home, homepage, Browse, Shelf, Stack

**Row**:
One section of the Library. The listener picks what it shows and its form: a strip of faces, a strip of covers, or tiles. Klassik names it from its settings. The term belongs to the Library only.
_Avoid_: Section, shelf, widget

**Library form**:
How a row draws its items: a strip of faces, a strip of covers, or tiles.
_Avoid_: Style, layout

**Page form**:
How a list page draws its items. The listener picks it in Filters where a page offers more than one. Grid: pictures with the name under each, 2 covers or 3 faces across. Rich list: one line with picture, name, facts and count. Compact list: name and count only. Grouped list: a rich head line with its items beneath, as on Favourites.
_Avoid_: View, layout, nested list

**Best known**:
An order of composers or performers by how well known they are beyond the library. Klassik never shows the score, and people without data come last. The listener chooses it.
_Avoid_: Popularity, ranking, top, well known

**Complete**:
A recording is complete in one of two cases. It is one track without movement tags. Or its tags give a movement total, and every movement up to that total is in the library. Other recordings are not complete. An album is complete when the tags prove this for each work on it. A track without a WORK tag gives no proof. Track numbers decide nothing.
_Avoid_: Full, whole, entire

**Partial**:
A recording is partial when its tags prove a movement is missing. They give a movement total, and a movement number from 1 to the total is absent. A recording that is neither complete nor partial stays in the main list of the work page. The work page lists partial recordings below the others.
_Avoid_: Incomplete, excerpt, fragment

**Daily pick**:
One recording or album that the Library shows for the day. The Library holds at most one Daily pick, at any place the listener puts it. Klassik draws it at random from a saved search that the listener chooses. Only a complete recording or album counts. It changes at most once a day. The listener cannot see past or coming picks.
_Avoid_: Recommendation, suggestion, shuffle

**Chronology**:
The tab that shows one composer's works by year, among the composers of their time. Its overview shows all composers.
_Avoid_: Timeline, History

**Active years**:
The years from a composer's work period start in Wikidata until their death. Before them, the Chronology draws the line dim.
_Avoid_: Career, working life

**Contemporary**:
A composer in the library whose active years overlap those of the composer in focus, 10 years before and after. Without a work period start, the window of the focus composer is their whole life, with no buffer. The dates of the works do not decide who is a contemporary.
_Avoid_: Neighbour, peer

**Page**:
A view about one thing, such as a composer, work, recording, album or performer. A link pushes it onto the stack of the current tab.
_Avoid_: Screen, detail view

**List page**:
The one page of one type, such as Composers, Performers or Albums. A row title opens it filtered and sorted like the row. A link tile opens it whole.
_Avoid_: General page, type page, browse page

**Link list**:
A row of link tiles. Each tile leads to one list page and shows its count.
_Avoid_: Shortcuts, menu

**Results page**:
The results of Search for one term, such as a genre, opened from a list page. It saves nothing.
_Avoid_: Search page, filtered search

**Stack**:
The pages a listener opened in one tab, in order. Back leaves the top page, and Forward brings it back until another page opens. A link always pushes a page, also one that the stack holds.
_Avoid_: History, trail, breadcrumbs

**Work page**:
The page of one work: its composer, then the Recordings and About tabs. Each recording has its own cover, and the work page has none. About holds the lead of the Wikipedia article that the MusicBrainz work ID names.
_Avoid_: Work screen

**Recording page**:
The page of one recording: its cover, performers, album and one row for each movement. It has the player's layout, but it must not look like the player while another recording plays.
_Avoid_: Player, work page

**Album page**:
The page of one album: its works and their tracks in disc order. It has the player's layout.
_Avoid_: Disc page, release page

**Composer page**:
The page of one composer: a picture, the Wikidata description and years, then the Works and About tabs. About holds the bio and every credit.
_Avoid_: Artist page, composer screen

**Performer page**:
The page of one conductor, soloist or ensemble. It has the composer page's layout, with the Albums and About tabs.
_Avoid_: Artist page, musician page

**Role**:
What a person or group does on a recording, as the tags name it: conductor, soprano, piano, orchestra, choir. The listener can browse performers by role.
_Avoid_: Instrument, sub-role, part

**Genre**:
A label from the tags of a track. A track carries one to many genres. Klassik gives no meaning to their order or style.
_Avoid_: Category, period, form

**Term**:
One value in a condition, such as a genre, a composer, "contains Classical" or "has a work". A genre value carries no facet, because the app does not know which value is the period.
_Avoid_: Search term, rule, check, token, criterion

**Condition**:
One row of a search or of the classical filter. It holds one or more terms, and it narrows what the other conditions leave.
_Avoid_: Set, group, clause, step

**Recent search**:
A search that the listener made, kept on the device with its text and its conditions. The empty Search page lists them, newest first.
_Avoid_: History, suggestion

**Saved search**:
A search that the listener keeps. It keeps its text and conditions and never clears, and its recordings follow the collection. It can be a row on the Library or the source of the Daily pick.
_Avoid_: Pinned search, smart playlist, recent search

**Result**:
One row that Search shows: a composer, performer, work or album that matches the search.
_Avoid_: Hit, match, item

**Search session**:
The time from the first text or condition until the x pill clears the search. One search session is one recent search.
_Avoid_: Query, visit

**Set**:
Works that share a GROUPING tag, such as Etudes, Op. 10. A set folds into one row that opens in place.
_Avoid_: Group, cycle, collection

**Scope**:
The kind of term that the filter sheet lists: genres, composers, conductors or performers. A scope with an empty field lists every term of that kind.
_Avoid_: Facet, category, tab

**Timeline**:
The bar on the screen edge that shows the whole work or album that plays, one segment for each movement or track. It is always on screen, and the listener scrubs on it.
_Avoid_: Rail, edge bar, progress bar

**Mini player**:
The pill at the end of the timeline, in the tab bar row: play/pause and the square cover. The cover opens the player.
_Avoid_: Now playing bar

**Player**:
The overlay that slides up from the bottom and fills the screen. It shows the queue item that plays. The cover on the mini player opens it. A slide down restores the page underneath. Any tab tap restores that tab’s last page. The tab bar and the mini player stay visible above it.
_Avoid_: Now playing, playback screen

**Queue item**:
One thing in the queue: a recording, or a whole album. When it ends, the next queue item takes the player.
_Avoid_: Track, entry

### First steps

**Onboarding**:
The way from the first launch to the first composer page: welcome, connect, classical filter, first composer.
_Avoid_: Setup, wizard, tour

**Sample server**:
The public server with free recordings that a listener can try without a server of their own.
_Avoid_: Demo server, demo, trial

**Tip**:
One hint that stands at the control it speaks of, the first time that the control is on the screen.
_Avoid_: Tooltip, coach mark, popover

**Tagging guide**:
The page in the app that names the tags that Klassik needs and counts the albums that have them.
_Avoid_: Help, manual

### Listener data

**Heard**:
A movement is heard when it played for half its length, or for four minutes when that is shorter. A recording is heard when more than half of its movements are heard: 2 of 3, 3 of 4, 3 of 5.
_Avoid_: Played, listened, scrobbled

**Favourite**:
A composer, performer, work, recording or album that the listener marks as liked. It has no scale.
_Avoid_: Mark, like, love, rating

**Listening note**:
A note that the listener attaches to a position in one recording. The same note does not fit another recording of the work, because tempos differ.
_Avoid_: Timeline tag, timeline comment, bookmark

### Offline

**Offline**:
The state in which Klassik cannot reach the server. The app names its cause: this iPhone has no network, or the server does not answer. The library stays whole; only recordings and albums on this iPhone play.
_Avoid_: Offline mode, no connection, disconnected

**On this iPhone**:
A recording or album whose every track is complete on the device, as a download or in the music cache. A partial track never counts. A playlist is on this iPhone with any of its tracks.
_Avoid_: Available offline, cached, local, downloaded (for the union)

**Download**:
A recording or album that the listener asked to keep. The music cache never drops it.
_Avoid_: Saved, pinned, kept
