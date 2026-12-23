# Grabwell Urdu Publisher

**Urdu desktop publishing on the Mac.** Type beautiful Nastaliq straight onto the page, lay out books, newspapers
and posters, and open, edit and save the InPage documents (`.inp`) you already have. Free, private, and made for
macOS.

![Grabwell Urdu Publisher with a page of Nastaliq and English text](docs/screenshot.png)

## Why Grabwell Urdu Publisher

Urdu publishing has long meant a Windows PC. Grabwell Urdu Publisher brings it to the Mac: your files from the office
open as they are, the keyboard you learned works the same way, and pages print and export the way you expect.

- **Your InPage files open on a Mac.** Open `.inp` documents and templates, edit them and save them back, so work can
  go between Mac and Windows. Files from InPage 1 and 2 open too.
- **Real Nastaliq on the page.** Urdu runs right to left, joins and stacks as Nastaliq should, and English mixes into
  the same line.
- **Type the way you already type.** Any Mac keyboard works, and one menu command installs the familiar InPage
  phonetic and other Urdu keyboard layouts for every app on your Mac.
- **Nothing leaves your Mac.** No account, no internet needed, no tracking.

## Features

**Writing**
- Urdu, Arabic and Persian in Nastaliq and Naskh, with English and numbers in the same paragraph
- Urdu and English spell checking as you type, word suggestions and completion, word count
- Find and Replace, Quranic Search by Sura and Aya, sorting paragraphs in Urdu alphabetical order
- Symbols, diacritics, dates and page numbers; a Story Editor that shows the whole text without the layout

**Layout**
- Text boxes linked across columns and pages, so text flows from one to the next
- Master pages, facing pages, single or double sided, margins and columns, guides and rulers
- Text that wraps around pictures and shapes; tables; index and table of contents
- Insert, delete and move pages; templates for work you do again and again

**Formatting**
- Paragraph and character style sheets, so a whole book changes with one edit
- Fonts, sizes, colours, outline and hatched text, underlines and boxes
- Justification with kashida for Naskh text, automatic kerning, hyphenation of English words
- Tabs with leaders, borders above and below paragraphs, bullets, numbering and multi-level lists

**Pictures and shapes**
- Import or place pictures, including Windows metafiles and older formats; crop, scale, rotate, move them in their box
- Rectangles, ellipses, rounded boxes, polygons, curves and freehand lines, with fills and borders
- Group, lock, stack and duplicate objects; read the text of a scanned page into the document (text recognition)

**Printing and export**
- Print with crop and registration marks, tiling for large pages, mirrored pages and colour separations
- Save as PDF (also with searchable text, or with text as outlines for printers), as pictures (PNG, JPEG, TIFF and
  more), HTML or ePub
- Collect for Output gathers a document with its pictures for the print shop

## Getting started

1. **Install.** Download the dmg from [Releases](https://github.com/grabwell-apps/urdu-publisher/releases), drag the
   app to Applications and follow `INSTALL.txt`. The app isn't signed with an Apple Developer ID, so the first time
   you open it, go to System Settings › Privacy & Security and click "Open Anyway".
2. **Open or start a document.** Double-click an `.inp` file, or choose File › New… and pick the page size, margins,
   columns and number of pages. Help › Sample Document opens a short example to try things on.
3. **Type Urdu.** Click in the text and type. To use the InPage keyboard layouts, choose Help › Install InPage
   Keyboards…, log out and in again, then add them in System Settings › Keyboard › Input Sources. Edit › Language ›
   Toggle Language (⌃⇧Space) switches between Urdu and English as you type.
4. **Format.** Select text and use the formatting bar above the page, or Format › Character… and Paragraph…. Save
   your choices as style sheets with Format › Style Sheets….
5. **Add pictures and shapes.** File › Place… puts a picture on the page at its own size; the tools on the left draw
   text boxes, picture boxes and shapes. Format › Runaround… sets how text flows around them.
6. **Print or share.** File › Print… (⌘P), File › Save as PDF… (⇧⌘E) or File › Export Page….

Help › Keyboard Shortcuts lists every key; Help › How To… walks through common jobs: a headline, a book, a ghazal, a dictionary, aeraabs, files for the web.

## Working with InPage documents

- Grabwell Urdu Publisher opens InPage documents (`.inp`), templates (`.int`) and `.qps` files, and saves in the
  InPage 3 format. File › Save a Copy for InPage 3… makes a copy in the exact form InPage 3 itself writes.
- Documents keep the font names they were made with. On the Mac, Nastaliq text is shown with macOS's own Nastaliq
  font (Noto Nastaliq Urdu) and other fonts with the closest Mac font; you can also point the app to a folder of
  your own fonts in Settings.
- Lines are laid out again only where you edit, so the rest of a document keeps the line breaks it was saved with.
- Not supported yet: footnotes and endnotes, sections with running chapter headings, pictures inside a line of text,
  and vertical text. Documents that use them may not show those parts correctly yet.

## Privacy

Grabwell Urdu Publisher works fully offline. It has no account, collects no data and sends nothing anywhere. Text
recognition runs on your Mac. Help › Send Feedback… only prepares an e-mail in your mail app for you to send.

## Questions

**Is it really free?** Yes. It's open source under the MIT licence.

**Which Macs does it run on?** Apple silicon Macs with macOS 14 (Sonoma) or later.

**Will my pages look exactly as they do on Windows?** Text, layout, colours and pictures come across as saved. InPage's
own fonts aren't part of macOS, so Nastaliq is drawn with the Mac's Nastaliq font, which is close but not identical;
where you edit, lines are laid out again with that font.

**Is this InPage?** No. InPage is a trademark of its owner. Grabwell Urdu Publisher is an independent app, not made or
endorsed by them, and uses none of InPage's code, fonts or other material.

## Building from source

```sh
./scripts/build-app.sh            # → build/Grabwell Urdu Publisher.app
nice -n 15 swift test -j 2        # unit tests
```

The code is in three parts: `InpFormat` reads and writes documents, `Composer` lays out and draws pages, and
`MacApp` is the app itself. The Urdu spelling word list in `Packaging/Dictionaries` is from urduhack/urdu-words (MIT);
its notice is in `Packaging/Licenses`.

## Licence

MIT: see `LICENSE`. Changes are listed in `CHANGELOG.md`.
