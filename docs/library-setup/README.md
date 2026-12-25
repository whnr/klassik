# Library setup format

The Library tab is a list of rows that the listener sets up. This is the stored form of that list. Klassik keeps it
in the device file of each server account, under the key `library`, next to favourites and notes. The format is plain
JSON, so that an export or the iCloud sync can carry it without code from the app.

`schema.json` is the JSON Schema (draft 2020-12) of versions 1 to 3. `example.json` is a valid document.
`scripts/library_setup_check.py` checks the schema, the example and the Swift enum names. The `library-setup` job of
`test.yml` runs it.

## Document

| Field     | Type   | Meaning                                       |
|-----------|--------|-----------------------------------------------|
| `version` | number | `3` when a condition holds a `favourite` or `unheard` term, else `2` when one holds a role term, else `1`. |
| `rows`    | array  | The rows in tab order, top first.             |

## Row

| Field        | Meaning                                                                                        |
|--------------|------------------------------------------------------------------------------------------------|
| `id`         | A string, unique in the document. The app writes a UUID, and `default-<kind>` for default rows. |
| `kind`       | `pick` (Daily pick), `composers`, `performers`, `works`, `recordings`, `albums`, `favourites`, `added` (Recently added), `heard` (Recently heard), `saved` (Saved search), `links` (Link list), or `iphone` (On this iPhone). |
| `source`     | What the row lists: `library`, `composers`, `performers`, `works`, `recordings` or `albums`. The five kinds that list one thing name it. The other kinds use `library`. |
| `searchText` | The search text of a saved search row, or of the saved search that a Daily pick draws from.      |
| `conditions` | The filter. Terms of one condition join with "or"; conditions join with "and". A term is `{"kind": "genre" or "composer" or "conductor" or "performer" or "role" or "iphone" or "favourite" or "unheard", "name": "..."}`. A role term names a subRole as tagged, or `conductor`, `lyricist` or `arranger`. A role term needs version 2. A `favourite` or `unheard` term tests the item of the row itself, not its recordings, and needs version 3. |
| `sort`       | `random`, `best` (Best known), `newest`, `heard` or `az`.                                       |
| `form`       | `faces`, `covers` or `tiles`.                                                                   |
| `count`      | Items shown: 6, 9 or 12 for a strip, 3, 6 or 9 for tiles.                                        |
| `links`      | The checked links of a link list, in order. Empty for other kinds.                              |
| `linkOrder`  | Optional. Every link of a link list, checked or not, in the order of its settings, so that an unchecked link keeps its place. The app writes it at the first edit of the links. When it is missing, or its order differs from `links`, the checked links come first. |
| `page`       | Optional. The form of the list page that the row title opens: `grid`, `rich` or `compact`. A missing value, or a form that the page does not offer, opens the page's standard form. |

A document holds at most one row of kind `pick`.

Version 2 adds role terms. The app writes the lowest version that holds the rows. Builds 0.26 to 0.28 drop a version 1
row with a role term, but builds 0.26 to 0.30 keep a whole version 2 document and show their default rows.

Version 3 adds the terms `favourite` (Favourites) and `unheard` (Never heard). A build that reads versions 1 and 2 only
keeps a whole version 3 document and shows its default rows.

## Reading

- A reader refuses a document with a `version` that it does not know, or that it cannot read as a document with a
  `version` and `rows`. It shows its default rows, and it writes the document back unchanged when it saves the
  device file for another reason.
- A reader drops a row that it cannot read: an unknown `kind`, an unknown value, a repeated `id`, or a second `pick`.
- A reader fills a missing field with the start value of the row's kind.
- A reader also accepts a condition as a map, `{"anyOf": [...]}`. An older build can copy that form from a backup.
- A reader of a known version ignores a field that it does not know. When the reader edits the rows, it writes each
  row without that field, so an older build loses the field at its next edit.

## Changing the format

A change that old readers can still read, such as a new optional field, keeps the version. An old reader loses that field at its next edit of the rows. Any other change raises
`version`, changes `schema.json` and `example.json` in the same commit, and keeps a reader for the old version.
