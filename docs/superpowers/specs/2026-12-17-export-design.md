# Export to PDF and CSV

Date: 2026-12-17. Mac only in this version.

## Intent

The owner can take what a page shows out of Mossad as a file: a designed PDF to read, print, or hand to someone,
and a CSV where the page is a list of rows. The first use is a person: one PDF that is the whole person page, good
enough to print before a meeting. After it, the same Export works on a meeting, the Analytics page, and every other
page that has content.

## Goals

- One Export function with the same place and the same words on every page: the three-dot More menu at the top
  right of the toolbar row, and the File menu.
- A PDF that looks designed: one type scale, one set of gaps, real text (it can be selected and searched), page
  numbers, and no block cut in a bad place.
- A CSV that Excel, Numbers, and Google Sheets open with no step: UTF-8, typed cells, dates that sort.
- The export says what the page says. Each export is made with the page's own pure rules, read through
  `ChatTools`, never with a second rule.

## Non-goals

- The iPhone, the MCP, and the server have no export in this version. The core is shared, so they can come later.
- No options sheet. Where two forms make sense (a meeting with or without its transcript), the menu has two items.
- No tagged PDF (accessibility structure) in this version.
- No export of Screens (pictures), the Log (it has Copy), Settings, and the Coach's Findings, Knowledge, and
  Settings pages.

## Anti-goals

- An export must never show more than the app shows. The coach's read of a person follows the app's show rule
  (`CoachPeople.showsRead`, never a `doNotProfile` person). No voice fingerprint, no share token, link, or PIN, no
  key, no server address.
- A PDF never names the app, as a share page never does: it may be handed to the person it is about. No app name
  in the page, the footer, or the PDF's metadata.
- No network. A file is written only where the owner picked.
- A meeting in a Delete, or one that left for another profile, is in no export (`ChatTools` already leaves both
  out).

## Where it is

