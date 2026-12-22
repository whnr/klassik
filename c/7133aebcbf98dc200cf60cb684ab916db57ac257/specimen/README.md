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
- `library.html`: the Library tab, drawn from a list of rows (`library.js`, `library.css`). `?rows=all` draws every row kind; `?rows=composers,albums` draws the kinds named. `?edit=1` opens the edit sheet on load; `?edit=row` opens the settings of the Composers row; `?edit=empty` adds a row with nothing to show. The edit sheet is `library-edit.js` and `library-edit.css`; its Filter level is the Search filter sheet (`filters.js`, `filters.css`). The specimen bar has Reset rows. A pull from the top runs the sync line (`library-sync.js`): `?sync=pull`, `tracks`, `rules`, `saving`, `covers`, `people`, `works` or `failed` opens a state, and `?lang=de` shows its German texts.
- `work.html`: a work page, with the Recordings and About tabs of the person page. About holds the Wikipedia lead. `?work=<composer>|<work>` picks another work. `?tab=about` opens About. `?about=pending` shows About before the background pass has looked the work up.
- `player.html`: a recording or album page. `?embed=player` is the player overlay. `?recording=<id>` or `?album=<id>` picks another.
- The cover, full screen: a tap on the cover of a recording or album page, or of the player, opens it. `player.html?cover=open` opens it on load; `player.html?playing=recording&overlay=open&cover=open` opens it from the player. A person picture opens in the same viewer: `person.html?picture=open`.
- Live note range approval: `player.html?playing=recording&overlay=open&note=create`. Use `note=edit` for editing. Scrub, then tap Start here or End here. The draft is a thin outline on the bar and updates before Save. Cancel restores the saved mark. Overlapping notes stack in lanes.
- `notes.html`: the listening notes of the playing row (viewing, creating, editing) and the Undo toast, in English and German (`?lang=de`). `?state=toast` shows the toast above the tab bar, for approval. `notes.js` and `notes.css` hold the shared parts; the player page draws the same notes. The shared frame holds the toast for notes and Library links.
- `chronology.html`: one composer among the contemporaries, and the overview (`?level=overview`). Some works start as favourites; a favourite set on a work page shows as an accent dot at once.
- `search.html`: Search and its Filters sheet, built on the shared frame. Its results are the shared page lines of the list pages, in Search's sections and order. A sentence under the find field counts them and links each section. `?filters=example` opens it on three conditions, with the third marked and the Performers picker open. Scroll the sheet to see the picker stick under the header.
- `list.html`: the shared list page frame, with the Composers and Performers pages. The frame uses English. `?kind=performers` picks the page, `?sort=best` or `heard` its sort, and `?form=compact` or `grid` its form. `?state=today`, `filtered`, `empty`, `no-match`, `keyboard`, `long`, `accessibility` or `favourites` opens a review state. `?find=<text>` fills the find field. `?sheet=settings`, `filter`, `sort` or `form` opens the shared sheet. The specimen bar switches states. `?kind=albums` or `recordings` opens a cover page, with `?sort=newest`, `az`, `year` or `heard`, `?form=grid` or `rich`, `?lang=de` for German and `?state=missing` for missing dates and a missing cover. The Favourites state checks mixed counts and section links only. The Today state shows the section links of a people page. Its page design stays in its own specimen bead.
- `person.html`: a composer or performer page. `?name=<artist name>`. Its page menu holds Choose Another Person; `?name=Kurt Bauer` shows a wrong Wikidata match, and `?match=open` opens Choose Person.
- `values.html`: the Genres and Roles pages, plain value lines on the list page frame, in English and German (`?lang=de`). `?kind=genres` or `roles` picks the page. `?state=filtered`, `no-match` or `empty` opens a review state; `?find=<text>` fills the find field. A genre opens the Results page: `search.html?term=genre:<name>`, Search for that term on the Library stack, which saves nothing. A role opens Composers or Performers.
- `?library=` changes the specimen tags on every page and every link carries it: `tagged` adds the real lyricists and the arranger of four works (the Library, list and Roles pages start with it), `case` also writes a genre and a subRole in lower case, `plain` removes every subRole. `search.html?library=plain&filters=roles` shows the empty Roles scope.
- `onboarding.html`: Onboarding, from the first launch to the first composer: `?step=welcome`, `connect`, `filter` or `composer`. A tap on the main button of each step opens the next. `?step=connect&state=failed` shows a failed sign-in. From the first composer on, the route goes on in the composer, work, recording and player pages.
- `filter.html`: the Classical Filter page of Settings. Onboarding shows the same page with Continue. The page is `classical-filter.js` and `classical-filter.css` on the chip paragraph and picker of Search (`filters.js`). `?state=nowork`, `zero`, `empty`, `typing` or `lacks` opens a review state.
- `settings.html`, `lookup.html`, `storage.html`, `server.html`, `filter.html`, `swipe.html`: Settings and its pages.
- `tokens.html`: the token sheet: every colour in the four themes, contrast, type scale, spacing, radius, size and motion.
- `sheet.html`: the shared sheet frame at its two levels, and its rules. `sheet.css` and `sheet.js` hold the frame. `filters.js` and `filters.css` hold the filter sheet that Search and the Library edit sheet share.
- `menu.html`: the page menu, one page per variant, drawn open. `?for=recording`, `album`, `work`, `player` or `person`; `?state=none`, `downloading`, `downloaded` or `offline`.

