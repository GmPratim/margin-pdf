# Margin 1.5.1 release review

The release includes the native app, Xcode project, standalone checks, XCTest targets and installer sources. It excludes local logs, build caches, prior releases, user documents, IDE state and signing credentials.

| Component | Source and licensing |
| --- | --- |
| Margin Swift sources, tests, shell scripts and installer layout generator | Project code distributed under MIT. No vendored package trees, package references or third-party license notices identified. |
| AppKit, SwiftUI, PDFKit, CoreText, CryptoKit, os, UniformTypeIdentifiers and XCTest | Apple system or developer frameworks. Referenced through the installed SDK. Their licenses remain separate. |
| Swift compiler and runtime, Bash, Python 3 standard library, Xcode and macOS command-line tools | Platform or developer prerequisites. The source distribution includes no copies of these tools. |
| Interface symbols and system fonts | Requested from macOS by name. Apple retains its rights. |
| App icon and installer artwork | The icon was generated for this project. The installer draws its background locally. No separate third-party artwork package was identified. |

**Input validation.** The eraser previously converted an unbounded floating-point sample count to an integer. Nonfinite coordinates are now rejected and the number of samples per drag event is capped.

**Privacy findings.** The application has no analytics SDK, account system, network entitlement or automatic updater. Explicitly opening a Margin web link hands an HTTP(S) URL to the default browser. Security bookmarks, recent filenames, settings and optional author attribution persist locally. Sandbox access includes user-selected read/write files and app-scoped bookmarks. Removing either would affect saving or reopening documents.

**Build and packaging.** The scripts use local compilers and system utilities. No package installation or remote build scripts are required. The application has an ad hoc signature. A checksum verifies file integrity but does not establish publisher identity.

**Limits.** This source and packaging review does not establish ownership of every historical contribution or absence of vulnerabilities. PDFKit and system libraries were outside the source audit. Malformed or very large PDFs can stress parsing, rendering and memory. This release has not had independent penetration testing, fuzzing, network packet capture or Apple notarization.
