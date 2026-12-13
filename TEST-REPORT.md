# Margin 1.5 verification

The screen rendering test uses 16-point Avenir at 242% zoom and 2× display scale. It checks solid and antialiased glyph pixels, saves while the screen text layer is active, and reopens the PDF to check the visible text and link. Cursor tests cover magnification direction changes and gesture completion.

## Earlier 1.4 verification

The Insert Text checks exercised the page-click editor, color change and deletion. Reopening and rasterizing the saved PDF verified visible colored multiline text. Additional checks covered all four resize handles, a matching PDF web link, link removal and the existing reader and tab tests.

## Earlier 1.3 verification

Automated mouse events exercised pause and restore for every annotation tool, middle-button dragging, and releasing the button outside the page. Rotation checks covered saving and reopening a marked PDF, preserving its adjacent page and exercising Undo and Redo. The reader and native tab checks passed.

## Earlier 1.2 verification

The 1.2 checks cover marker alignment on selectable text, unselectable pages, reverse drags and three zoom levels. Native window tests cover creating and detaching a tab. In the running app, the tab-bar plus opened a welcome tab, choosing a PDF replaced that tab, the fit control changed modes and Add Color produced a ninth swatch. The full offscreen PDF window test stopped in the system PDFKit tile renderer.

## Earlier 1.1 verification

Tested on Apple Silicon with macOS 27.2 and the Swift 6 command-line toolchain. Tests used generated files and a separate preferences domain. The user's installed app was left in place.

## Live checks

- Launched to Welcome with a Choose a PDF button and a recent list. Opened a two-column PDF. Closed and reopened the file from Recent PDFs.
- The first highlight went directly onto the page. Closing an edited file prompted Save, Don’t Save or Cancel. Don’t Save returned to Welcome. ⌘S saved directly and closed without a second prompt. ⇧⌘S opened a Save As panel, which was cancelled.
- The initial table implementation marked text from the previous row. The revised code uses page coordinates and a selection-bounds fallback. In the optimized build, the four comments after saving and reopening showed Highlight and Underline on “April 24”, Squiggly on “IMPORTANT DATES” and Strikethrough on “Biology”. The test used a generated table, without the user's original PDF.
- A drag in Select Text mode selected text over prior marks. A activated Move. Turning off smoothing for Pen also turned it off for Marker and persisted across relaunch. The Eraser tool activated. The pointer itself was not captured by the desktop test.
- Opened the final disk image in Finder. Verified the backdrop, app and Applications icons, arrow, instructions and footer at the default size. Ejected the test image. The DMG passed checksum verification. The app passed strict local signature verification with arm64 and x86_64 slices.

## Standalone checks

Run ./test.sh in the source directory. The suite passed. It covers single-cell and reverse column selection, four overlapping markup types, manual region geometry on a blank page, moving gated by Move mode, preservation of curves with smoothing enabled, disabling smoothing, deferred saving, an invalid destination, protected document restrictions, six text markup tools, cross-page undo, pressure ink readback, note and callout editing, eraser undo, comment filters, reply references, attribution, imported marks, session release, bookmarks and asynchronous search on a 512-page file.

## Scope

The signature is ad hoc. Apple notarization, Intel hardware, earlier macOS versions, physical pressure devices, external-viewer editing, the welcome drop gesture and a full Xcode test run were not verified for this version. Full Xcode was unavailable. PDFKit reported adapter warnings for Caret and Squiggly. The PDF appearance and readback tests passed. The app has no OCR. A scanned table without selectable text supports visual markup. Save As is recommended if the original needs to remain unchanged.
