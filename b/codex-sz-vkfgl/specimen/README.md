# Design

The specimen is the design reference of Klassik: what is decided, in light, dark and Increase Contrast. The pages on screen are the reference. A rule that a page cannot show is a short comment in that page's HTML. Claret is the default accent.

## Principles

- The work comes first. An album only tells where a recording comes from.
- Klassik shows the listener's own library and picks nothing for them.
- Everything is ready before a page opens. No page waits for the network.
- Facts read as prose, with no separator glyphs.
- Native iOS first: system tabs, stacks, sheets, glass and gestures.
- The phone is the judge. The checks cannot judge looks.

## Pages

- `index.html`: the Library tab and the frame of every page, with links to every page.
- `library.html`: the Library tab, drawn from a list of rows (`library.js`, `library.css`). `?rows=all` draws every row kind; `?rows=composers,albums` draws the kinds named. `?edit=1` opens the edit sheet on load; `?edit=row` opens the settings of the Composers row; `?edit=links` opens those of the link list; `?edit=empty` adds a row with nothing to show. The edit sheet is `library-edit.js` and `library-edit.css`; its Filter level is the Search filter sheet (`filters.js`, `filters.css`). The specimen menu has Reset rows. A pull from the top runs a sync in the status pill (`library-sync.js`): `?sync=pull`, `tracks`, `rules`, `saving`, `done` or `failed` opens a state, and `run` plays a whole sync.
- `work.html`: a work page, with the Recordings and About tabs of the person page. About holds the Wikipedia lead. `?work=<composer>|<work>` picks another work. `?tab=about` opens About. `?about=pending`, `service`, `offline`, `stay`, `article`, `none` or `uncertain` opens each lookup state. The Rite of Spring in the Work menu shows a long article.
- `player.html`: a recording or album page. `?embed=player` is the player overlay. `?recording=<id>` or `?album=<id>` picks another. `?playing=rite` plays a work with more than ten movements, and `?album=4PYXmm1vLt0jIG465BRRWP` shows it on its album page: the movement numbers turn Arabic. `?notes=export`, `import`, `imported` or `refused` opens a step of the notes file of a recording.
- `tags.html`: the Tags page of a recording or an album, from Tags and Grouping in the page menu. `player.html?tags=open` goes on to it. `?show=passion`, `odd`, `album`, `symphony`, `single` or `untagged` draws a sample, `?track=<number>` opens a track and `?tagrows=all` shows the second proposal. `tags.js` compares the tags.
- The cover, full screen: a tap on the cover of a recording or album page, or of the player, opens it. `player.html?cover=open` opens it on load; `player.html?playing=recording&overlay=open&cover=open` opens it from the player. A person picture opens in the same viewer: `person.html?picture=open`.
- Live note range approval: `player.html?playing=recording&overlay=open&note=create`. Use `note=edit` for editing. Scrub, then tap Start here or End here. The draft is a thin outline on the bar and updates before Save. Cancel restores the saved mark. Overlapping notes stack in lanes.
- `notes.html`: the listening notes of the playing row (viewing, creating, editing) and the Undo toast, in English and German (`?lang=de`). `?state=toast` shows the toast above the tab bar, for approval. `notes.js` and `notes.css` hold the shared parts; the player page draws the same notes. The shared frame holds the toast for notes and Library links.
- `chronology.html`: one composer among the contemporaries, and the overview (`?level=overview`). `?composer=<name>&to=<name>` shows the motion between two composers: a tap on the Chronology tab goes there, and the next tap goes back. Some works start as favourites; a favourite set on a work page shows as an accent dot at once.
- `search.html`: Search and its Filters sheet, built on the shared frame. Its results are the shared page lines of the list pages, in Search's sections and order. A sentence under the find field counts them and links each section. `?filters=example` opens it on three conditions, with the third marked and the Performers picker open. Scroll the sheet to see the picker stick under the header.
- `list.html`: the shared list page frame, with the Composers and Performers pages. The frame uses English. `?kind=performers` picks the page, `?sort=best` or `heard` its sort, and `?form=compact` or `grid` its form. `?state=today`, `filtered`, `empty`, `no-match`, `keyboard`, `long`, `accessibility` or `favourites` opens a review state. `?find=<text>` fills the find field. `?sheet=settings`, `filter`, `sort` or `form` opens the shared sheet. The specimen menu switches states. `?kind=albums` or `recordings` opens a cover page, with `?sort=newest`, `az`, `year` or `heard`, `?form=grid` or `rich`, `?lang=de` for German and `?state=missing` for missing dates and a missing cover. The Favourites state checks mixed counts and section links only. The Today state shows the section links of a people page. Its page design stays in its own specimen bead.
- `person.html`: a composer or performer page. `?name=<artist name>`. `?personLookup=pending`, `portrait`, `ready`, `service`, `offline` or `stay` shows the lookup state. Its page menu holds Choose Another Person; `?name=Kurt Bauer` shows a wrong Wikidata match, and `?match=open` opens Choose Person. `?match=open&offline=network` shows Choose Person without a network. `?set=open` opens the first set of `?name=Frédéric Chopin`: the system disclosure, marked `MOCK`, because iOS draws the real one.
- `values.html`: the Genres and Roles pages, plain value lines on the list page frame, in English and German (`?lang=de`). `?kind=genres` or `roles` picks the page. `?state=filtered`, `no-match` or `empty` opens a review state; `?find=<text>` fills the find field. A genre opens the Results page: `search.html?term=genre:<name>`, Search for that term on the Library stack, which saves nothing. A role opens Composers or Performers.
- `?library=`, a link parameter for the checks, changes the sample tags on every page and every link carries it: `tagged` adds the real lyricists and the arranger of four works (the Library, list and Roles pages start with it), `case` also writes a genre and a subRole in lower case, `plain` removes every subRole. `search.html?library=plain&filters=roles` shows the empty Roles scope.
- `onboarding.html`: Onboarding, from the first launch to the first composer: `?step=welcome`, `connect`, `filter` or `composer`. A tap on the main button of each step opens the next, and Back opens the step before. `?welcomeData=stored` shows Delete All Data on Welcome, and `&confirm=delete` opens its confirmation. `?step=connect&state=failed` shows a failed sign-in. From the first composer on, the route goes on in the composer, work, recording and player pages.
- `filter.html`: the Classical Filter page of Settings. Onboarding shows the same page with Continue under the chips. The page is `classical-filter.js` and `classical-filter.css` on the chip paragraph and picker of Search (`filters.js`). `?state=nowork`, `zero`, `empty`, `typing` or `lacks` opens a review state.
- `settings.html`, `lookup.html`, `storage.html`, `server.html`, `filter.html`, `swipe.html`: Settings and its pages.
- The swipe of a list row is one shared mock in `specimen.js` and `specimen.css`, marked `MOCK`. iOS draws the real swipe. Every list row with swipe actions uses it: drag a row sideways. `?swipe=lead` or `?swipe=trail` opens the first row of a page that has that edge.
- `guide.html`: How to Tag, the tagging guide. `?state=signedout` shows it before sign-in, without counts. `?missing=composer`, `work`, `genre`, `movement` or `number` lists the albums that lack a tag.
- The tips: each stands at the control that it speaks of and shows the first time that the control is on the screen. `?tip=<name>` opens one, also after it has shown: `favourite` (a person page), `recordings` (`work.html`), `timeline` (any page while music plays), `note` (`work.html?overlay=open`), `lines` (`chronology.html`), `rows` (`library.html`), `filters` (`search.html`) or `back` (any page with Back). `?tips=on` turns the tips on and links carry it on; `?tips=new` also starts them afresh. Onboarding turns them on. The standard iOS bubble uses plain glass, round corners and an arrow at its control.
- The status pill under the title of Library and Chronology: one pill that changes its words in place, for a sync (`?sync=`), the first lookups (`?progress=composers`, `performers`, `works`, `dates`, `covers`, `paused`, `waiting`, `wikidata`, `musicBrainz`, `lowData` or `server`) or an offline state (`?offline=network`, `server` or `stay`). `library.html?sync=run&progress=composers` shows a sync and then the lookups. `library.html?opening=drop` or `offline` plays the start of the app in real time. A tap on it opens the detail, and `?detail=open` opens it on load. Search shows the same pill while Klassik is offline; `?offlinelook=line` compares a quiet line.
- Back and Forward: `?way=ahead` opens any page of a tab with a page ahead, `?way=none` with none. On a first page (`library.html`, `chronology.html`, `search.html`) both leave nothing behind, and `?way=behind` opens it from another tab. `?firstpage=none` compares a first page without the two buttons. Real taps go on from each state.
- `tokens.html`: the token sheet: every colour in the four themes, contrast, type scale, spacing, radius, size and motion. `?section=motion` opens it on the four motion types.
- `sheet.html`: the shared sheet frame at its two levels, and its rules. `sheet.css` and `sheet.js` hold the frame. Every sheet has the one head of `specimen.css` and `specimen.js`, drawn as the system bar. `filters.js` and `filters.css` hold the filter sheet that Search and the Library edit sheet share.
- `menu.html`: the page menu, one page per variant, drawn open. `?for=recording`, `album`, `work`, `player` or `person`; `?state=none`, `downloading`, `downloaded` or `offline`.