- **The More menu.** `PageToolbar` shows a three-dot menu before the search of everything whenever the page has
  offers. A page that has its own More menu (Meetings, People, a share's detail) shows the same items inside its
  menu instead, so no row has two three-dot buttons. The items are one group with the header "Export".
- **The meeting page.** Its download button goes; "Open note" and "Show note in Finder" move into the More menu,
  after the Export group.
- **The File menu.** The same offers, as "Export Profile as PDF…"; the first PDF offer has Shift-Command-E. With
  no offer, one disabled "Export…".
- **The save.** A save panel with a suggested name; the file is written whole (atomic). Nothing else happens on
  success. A failure shows one alert with plain words. The log gets one line with the kind, the format, and the
  page or row count, never a name, a title, or a path.

## What each place offers

The offers come from one pure rule, `ExportCatalog.offers`, from the window's `NavigationPlace` and a few facts
that the place does not hold.

| Place | Menu item | Format | Content |
| --- | --- | --- | --- |
| People, a person open | Profile as PDF… | PDF | The whole person page; see below |
| People, a person open | Meetings with Sam as CSV… | CSV | Every row of the Meetings tab |
| People | All people as CSV… | CSV | The People list: name, job title, department, company, addresses, meetings, last met, time together, talk time |
| Meetings, a written meeting open | Meeting as PDF… | PDF | Header, summary, topics, action items, decisions, the owner's points, bookmarks |
| the same | Meeting with transcript as PDF… | PDF | The same, then the transcript on a new page |
| the same | Meeting analytics as PDF… | PDF | The Analytics tab: what stood out, talk time by person, the numbers with their usual values |
| the same | Transcript as CSV… | CSV | time, seconds, speaker, text |
| the same, with action items | Action items as CSV… | CSV | owner, item, state when known |
| Meetings, an invite open | Before this meeting as PDF… | PDF | The prep page (`MeetingPrep`), with the owner's points |
| Meetings | Meeting list as CSV… | CSV | The list as it shows now (search and filter applied): date, start, end, minutes, title, platform, kind, tags, people, action items, decisions, source |
| Recurring, a series open | Series report as PDF… | PDF | `SeriesReport`: the one line, key numbers, next-time points, history, people, stats, open items |
| the same | Series history as CSV… | CSV | One row per past meeting |
| Recurring | Recurring meetings as CSV… | CSV | The list as it shows now |
| Analytics | Analytics report as PDF… | PDF | The page for the chosen period: the numbers, "How you communicate" with its four charts and sentences, and the page's other groups |
| Analytics | Meetings in this period as CSV… | CSV | One row per meeting from `MeetingFacts` |
| Tasks | Tasks as PDF… / Tasks as CSV… | both | The owner's tasks as the page groups them |
| Bookmarks | Bookmarks as PDF… / Bookmarks as CSV… | both | Meeting, time, note, what was said |
| Shares | Shares as CSV… | CSV | Title, created, expiry in words, has a PIN (yes or no), views; never a token, a link, or a PIN |
| Coach › Weekly review | Weekly review as PDF… | PDF | The page |
| Coach › Goals | Goals as PDF… | PDF | Each goal with its progress and chart |
| Chat, a chat open | Chat as PDF… | PDF | The questions and answers in order |

A meeting that is not written (recording, in work, failed) has no meeting offer. A notes-only meeting has the
same offers; its PDF says "From Gemini notes" in the header and holds "Notes by Gemini" where the note has it.
The meeting PDFs hold nothing of the coach: no review, no rating.

## The person profile PDF

In this order; a group with nothing to show is left out, never shown empty.

1. **Header.** A monogram circle with the initials, the eyebrow "Person profile", the name, then "Job title ·
   Department · Company" and the addresses. Four figures: meetings (with "spoke in 14, invited to 3"), last met,
   how often (with "6 in the last 90 days"), time together.
2. **Next time I see Sam.** The open points as a checklist.
3. **How to present to Sam.** The persona card, in a tinted card, only where the app shows it; else the older
   brief by the same show rule; else nothing.
4. **By the numbers.** Their talk time, average talk share, action items, first heard; then "Together": the usual
   time, the owner's talk share one to one and in groups as bars, open tasks for them.
5. **Topics** as chips, and **Often with** as bars.
6. **How you two talk.** The Analytics tab: who starts, questions, cut-ins, reply times.
7. **Tasks.** Their action items and the owner's promises to them, each with its meeting and day.
8. **What you confirmed.** The Knowledge tab.
9. **Meetings.** A table, newest first: date, title, length, "spoke" or "invited". At most 200 rows, then one line
   "and 37 earlier meetings".

For the owner's own page the groups that need another person are left out, as on the page. With two saved people
of one name, the numbers by name say so in one note line, and the coach's notes by name are left out, as
`read_person` does. The Voice tab is not in the PDF.

## The look of a PDF

One design for every PDF, made by one composer from a document of blocks.

- **Page.** US Letter (612 × 792 pt) where the Mac's measurement system is US, else A4 (595 × 842). Margins: 56
  left and right, 54 top, 58 bottom. White paper.
- **Type.** The system font. Eyebrow 8.5 semibold, uppercase, tracking 0.8, accent. Title 24 semibold, tracking
  −0.3. Subtitle 10.5 with 15 leading, secondary. Section label 8.5 semibold, uppercase, tracking 0.8, secondary,
  under a 0.5 pt hairline. Subsection 10.5 semibold. Lead 12 with 17.5 leading. Body 10 with 15. Secondary 9 with
  13. Note 8 with 11, tertiary. Figure value 17 semibold with an 8 uppercase label. Table header 8 semibold
  uppercase secondary; table cell 9.5 with 13.
- **Color.** Ink #1C1A17, secondary #6B665E, tertiary #746F66, hairline ink at 12%, fill ink at 4.5%, accent
  #A84D14, accent tint #C2601E at 8%, done green #1E8E5A.
- **Gaps.** 22 after the header, 22 before a section's hairline, 12 from the hairline to the label, 9 from a label
  to its content, 7 between paragraphs, 6 between list rows, 8 between figures, 14 between blocks of one section.
- **Header.** Monogram circle 44 pt (accent tint, initials 16 semibold accent) left of the eyebrow, title, and
  subtitle lines; with no monogram the text starts at the margin. The figures are a row of equal tiles (fill,
  radius 7, 12 padding), at most 4 in a row.
- **Footer, every page.** A hairline, then the document's footer text at the left and "2 / 5" at the right, both 8
  tertiary. The footer text is the title and "Exported Dec 17, 2026".
- **Blocks.** Section, subsection, text (lead, body, secondary, note), list (bullet, number, or check box; each
  row has its text, an optional second line, and an optional right-hand note), facts (label and value in two
  columns), tiles, tags (chips, radius 9), bars (label, track 6 pt high, value), chart (a line with its points,
  an optional usual band, the first and last date, the low and high value, a title, and a caption; two charts in a
  row), table, card (tinted, radius 9, 14 padding), quote (a 2 pt rule at the left, then who and when), transcript
  (a 44 pt time column; the speaker's name in semibold when the speaker changes, the owner's in accent; the text
  under it), and a page break.
- **Breaks.** A section label stays with what follows it. Text splits between lines, never with one line alone at
  the foot or the head of a page. A list row, a table row, a tile row, a bar, a chart, and a card do not split;
  one that is taller than a whole page splits where it must. A table's header row repeats on each page.
- **Text.** Any language and emoji, by the system's fallback fonts. A long word or link wraps inside its column.
  Text is drawn as text.

## CSV

- UTF-8 with a byte order mark, CRLF line ends, a header row.
- A field with a comma, a quote, or a line end is quoted; a quote is doubled.
- Cells are typed. A number is written with a point and no grouping. A date is `2026-12-12`, a date with a time
  `2026-12-12 14:05`, in the Mac's time zone. A length is minutes as a number. A value that is not known is an
  empty cell, never 0.
- A text cell that starts with `=`, `+`, `-`, `@`, a tab, or a return gets a `'` before it, so a sheet never runs
  a title or a spoken line as a formula. Number and date cells are never changed.

## File names

`Sam Carter - Profile.pdf`, `2026-12-12 Weekly sync.pdf`, `2026-12-12 Weekly sync - Transcript.csv`,
`Tasks 2026-12-17.csv`. Characters that a file name cannot hold (`/ : \` and control characters) become a space,
runs of spaces become one, and the name is at most 120 characters before the extension.

## How it is made

- `Packages/MossadCore/Sources/MossadCore/Export/`: `ExportDocument` and its blocks (pure values), `ExportTable`
  with `CSVWriter`, `ExportFileName`, `ExportPage`, `ExportCatalog` (the offers of a place), `PDFComposer` (layout
  and drawing with Core Text and Core Graphics, no AppKit view, so it runs off the main thread and in tests), and
  one file per group of exports as extensions of `ChatTools` (`ChatTools+ExportPerson.swift`, and so on). Each
  export is a pure function from what `ChatTools` reads to a document or a table.
- `App/`: the menu items, the File menu, the save panel, and `AppController+Export.swift`, which makes the
  `ChatTools` the app's chat uses (the app's own persona switch), builds off the main actor at utility priority,
  and writes the file. An export is light; it may run during a call.
- The export reads only. It writes nothing but the file the owner asked for. Mossad does not track that file: a
  later Delete of the meeting does not remove it.

## Tests

- The catalog: each place and its offers, as a table.
- CSV: quoting, the formula guard, typed cells, the byte order mark, line ends.
- File names.
- The composer: page counts, every text of a document found in the PDF's text, a section label never last on a
  page, a table header on each page of a long table, a block taller than a page, an empty document.
- Each export: from made-up records, the document's blocks hold what the page's rule gives, and what must never
  be there is not (a read of a `doNotProfile` person, a share token, a meeting that left).
- `ExportSamplesTests` writes each PDF from made-up data to the folder in `MOSSAD_EXPORT_SAMPLES` when it is set,
  for a look by eye; it is skipped otherwise.
