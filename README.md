# MDViewer

Small native macOS Markdown viewer. Swift + SwiftUI shell, WKWebView for rendering. macOS 14+.
There is also a Windows version (see [Windows version](#windows-version)).

## Build and run

Needs Xcode or just the Command Line Tools (Swift 5.9+). No Xcode project; it's a SwiftPM package
plus scripts that wrap the binary into a sandboxed, signed `.app` with the Quick Look extension inside.

```sh
./build.sh                       # -> build/MDViewer.app (universal arm64 + x86_64, ad-hoc signed)
open build/MDViewer.app          # or: open -a build/MDViewer.app some.md
./package.sh                     # -> dist/MDViewer-<version>.zip and .dmg
```

The version number lives in `VERSION`; `build.sh` stamps it into the app and the extension (the build number is the
git commit count). Don't use plain `swift run`: the sandbox entitlements and the bundled web resources only exist in the `.app`.
For Finder association, right-click a `.md` > Get Info > Open with > MDViewer > Change All.

## Sharing it

- **Ad-hoc build (no Apple Developer account):** other Macs will block the downloaded app the first time. Open
  System Settings > Privacy & Security and click **Open Anyway**, or run
  `xattr -dr com.apple.quarantine /Applications/MDViewer.app`. Building from source on the target Mac avoids this.
- **Developer ID build:** `SIGN_IDENTITY="Developer ID Application: Name (TEAMID)" ./build.sh` signs with the hardened
  runtime. Then notarize and staple:
  `xcrun notarytool submit dist/MDViewer-<version>.zip --apple-id <id> --team-id <TEAMID> --password <app-specific> --wait`
  then `xcrun stapler staple build/MDViewer.app`, and run `./package.sh` again. Change the bundle ID from the
  `dev.local.MDViewer` placeholder (in both plists) first; that resets saved folder grants once.

## Windows version

`windows/` holds a Windows port: a WPF shell with WebView2, rendering with the same `Resources/web` and the same
content security policy as the Mac app, plus the same folder-confinement rules. Builds for x64 and ARM64 come from
GitHub Actions (Actions > Windows build > Artifacts); each zip has a self-contained exe and a small one that needs the
.NET 10 Desktop Runtime. The exe is unsigned, so Windows SmartScreen will warn on first run. See
[windows/README.md](windows/README.md) for features, build steps, what's been tested and what isn't.

## Features

- Open via File > Open (Cmd+O), drag a file onto a window, double-click/Open With in Finder
- Live reload when the file changes (polls mtime/size every 0.5s, so atomic-save editors work; scroll position is kept)
- TOC sidebar built from headings, click to jump
- Mermaid diagrams (```mermaid blocks), each rendered in a sandboxed frame
- Syntax highlighting (highlight.js), GFM tables/task lists, YAML front matter shown as a code block
- Light/dark follows the system
- Find in page: Cmd+F, Cmd+G / Shift+Cmd+G
- PDF: Export as PDF (Shift+Cmd+E) opens the print panel; use the PDF menu > Save as PDF

## Tabs and shortcuts

Files open as tabs in one window (Window > Merge All Windows gathers strays). Opening a file that is already open switches to its tab.

| Shortcut | Action |
|---|---|
| Cmd+T, or the + in the tab bar | New blank tab (fill it with Cmd+O, a drop, or Open Recent) |
| Cmd+O | Open one or more files, each in its own tab |
| Cmd+W | Close tab |
| Cmd+1 ... 8 / Cmd+9 | Go to that tab / the last tab |
| Cmd+Shift+] / [ , Ctrl+Tab | Next / previous tab (standard macOS) |
| Cmd+F, Cmd+G, Shift+Cmd+G | Find, next, previous |
| Cmd+, | Settings (appearance); also the half-circle button in the toolbar and View > Appearance |
| View > Appearance | System / Light / Dark (remembered; System follows macOS) |
| Cmd+= / Cmd+- / Cmd+0 | Larger / smaller / actual size (applies to all tabs) |
| Shift+Cmd+E, Cmd+P | Export as PDF, print |

## Folder access, relative images and links

A sandboxed app can only read the file you opened, so relative images (`![](img/a.png)`) and links (`[setup](docs/setup.md)`) need a one-time grant. When a document uses them, a bar offers **Allow Folder Access…** (or use **File > Open Folder…**, Shift+Cmd+O). Pick the project folder; the grant is read-only, covers its subfolders, and is remembered.

- Relative images load from inside that folder only. Paths that escape it (`../`, symlinks pointing out, absolute paths) are refused, and only image types are served. Remote images stay blocked.
- Relative links to Markdown files open as tabs, including `file.md#section`. Other relative links do nothing.
- The sidebar has a **Files** tab listing the folder's Markdown files (hidden folders, `node_modules`, `build` and similar are skipped).

## Quick Look

The app contains a Quick Look extension: select a `.md` file in Finder and press Space. It uses the same renderer and sanitizer. Relative images show a placeholder in previews, since a preview has no folder access. If previews don't appear, run `pluginkit -e use -i dev.local.MDViewer.QL` once, or enable "MDViewer" under System Settings > General > Login Items & Extensions > Quick Look.

## Security model

- JS libs are bundled in `Resources/web` (marked, DOMPurify, highlight.js; see `THIRD-PARTY.txt`). No CDN.
- Rendered HTML goes through DOMPurify (no scripts, styles, ids, forms, iframes, event handlers). URLs are limited to
  http/https/mailto/`#`, plus relative paths, which a DOMPurify hook lets through only if they have no scheme, no leading
  slash or backslash and no control characters. The app then rewrites relative images and routes relative links itself.
- The page is served from a custom `mdv://` scheme with a CSP header (and meta tag):
  `default-src 'none'; script-src mdv:; style-src mdv:; img-src data: mdvlocal:; connect-src 'none'; ...`
- Navigation is locked to the app page. Only http, https and mailto links are opened externally (in the default app).
  Link previews (Force Click) are off. Relative links open only if they are Markdown files inside the granted folder
  (checked after symlinks are resolved).
- Images: `data:` images and relative images from the granted folder (`mdvlocal://`, confined to that folder after
  resolving symlinks, image types only, 30 MB cap). Remote images are blocked and shown as a placeholder, so a document
  can't phone home.
- Mermaid diagrams: each ```mermaid block renders in an `<iframe sandbox="allow-scripts">` (opaque origin, no network, no
  nested frames, no access to the page or the app) that loads `mermaid.html` with its own CSP. That page is the only place
  inline styles are allowed, because Mermaid styles its SVG inline. Mermaid runs at `securityLevel: 'strict'`. The page
  sends the frame only the diagram text and accepts only a height back; the app ignores any message that doesn't come
  from the top-level page.
- Documents over 20 MB are refused. Files are read off the main thread.
- App Sandbox with `files.user-selected.read-only` and app-scoped bookmarks (remembers folders you granted, read-only).
  See the note on `network.client` below.

## Known limits

- `com.apple.security.network.client` is also enabled. Without it, WKWebView's network process doesn't start in the sandbox and nothing loads (checked on macOS 27). The page itself can't use the network because of the CSP, and the app makes no requests. Two independent reviews agreed the entitlement can't be dropped for that reason.
- A read-only sandbox can't write files, so PDF export goes through the system print panel instead of a save panel.
- Folder grants are checked when a path is resolved and then opened by name, so a folder that is being rewritten by something else at that exact moment could race the check. The sandbox and the grant still bound what can be read.
- Folder grants are kept until the app quits (never released); Open Recent for files outside a granted folder is untested across relaunches.
- Window restoration is off. No Xcode project and no automated tests yet. Ad-hoc signed, not notarized.
- After reinstalling the app, re-register the Quick Look extension if previews stop appearing:
  `pluginkit -a /Applications/MDViewer.app/Contents/PlugIns/MDViewerQL.appex && pluginkit -e use -i dev.local.MDViewer.QL`

## Credits and license

MDViewer's own code is MIT (see `LICENSE`). It was written with Claude Code (Anthropic); the app icon was drawn with
Codex (OpenAI). The idea came from looking at [Masakai/mdviewer](https://github.com/Masakai/mdviewer) (MIT, Masanori Sakai).
This is a separate, from-scratch implementation: SwiftPM instead of an Xcode project, a different renderer and
security model, and no source files shared with that project.

Bundled, unmodified libraries: marked (MIT), DOMPurify (Apache-2.0), highlight.js (BSD-3-Clause). Their license
texts are in `Resources/web/THIRD-PARTY-LICENSES.txt` and ship inside the app bundle.
