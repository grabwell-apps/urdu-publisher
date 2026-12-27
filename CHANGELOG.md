# Changes

## 0.1.1 (26 December 2026)

- Documents saved by newer InPage versions (such as InPage 4.1) now open; some of them stopped with "The document
  ends early".
- Emphasis styles (overline, box, pattern, reverse) are now saved the way InPage 4.1 reads them, so they look the
  same when the document is opened there.
- Prompting now fills the screen: the story in white on black, starting at the cursor's line. It waits until you
  press ↓ or +; ↓ and ↑ set the direction, + and − (main keys or keypad) change the speed in half steps (up to four steps),
  holding Space pauses, Page Up and Page Down jump a screen (with Control, to the start or end), and Esc, choosing
  Start Prompting again or switching to another window ends it.
- Snap to Guides and Lock Guides now belong to each window, like Show Guides: every document opens with Snap to
  Guides on and Lock Guides off.
- With the application set to right to left, the vertical ruler is now on the right of the pages and the vertical
  scroll bar on the left.
- User keyboards: double-click the top or bottom half of a key to clear just that half (right-click › Clear Key still
  clears the whole key), and Print… prints the keyboard from the editor.
- Find and Replace says "The search text is not found." instead of only beeping.
- Spelling: after you work in the document, the Change button becomes Resume and the other buttons wait until you
  press it. Choosing Spelling again with the panel open carries on.
- Word Count is now a small window that stays in front of your documents and keeps counting as you type, with
  a new Pages row.
- Index Entry is now a window that stays open while you work; it never puts the same marker twice in one place.
- Quranic Search: << and >> go to the previous and next Sura, < and > to the previous and next Aya, and each
  searches at once. A Sura found in another document of the folder is opened without asking.
- Auto Index takes lines of the form "text to find", a tab, "index entry", and files in any text encoding.
- Send Feedback shows hints in its fields, and Submit is available once all three are filled in.
- Automatic saving now saves your changed documents in place every 1 to 60 minutes (10 at first), as File › Save
  does, instead of writing copies into a folder. Documents that have never been saved are left alone. It is off
  until you turn it on in Settings › Saving.
- One previous version of each document is now kept by default (up to 20), as .B01, .B02 and so on, beside the
  document or in a folder you choose in Settings › Saving. If a previous version can't be written, the document
  isn't saved and File › Save tells you why.
- Collect for Output now saves a copy: your window stays on the original document.
- Before printing or saving as PDF, pictures whose files are missing or have changed are listed so you can locate
  them; OK goes on, Cancel stops.
- Text formatting follows InPage 4.1: the size list is 7–72 points; width goes from 10% to 2000%, 5% per Narrower or
  Wider; Increase and Decrease Line Height step half a point, starting from the font's own height; the Language list
  is Urdu or English.
- Tab leaders can be up to four characters of your own (such as `*-`), repeated across the gap.
- Paragraph breaks add Section and Chapter; in documents from InPage's full edition with sections, a Section
  paragraph starts the next section's page numbers.
- Insert › Date & Time… lists InPage's 15 formats first, then the Urdu ones, with the first one selected.
- InPage's symbol keys: ⌥1–⌥0, ⌥- and ⌥= type ➕ ➖ ✖ ➗ ⁼ ‰ ☆ ⁄ ﴿ ﴾ … ✱, and ⌃⌥1–⌃⌥0 type ✓ ✗ ✔ ✘ ” “ ☜ ✍ ✉ ✆, with
  a space before when needed. Your own ⌃⌥ keys replace them, and an Urdu keyboard's own ⌥ characters still type.
  The Symbols window starts with these symbols, ™ and ©.
- The Story Editor's type and print sizes can be anything from 1 to 1024 points.
- The arrow keys move picked objects 1 mm at a time (0.1 mm with Option) unless you changed the distances in Settings,
  which now take 0 to 72 points.
- With the Rotation tool, ↑ and ↓ turn the picked objects a degree at a time (a tenth with Option) about their
  middle.
- The link tool can link to a box in the middle of an empty chain: that box and the ones after it leave their chain
  and follow on. Linking to a chain that holds text now says so.
- Edit › Duplicate… takes up to 500 rows and columns and spacing up to 1620 points either way, and opens with 2 rows
  and 1 column each time.
- Edit › Unlock Objects unlocks everything picked when some objects are locked, copies of master objects included.
- Insert › Object Lock… takes any whole number, even one no object has yet.

## 0.1.0 (23 December 2026)

The first version of Grabwell Urdu Publisher, a free Urdu desktop publishing app for the Mac (macOS 14 or later,
Apple silicon).

- Opens, edits and saves InPage documents (`.inp`, templates `.int`, `.qps`); older InPage 1 and 2 files are
  converted as they open.
- Nastaliq and Naskh typing on the page with English mixed in; the InPage keyboard layouts can be installed for every
  app.
- Text boxes linked across pages and columns, master pages, facing pages, guides, rulers and text wrap.
- Paragraph and character style sheets, tabs, borders, lists, colours, kashida justification, kerning, hyphenation.
- Pictures (with crop, scale and rotate), drawn shapes, tables, index and table of contents.
- Urdu and English spell checking, find and replace, Urdu sorting, text recognition from scans.
- Printing with marks, tiling and separations; PDF, picture and HTML export; built-in help.

Not yet: footnotes and endnotes, sections and running heads, inline pictures and vertical text, which need sample
documents to match InPage exactly.