The pill at the top belongs to the specimen, not to the app. It sets the timeline edge, room, accent, player look, contrast, Dynamic Type size and what plays. The settings stay in the URL.

## Files

- `specimen.css`, `specimen.js`: the frame and the components. Pages read tokens only; a fixed value is chrome that iOS fixes.
- `page-lines.js`: the rich page line of a person, work, album or recording, which list pages and Search share.
- `library.*`, `pill.*`, `overlay.*`, `timeline.css`, `cover.*`, `picture.*`: the Library rows, the mini player, the player overlay, the timeline, the cover room and the person picture.
- `../tokens.css`: written by `design/scripts/tokens.py` from the token files. `design/scripts/palette.py` solves the colours from their contrast targets; `check.py` proves the pairs.
- `../marks/fermata.svg`: the favourite mark and the master of its SF Symbol. `FermataMark.swift` draws and scales it.
- `../fonts/`: [Wittgenstein](https://github.com/jrgdrs/Wittgenstein) by Jörg Drees, SIL Open Font License (`OFL.txt`), for page titles and section headings at weight 500.
- `data/`: the Navidrome responses and the Wikidata facts that the pages show (see `data/README.md`).

## Conventions

- A comment names the shared part, such as "the shared sheet frame", never a file name. In every tracked file except Markdown, `design/scripts/check.py` refuses a comment (`//`, `#`, `/* */`, `<!-- -->`) with a file name of type `.html`, `.css` or `.js` in parentheses.
- To check a theme by script, open the page with `?theme=dark` or `?theme=light`. The URL parameter survives every look control. Setting `data-theme` on the root element after load also works, but a look control resets it. `emulateMedia` alone does not switch the pages.

## Variants

A look under review adds its variants to `variants/variants.json` or `variants/looks.json`; `?variant=<name>` or `?look=<name>` loads them. When Flo decides, the winning values go into the token files and the base files, and the variant files go.

## Run

Preview stamps every CSS and JavaScript link with the deployed git SHA. Pages on disk use plain links; no manual stamp is needed.

In `design/`, run `python3 -m http.server 8765 --bind 0.0.0.0` and open `http://<laptop>:8765/specimen/`. Covers and pictures load from Wikimedia Commons.

The Preview workflow publishes the specimen of every push to `gh-pages`: `/c/<sha>/specimen/` for one commit, `/b/<branch>/specimen/index.html` for the newest push of a branch. The bot comments the links on the pull request. Forks are not published.

The specimen approximates native glass, display corners and system gestures. The installed app is their check. With each UX change, update the affected pages and run `design/scripts/lint.sh`.
