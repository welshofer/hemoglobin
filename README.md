# Hemoglobin

A small image and PDF viewer for Apple silicon Macs. Open one file,
a selection, or a folder. Browse with the arrow keys, pinch to zoom, or
double-click a photo to inspect it at pixel scale. You can also review and
rename PDFs in place without changing their contents.

Blood implements the file/page state machine, stale-load rejection, zoom and
pan geometry, topic extraction and ranking, decode-size planning, filename
policy, build driver and `hgb` launcher. The
Objective-C host in `mac/` connects these to AppKit, Core Animation, ImageIO,
and PDFKit. There is no embedded web engine or separate runtime to install.

## Build and open

Use macOS 26 or newer on Apple silicon, Xcode 26 or newer with its macOS SDK selected, and
[Blood](https://github.com/anomalyco/blood/releases) with the matching `std-store`
on `PATH`. Developed with Blood 0.0.20. No checkout of the compiler is needed.

From the project root, with any previous build closed:

```sh
blood --version
xcrun --sdk macosx --show-sdk-version
blood run
open target/Hemoglobin.app
```

The build compiles the Blood engine into a static library, generates its C
header, builds both executables, creates the icon, and ad-hoc signs the bundle
for local use. It is not a notarized download. Hemoglobin registers as an
alternate viewer, not the default editor.

### Optional installation

Quit the app. Move `target/Hemoglobin.app` to `~/Applications` in Finder, or,
for a first installation:

```sh
mkdir -p "$HOME/Applications" "$HOME/.local/bin"
mv -n target/Hemoglobin.app "$HOME/Applications/"
ln -s "$HOME/Applications/Hemoglobin.app/Contents/MacOS/hgb" "$HOME/.local/bin/hgb"
```

The commands do not replace existing installations or links. Add
`$HOME/.local/bin` to `PATH` if necessary. Keep `hgb` inside the bundle and
symlink it rather than copying it. For viewing, the helper resolves the app beside
it and passes local files to macOS Launch Services. A successful exit means the open
request was accepted; document errors appear in the window.

```sh
hgb
hgb photo.heic "Field Notes.pdf"
hgb ~/Pictures/Trip
hgb -- -draft.png
```

Without installing, invoke `target/Hemoglobin.app/Contents/MacOS/hgb` directly.

## Rename downloaded PDFs

Open an ID-named arXiv PDF to see its readable title in the window subtitle
when a reliable title or first-page heading is available. The filename and
version stay visible. You don't need to rename the file to identify it.

Choose **File → Rename PDFs in Folder…** and select a folder. Review the
current name, proposed name and source for each file. If the folder includes
arXiv-style downloads, only those are checked by default. Use the checkboxes,
**Select All**, **arXiv Only** or **None** to adjust the selection.
**Show Proposals Only** hides skipped rows without changing which files
are checked. The full list returns when the operation finishes. Click
**Rename** to apply it. **Undo Renames** is available in the same window
until you close it; it won't overwrite a file that took the original name.

The command-line version **previews by default**:

```sh
hgb rename-pdfs --arxiv-only ~/Downloads
```

For example, `2406.12345v2.pdf` can become
`Light and Terrain - A Field Guide [arXiv 2406.12345v2].pdf`. After reviewing
the proposed names, run:

```sh
hgb rename-pdfs --arxiv-only --apply ~/Downloads
```

Omit `--arxiv-only` to consider all visible PDFs in the selected folder.
The filter recognizes ID-based filenames, not the download's origin.
The CLI runs locally without opening a window, using the invoking user's file
permissions. `--apply` **rescans** and renames all eligible files at that
point. Use the Mac review window for per-file choices and undo. The CLI prints
the changes but does not keep an undo history. Reopen a collection after
renaming its files externally.

Both interfaces prefer a usable PDF title and otherwise look for a prominent
heading on page one. A bare arXiv identifier, including an older one like
`hep-th/9901001v3`, is not a title. There is no network lookup, AI guess,
or OCR. Names are
sanitized and shortened to at most 220 UTF-8 bytes, preserving recognized
arXiv IDs and versions. Hidden files, subfolders, symlinks, undownloaded
placeholders, locked or unreadable PDFs, uncertain titles and conflicting
names are not renamed. Files are rechecked before each move and existing names
are never overwritten. Moves are independent: a failure does not roll back
successful renames. The CLI exits with `2` for usage errors, `1` for scan or
move failures, and `0` for a completed pass including reported skips.

## Viewing

Drag items onto the window or press **Command-O**. Each selection opens as a
collection in one window. Folder contents are sorted in Finder order, skipping
hidden files and subfolders. The viewer scans entries incrementally and stops
between entries if you close the window. Opening a single file does not scan its neighbors.
In a collection, **File → Open File in New Window** (**⌥⌘O**) opens just
the current file from the beginning. The two windows navigate independently.

### PDF folders

Open a folder containing PDFs to get three resizable panes:

1. **Categories** lists **All PDFs**, automatic topics with counts, and
   **arXiv**, **Uncategorized**, **Unavailable** or **Images** when applicable.
2. **Documents** shows the current selection as covers or a list. Switch with
   the two buttons above the documents. A readable title is shown when one is
   available; the original filename is in the tooltip. A stronger accent
   outline marks keyboard focus. The current document stays outlined when
   you move focus to the reader.
3. **Reader** shows the selected document with the same page layouts, text
   selection, zoom and navigation as when opening it directly.

Use **View → Sort Documents By** for filename, title, most pages or fewest
pages. The sort applies to this window's documents pane, not to files on disk.
Unknown page counts sort last. **Original Order** restores the opening order
used by the file navigation shortcuts, even after a rename.

Press **⇧⌘F** to narrow the documents pane by title, PDF author or filename.
When available, the author appears in the cover tooltip. The heading shows
how many files match in this category. With no results, **Clear Filter**
restores the list and the current selection. Typing
doesn't move the reader, even when nothing matches. If the same results
remain in order, their covers stay in place. Return opens the first
match; Escape clears the filter. With a grid or list item selected, press
Return to move keyboard focus into the reader and page through the document.
Changing categories also clears the text.
File shortcuts still navigate the entire active category.

Changing the category keeps the current PDF, page and zoom if it still matches.
Otherwise the reader opens the first result in the displayed sort order.
**Option–Left/Right** moves
between files in the active category. **Option–Command–S** hides or restores
both browsing panes. Hidden panes drop cover images and pause cover requests
without interrupting topic indexing. A PDF's Contact Sheet stays in the reader pane.

All PDFs are browsable while topics are built locally in the background.
Hemoglobin uses PDF keywords, subjects, arXiv stamps, titles and recurring
phrases in the opening text (up to two pages and 4,096 UTF-16 units total).
Explicit subjects can stand alone; inferred topics must recur across PDFs.
A PDF can belong to several groups. No OCR, Apple Intelligence, persistent
catalog or network service is required. The index lasts only for the window;
opening a folder does not rename or move anything.

Photo-only folders and direct selections of files use the original gallery.

### Reader shortcuts

| Action | Shortcut |
| --- | --- |
| Open files or folders / new window | ⌘O / ⌘N |
| File Information (open PDF or single-image view) | ⌘I |
| Previous / next image or PDF page | ← / → |
| Back / forward through visited locations in this PDF | ⌘[ / ⌘] |
| Previous / next file, even inside a PDF | ⌥← / ⌥→ or ⌥Page Up / ⌥Page Down |
| First / last file or page | Home / End |
| Jump to a file or page by number | ⌘L |
| Table of Contents in a PDF with an outline | ⌥⌘3 |
| Find in PDF / next match / previous match | ⌘F / ⌘G / ⇧⌘G |
| Use Selection for Find | ⌘E |
| Jump back to selected PDF text without zooming | ⌘J |
| Continuous Scroll / Single Page / Two Pages | ⌘1 / ⌘2 / ⌘3 |
| Contact Sheet | ⌥⌘6 |
| Hide / show / toggle thumbnails or folder browser | ⌥⌘1 / ⌥⌘2 / ⌥⌘S |
| Zoom in / out | ⌘+ / ⌘− |
| Actual size / zoom to fit | ⌘0 / ⌘9 |
| Zoom to selected PDF text | ⌘* |
| Rotate the single-image view right / left | ⌘R / ⇧⌘R |
| Hide or show the toolbar | ⌥⌘T |
| Full screen | ⌃⌘F |

Immediately left of the page navigator, click **Single**, **Continuous**,
**Two Up** or **Contact Sheet**. The active layout has a solid, accent-colored
icon; the other three are outlines. This also follows **View** menu choices
and keyboard shortcuts. In a PDF,
Continuous Scroll fits the width, Single Page fits a page, and Two Pages fits
a spread (1–2, 3–4, …). Left/right move by a spread in Two Pages. Manual
zoom carries across these layouts. For PDFs designed as a book, choose
**View → Show Cover Page Separately** in Two Up. Page 1 stands alone, then
pages 2–3 and 4–5 face each other. The setting lasts for that window.
For right-bound PDFs, **View → Show Spreads Right to Left** places the
earlier page on the right. Page numbers and navigation order don't change.

Turn off **View → Show Page Breaks** to read across PDF page boundaries
without gaps. Turn it back on to restore the original spacing in that window.

Click the page or file number, or press **⌘L**, to type a destination.
The number field and Custom Zoom accept decimal digits such as `２５` and
`٢٥` as well as `25`. Don't include a sign, separator or percent symbol.
Press **Return** to go there or **Escape** to cancel. In Two Up the field
shows the spread, but you can enter either page. With the toolbar hidden,
**⌘L** opens a dialog instead.

**Go → Table of Contents** opens a PDF's embedded chapter list. Expand
sections and choose a heading to reach its location, even on the current
page. The reader keeps your zoom. External actions are not
opened from the outline.

**File → File Information…** shows the file size and kind. PDFs include the
page count, permissions and any title or author in the metadata. The selected
page's cropped dimensions are shown in PDF points after rotation. In Contact
Sheet, select a page to inspect it without leaving the overview. For images,
compare the original dimensions with the current preview and see the source
color model and profile when available. **Preview bitmap** is the cost of
the displayed raster, including row padding, not total process memory.

Choose **Edit → Find…** to search selectable PDF text from the current page.
Or select a continuous passage on one page and press **⌘E**. **⌘G** then
advances past that occurrence. The query stays in this window.
Search ignores case by default. Choose **Match Case** from the magnifying
glass menu to distinguish capitalization until you close Find. Search wraps
at either end and stays within a page for each match. Press Return or
Shift-Return to move between matches. Using a page command while Find is
open cancels a pending match but keeps the query. The next search starts at
the destination. Escape in the
field or **Done** closes the row. Find reuses a separate PDF reader for hits.
A miss releases that reader and stops further scans until the query changes.
Clearing the field, dismissing Find or changing files also releases it.
Search runs locally without OCR and is
unavailable in Contact Sheet or if the PDF disallows text extraction.

Click the zoom percentage to choose a preset, enter a whole percentage with
**Custom Zoom…**, or choose **Zoom to Fit**. **Fit**
beside the percentage means the scale follows the window as you resize it.
**Zoom to Width** sets a fixed scale for a single photo or a PDF in Single
or Continuous. It includes PDF page spacing. Scroll vertically to read,
then choose **Zoom to Fit** to resume automatic sizing.
The same presets are available under **View → Zoom Levels**.

For an image collection, continuous and paired modes arrange the files; PDFs
in a file layout are represented by their first page. Open one to read it.

**Contact Sheet** shows pages of the current PDF or the files in an image
collection. It requests thumbnails only for visible rows. Scrolling reuses
overlapping cards and loads just the ones entering view. After a large
zoom-out, visible cards keep their image until a smaller preview is ready.
Pinch or use the
zoom commands to change the card size (50–250%; 100% resets the standard
size, fit adjusts the column count to the window). Click or use the arrow
keys to select. Up and Down move by row and stop at the first and last
rows. The current card stays outlined when focus moves away, and
VoiceOver can select a card with Press. Double-click or press Return to open the selection. Escape
goes back without moving your original selection.

An image's 100% scale maps one source pixel to one physical display pixel.
Pinch or Option-scroll in the single-image view to zoom under the pointer.
Drag to pan. **View → Flip Horizontal** and **Flip Vertical** mirror the
photo along the displayed axes, even after rotation. Flips and rotations
affect only the current view, reset on file changes, and never rewrite the
image. **View → Reset Image Orientation** removes all your turns and flips
without changing the zoom setting. Fit follows window size without enlarging small images. A
directly opened PDF gets a page sidebar; a multi-file selection gets a file
sidebar with covers.

## Current limits

- Viewing never edits files. Renaming is an explicit, separate action; it
  changes names, not PDF metadata. Locked PDFs require an unlocked copy.
- Raster formats depend on macOS ImageIO, including JPEG, PNG, HEIC, TIFF,
  GIF, WebP, and supported camera RAW formats. Only the first raster frame is
  shown. SVG uses the system image renderer, with a 16 MiB source limit.
- Image requests follow the viewport and display scale. Zooming can request
  more detail after the gesture settles. In Fit, if the required long edge
  drops to half the current decode or less, the reader swaps in a smaller
  bitmap without clearing the image. This also applies to visible photos
  in continuous and paired layouts. The request cap is 8,192 pixels on
  the long side and about 16.8 megapixels. **Reduced preview** means the
  requested zoom would exceed the available detail. Images larger than
  512 megapixels or 1,000,000 pixels on one side are refused.
- Each window preloads at most the adjacent images and requests thumbnails
  for visible rows. Hiding a gallery sidebar cancels its row requests and
  releases the row images. It skips speculative ImageIO decodes estimated to exceed
  the frame cache budget, without changing the displayed image's resolution.
  Image and thumbnail caches have 48 MiB and 12 MiB cost
  limits. These are eviction targets, not process memory ceilings; active
  frames, decoder scratch space and PDFKit are separate. When rereading a
  file, the viewer checks its filesystem identity, size and modification
  date before reusing a frame or file thumbnail. It doesn't watch for edits.
- The Mac app is sandboxed with user-selected read/write access for folder
  renaming, not blanket access to Downloads. It has no network entitlement.
  External web links in PDFs require confirmation.

## Checks and measurement

```sh
blood check
blood lint
blood test
blood run -- --test
target/Checks --samples target/Examples
target/Checks --benchmark
```

The native checks require a logged-in graphical session. They generate a
24-megapixel JPEG, an EXIF-rotated photo, a 1,000-page PDF and synthetic paper
downloads. A mixed folder exercises topic filtering, cover and list clicks,
divider resizing, renames and page preservation. The test executable alone
uses ScreenCaptureKit to verify
rendered pixels in its **own** windows. `--samples` saves the fixtures and
window snapshots to a **new** directory.

The optional benchmark compares the built Hemoglobin with Apple Preview on
the same generated 24 MP JPEG and 1,000-page PDF. It reports logical and
allocated bundle sizes in decimal MB. Each file gets one warm-up per app
and five measured runs, alternating launch order without flushing OS caches.
Each run opens a fresh instance and closes only that instance.

Launch time runs from the Launch Services request to the first normal
on-screen window, **not** first document paint. Two seconds later, the
benchmark records the main process's physical memory footprint, peak
footprint and cumulative user plus system CPU time since launch. It also
reports each process's first visible and sampled window sizes in points.
First-visible bounds may include the macOS opening animation. A difference
between the two observations doesn't establish that the app resized itself.
Only window sizes at memory sampling are compared across each measured pair.
Even equal outer dimensions don't imply equal canvas sizes or resize histories.
Shared services and helper processes aren't included. The separate
Hemoglobin-only timings measure in-process open and pixel confirmation;
the latter includes capture overhead and isn't a comparison with Preview.
