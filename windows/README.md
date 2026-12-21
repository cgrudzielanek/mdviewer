# MDViewer for Windows

Same idea as the Mac app: a small Markdown viewer. WPF shell + WebView2, rendering with the same `Resources/web`
(marked, DOMPurify, highlight.js) and the same content rules, so a Markdown file can't load anything from the network.

**Status: first release candidate.** Tested on Windows 11 x64 (in Parallels): startup, rendering, tabs, shortcuts,
drag/drop, live reload, folder banner, size cap, appearance, print/PDF, and a 22-case path-confinement self-test
(`MDViewer.exe --selftest <folder>`, includes a real directory junction). Not yet tested: ARM64, Windows 10, symlinks
(the self-test needs an elevated prompt for those), SmartScreen/Defender behavior on other machines.

## Features so far
Tabs (Ctrl+T / Ctrl+W / Ctrl+1-9 / Ctrl+Tab, "+" in the tab strip), open and drag/drop (anywhere on the window), live reload (poll, handles atomic saves), contents
sidebar, relative images and links confined to a folder, light/dark/system, zoom, print and export to PDF, 20 MB file cap.

## Folder rule
Relative images and links work inside the opened file's own folder. For anything wider, File > Open Folder Access
and pick a parent folder. Only images and Markdown files inside it are readable, judged by where the file really lives
(junctions and symlinks resolved on the opened handle), never by the path as written.

## Build
Needs the .NET 10 SDK. The renderer files are embedded from `../Resources/web` at build time.

```sh
dotnet publish windows/MDViewer/MDViewer.csproj -c Release -r win-x64 --self-contained \
  -p:PublishSingleFile=true -p:IncludeNativeLibrariesForSelfExtract=true -p:EnableCompressionInSingleFile=true -o out
```

It also cross-compiles from macOS. GitHub Actions (`.github/workflows/windows.yml`) builds x64 and ARM64.

## Not done yet
Folder file tree, find-in-page UI (the WebView2 built-in Ctrl+F may work), open-recent
(done), file association/installer (done, see below), code signing (an unsigned exe triggers SmartScreen),
Explorer preview handler.

## Installer and Intune
CI also builds `MDViewer-Setup-<version>-win-x64.exe` / `-win-arm64.exe` (Inno Setup, per machine, silent-capable, adds "Open with"
for `.md`). See `installer/INTUNE.md` for packaging it as an Intune Win32 app, and `installer/UAT.md` for a tester script.
A second launch (double-clicking another `.md`) opens a tab in the running window. Help > About shows version and log path.
