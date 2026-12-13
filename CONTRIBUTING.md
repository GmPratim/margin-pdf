# Contributing to Margin

For a bug report, include the Margin and macOS versions, the active tool, steps to reproduce, and the expected and actual results. Use a synthetic PDF when the layout matters. Remove names, file paths, document metadata and account details from screenshots and logs.

For a code change, build on macOS with Swift 6, run `./test.sh --window --tabs-only`, then open a disposable PDF in the app. Exercise the changed interaction, undo it, redo it, save a copy and reopen it. Include those results and any gaps in your pull request. Include before-and-after screenshots for visible changes.

App contains menus and windows, Documents handles file access, Viewer contains PDF interaction and serialization, and Workspace contains the interface. Keep generated samples, builds and signing identities out of commits. Contributions must be available under the project's MIT license. For security-sensitive bugs, follow [SECURITY.md](SECURITY.md).
