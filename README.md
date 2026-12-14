# Margin

Margin is a native PDF reader and annotation app for macOS 14 and later. It runs locally on Apple Silicon and Intel Macs.

[Download Margin 1.5.1 for macOS (.dmg)](https://github.com/GmPratim/margin-pdf/releases/download/v1.5.1/Margin-1.5.1.dmg)

Try the hosted version: [margin-pdf-web-version.vercel.app](https://margin-pdf-web-version.vercel.app)

![Margin welcome screen](docs/images/welcome.png)

## Features

- Highlight, underline and strike out passages, including text in table cells.
- Draw with a pressure-sensitive pen or a marker, add editable text and attach comments or replies.
- Open multiple PDFs in detachable tabs, search documents, rotate pages and save annotated copies locally.

![Marker settings and color palette](docs/images/appShowcase.gif)

## Install and annotate

1. Save your work and quit earlier versions of Margin. Open the disk image. Drag Margin to Applications, choose Replace for an older copy and eject the installer. Open Margin from Applications.
2. Choose a recent PDF, drag a file onto the welcome window or click **Choose a PDF**. Use the tab bar’s **+** or **⌘T** to open another welcome tab. Drag the tab out to give it its own window. Press ⌘1 to reopen Welcome. The recent menu can clear the list without deleting any PDFs.
3. Press H and drag across a sentence. Start annotating immediately. Edits stay in memory until you decide to save. **⌘S updates the current PDF.** To preserve the original, use **⇧⌘S** before the first save and choose a new filename. If you close with unsaved edits, choose Save, Don’t Save or Cancel.
4. Click the speech bubbles or press ⌥⌘C to review your annotations. Choose a row to jump to it. Double-click to edit a Margin comment. Choose Reply, type and click Add Reply.

## Insert Text

Press **I**, click a spot on the PDF and type. Click **Done** or press **⌘Return**. Drag one of the four corner handles to change the text size. The floating controls let you edit the text, pick its color, add or remove a web link, or delete it. Click an existing text object with Insert Text to select it again. In Select Text mode, click linked text to open the website. To convert a previous Margin insertion caret, click it with Insert Text.

## Mouse and page controls

- Right-click the PDF to pause the active tool and use the normal pointer. Double-click the page to resume that tool. Each tab remembers its own paused tool.
- Hold the middle mouse button and drag to pan. Release it to continue with the same tool. Scrolling the wheel still scrolls the PDF.
- Use the rotation menu in the page toolbar to turn the current page left or right by 90°. Undo reverses the turn. Save with ⌘S or use Save As for a separate PDF.

## Tables and drawing

- Drag across a cell with the text cursor or a markup tool. Hold Option while dragging a rectangle for a column or block. Existing marks no longer intercept ordinary text drags. When a page contains no selectable text, you can draw a region with Highlight, Underline, Strikethrough or Squiggly. This creates visible markup without extracting text.
- Use the **four-arrow Move button** or A to move marks. Press V or Escape to return to text selection. Double-click a note or text box to edit it. Only Move mode enables dragging and resize handles. For linked text markup across multiple pages, Move adjusts the pieces on the current page together.
- Select Pen or Marker. In the left inspector, **Highlighter Smoothing** centers near-horizontal marker strokes on nearby selectable text. On scanned pages it straightens the stroke using your drag. Curved strokes remain freehand. The two tools share the switch. It starts on and remembers your last choice. Turn it off for unconstrained strokes.
- Click **+** beside Color, pick a color, then click **Add Color** to keep it in your palette.
- Click the fit button beside Zoom In for **Fit Width**. Click again for **Fit Page**.
- Press E for the pink eraser cursor. Drag across Margin marks to remove them. Undo restores the entire gesture.

The build uses a local ad hoc signature. Apple has not notarized it, so macOS may block the download. The source archive includes a local build script. You can build and open it on your Mac without changing your security settings.

## Keyboard guide

| Key | Action |
| --- | --- |
| H / U | Highlight / underline selected text |
| S / Q | Strikethrough / squiggly underline |
| I / R | Click and type visible text / select words to suggest a replacement |
| P / M | Draw with the pen / translucent marker |
| N | Click to place a sticky note |
| T | Click or drag to place a text box |
| C | Drag from the arrow tip to the callout box |
| ⌘Return / Esc | Finish / cancel an inline text edit |
| V / A | Select text / move annotations and adjust handles |
| E | Erase complete Margin marks by clicking or dragging |
| Delete | Remove a selected Margin mark and its linked pieces |
| Space + drag | Pan temporarily |
| ⌘Z / ⇧⌘Z | Undo / redo. An eraser gesture counts as one action |
| ⌘O / ⌘S / ⇧⌘S | Open PDFs / save / save as |
| ⌘F / ⌘G / ⇧⌘G | Find / next / previous |
| ⌘0 / ⌘= / ⌘− | Fit page / zoom in / zoom out |
| ⌃⌘S / ⌥⌘C | Toggle the left sidebar/comments panel |
| ⌘, | Set annotation privacy and optional display name |

Click the PDF before using single-key shortcuts. Finish inline edits with Done and post replies before closing. Double-click a note to read or change its full contents. Resize small text boxes to reveal clipped lines. Select a callout with A to move the tip, bend or box.

The style inspector changes color, opacity, thickness or text formatting where applicable. Show More includes saved styles and reset. Use the navigation sidebar for page thumbnails, the document outline and local page bookmarks. Page pins are tied to file paths. Renaming a PDF or creating a copy gives it a separate set of pins.

Search comments by text or reply. Combine the tool, color, page and author filters. The selected mark and comment row follow each other. Choose Clear Filters if a comment is hidden.

## File compatibility

- Insert Text adds a visible PDF annotation. Replace Text adds a proofreading suggestion. The original PDF text stays in place. Selection and search require a text layer. There is no OCR.
- Encrypted files can be unlocked for reading. Restrictions on commenting and a detected signature byte range also disable markup. Signature detection is a precaution and cannot verify a signature.
- Margin edits its own annotations. Imported annotations are view-only. Other viewers can display linked pieces separately. Replies are saved with PDF reply references and extra data on the parent. Edits from other readers may change or remove this information. Keep the Margin copy for further work.
- The app checks the rewritten PDF before saving. Complex PDFs can still change when rewritten by PDFKit. Keep originals, especially for official documents. Deleting a mark does not securely erase content from historical file versions.

## Build and test from source

Open Terminal in the extracted Margin folder on a Mac with Swift 6 and the macOS SDK. No external packages are needed.

```sh
./build.sh
open build/Margin.app
./test.sh
```

Run ./Installer/package.sh after building to generate the styled disk image. It needs Python 3 and the system disk image utilities. The build script combines arm64 and x86_64 binaries and signs the app locally. The standalone checks generate and overwrite test fixtures in build/samples. The optional ./test.sh --window requires a functioning macOS graphics session. With full Xcode, open Margin.xcodeproj and select the shared Margin scheme. The project includes unit and UI tests. See TEST-REPORT.md for coverage.

App contains launch and menu code. Documents handles protected copies and NSDocument. Viewer handles PDF interaction, rendering, search and serialization. Workspace contains SwiftUI panels. Configuration contains entitlements and document registration. Resources includes the app icon. See PRIVACY.md before sharing marked files.

## Project information

[MIT license](LICENSE) · [Contributing](CONTRIBUTING.md) · [Security](SECURITY.md) · [Release history](CHANGELOG.md) · [Dependencies and release review](docs/RELEASE-REVIEW.md)