The island at the top belongs to the specimen, not to the app: a fake Dynamic Island labelled Specimen, with a cog beside it. The cog opens the specimen menu. Top to bottom, it holds the prototypes under review, the prototypes of this page, a divider, the states of this page and the states of every page: room, contrast, accent, text size, timeline edge, Back and Forward, what plays, the player open on load, network and music on this iPhone. A state that needs a reload waits for Apply; the other states apply at once. Every state stays in the URL, so a link opens the same state. The parameters above stay valid for links.

A design PR makes every new state reachable by touch in this menu, also one that a tap or a gesture opens. One comment that mentions `@whnr` links each of them: one line for each state, with a full link to the branch preview and what to expect. The owner taps a link on a phone, looks, and taps the next.

## Files

- `specimen.css`, `specimen.js`: the frame and the components. Pages read tokens only; a fixed value is chrome that iOS fixes.
- `island.css`, `island.js`: the specimen island and its menu.
- `way.js`: the way through the pages of a tab, and the forward button, which always stands beside Back on every page with a tab bar.
- `page-menu.css`, `page-menu.js`: the page menu. The work, player and person pages always have it.
- `tips.*`: the tips, their texts and standard bubble. `library-sync.js`: the pull and what the status pill says. `progress-line.js`: the first lookups and their detail.
- `page-lines.js`: the rich page line of a person, work, album or recording, which list pages and Search share.
- `library.*`, `pill.*`, `overlay.*`, `timeline.css`, `cover.*`, `picture.*`: the Library rows, the mini player, the player overlay, the timeline, the cover room and the person picture.
- `../tokens.css`: written by `design/scripts/tokens.py` from the token files. `design/scripts/palette.py` solves the colours from their contrast targets; `check.py` proves the pairs.
- `../marks/fermata.svg`: the favourite mark and the master of its SF Symbol. `FermataMark.swift` draws and scales it.
- `../fonts/`: [Wittgenstein](https://github.com/jrgdrs/Wittgenstein) by Jörg Drees, SIL Open Font License (`OFL.txt`), for page titles and section headings at weight 500.
- `data/`: the Navidrome responses and the Wikidata facts that the pages show (see `data/README.md`).

## Conventions

- Every motion runs on one of the four types of the token file: `inPlace`, `open`, `rise` or `glide`. All four are the standard iOS spring without bounce. `design/scripts/check.py` refuses a motion with its own time or curve. Only an endless loop, such as the marquee, has its own time.
- A comment names the shared part, such as "the shared sheet frame", never a file name. In every tracked file except Markdown, `design/scripts/check.py` refuses a comment (`//`, `#`, `/* */`, `<!-- -->`) with a file name of type `.html`, `.css` or `.js` in parentheses.
- To check a theme by script, open the page with `?theme=dark` or `?theme=light`. The URL parameter survives every look control. Setting `data-theme` on the root element after load also works, but a look control resets it. `emulateMedia` alone does not switch the pages.

## Prototypes

A prototype under review is an entry in `variants/prototypes.json`: a label, the CSS and JavaScript that it adds, optional options, and the pages it belongs to. An entry without pages is a use case for every page. Its name is its URL parameter (`?<name>=on`), and links carry it. The root element gets the attribute `data-<name>` with its value. A page adds its own prototype rows and states with `K.states(rows)`. When Flo decides, the winning values go into the token files and the base files, the entry and its files go, and a state that the decided design keeps moves to the states.

## Run

Preview stamps every CSS and JavaScript link with the deployed git SHA. Pages on disk use plain links; no manual stamp is needed.

In `design/`, run `python3 -m http.server 8765 --bind 0.0.0.0` and open `http://<laptop>:8765/specimen/`. Covers and pictures load from Wikimedia Commons.

The Preview workflow publishes the specimen of every push to `gh-pages`: `/c/<sha>/specimen/` for one commit, `/b/<branch>/specimen/index.html` for the newest push of a branch. The bot comments the links on the pull request. Forks are not published.

The specimen approximates native glass, display corners and system gestures. The installed app is their check. With each UX change, update the affected pages and run `design/scripts/lint.sh`.
