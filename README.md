# Hemoglobin

A small, read-only image and PDF viewer for Apple silicon Macs. Open one file,
a selection, or a folder. Browse with the arrow keys, pinch to zoom, or
double-click a photo to inspect it at pixel scale.

Blood implements the file/page state machine, stale-load rejection, zoom and
pan geometry, decode-size planning, build driver, and `hgb` launcher. The
Objective-C host in `mac/` connects these to AppKit, Core Animation, ImageIO,
and PDFKit. There is no embedded web engine or separate runtime to install.

## Build and open

Use macOS 15 or newer on Apple silicon, Xcode with its macOS SDK selected, and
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
symlink it rather than copying it. The helper resolves the app beside it and
passes local files to macOS Launch Services. A successful exit means the open
request was accepted; document errors appear in the window.

```sh
hgb
hgb photo.heic "Field Notes.pdf"
hgb ~/Pictures/Trip
hgb -- -draft.png
```

Without installing, invoke `target/Hemoglobin.app/Contents/MacOS/hgb` directly.

## Viewing

Drag items onto the window or press **Command-O**. Each selection opens as a
collection in one window. Folder contents are sorted in Finder order, skipping
hidden files and subfolders. Opening a single file does not scan its neighbors.

| Action | Shortcut |
| --- | --- |
| Open files or folders / new window | ⌘O / ⌘N |
| Previous / next image or PDF page | ← / → |
| Previous / next file, even inside a PDF | ⌥← / ⌥→ |
| First / last file or page | Home / End |
| Jump to a file or page by number | ⌘L |
| Continuous Scroll / Single Page / Two Pages | ⌘1 / ⌘2 / ⌘3 |
| Contact Sheet | ⌥⌘6 |
| Hide sidebar / show thumbnails / toggle | ⌥⌘1 / ⌥⌘2 / ⌥⌘S |
| Zoom in / out | ⌘+ / ⌘− |
| Actual size / zoom to fit | ⌘0 / ⌘9 |
| Zoom to selected PDF text | ⌘* |
| Hide or show the toolbar | ⌥⌘T |
| Full screen | ⌃⌘F |

Choose a layout from **View** or the grid button in the toolbar. In a PDF,
Continuous Scroll fits the width, Single Page fits a page, and Two Pages fits
a spread (1–2, 3–4, …). Left/right move by a spread in Two Pages. Manual
zoom carries across these layouts. Click the zoom percentage for presets.
For an image collection, continuous and paired modes arrange the files; PDFs
in a file layout are represented by their first page. Open one to read it.

**Contact Sheet** shows pages of the current PDF or the files in an image
collection. It only requests thumbnails for visible rows. Pinch or use the
zoom commands to change the card size (50–250%; 100% resets the standard
size, fit adjusts the column count to the window). Click or use the arrow
keys to select. Double-click or press Return to open the selection. Escape
goes back without moving your original selection.

An image's 100% scale maps one source pixel to one physical display pixel.
Pinch or Option-scroll in the single-image view to zoom under the pointer.
Drag to pan. Fit follows window size without enlarging small images. A
single PDF gets a page sidebar; a collection gets a file sidebar with covers.

## Current limits

- This milestone is a viewer. It does not write, annotate, or convert files.
  Locked PDFs require an unlocked copy.
- Raster formats depend on macOS ImageIO, including JPEG, PNG, HEIC, TIFF,
  GIF, WebP, and supported camera RAW formats. Only the first raster frame is
  shown. SVG uses the system image renderer, with a 16 MiB source limit.
- Image requests follow the viewport and display scale. Zooming can request
  more detail after the gesture settles. The request cap is 8,192 pixels on
  the long side and about 16.8 megapixels. **Reduced preview** means the
  requested zoom would exceed the available detail. Images larger than
  512 megapixels or 1,000,000 pixels on one side are refused.
- Each window preloads at most the adjacent images and requests thumbnails
  for visible rows. Image and thumbnail caches have 48 MiB and 12 MiB cost
  limits. These are eviction targets, not process memory ceilings; active
  frames, decoder scratch space and PDFKit are separate.
- The viewer is sandboxed for user-selected, read-only access. It has no
  network entitlement. External web links in PDFs require confirmation.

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
24-megapixel JPEG, an EXIF-rotated photo, additional image fixtures, and a
1,000-page PDF. The test executable alone uses ScreenCaptureKit to verify
rendered pixels in its **own** windows. `--samples` saves the fixtures and
window snapshots to a **new** directory.

The optional benchmark briefly opens fresh instances of Hemoglobin and Apple
Preview with synthetic files. It requests termination only of the new
instances, not existing sessions. It measures Launch Services request to
first normal on-screen window, **not** first document paint. It separately
measures in-process Hemoglobin open time and time through a successful pixel
check, including capture overhead. OS caches are not flushed. Compare on the
same machine, keeping those measurements distinct.
