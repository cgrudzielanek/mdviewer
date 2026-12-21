# MDViewer for Windows

Same idea as the Mac app: a small Markdown viewer. WPF shell + WebView2, rendering with the same `Resources/web`
(marked, DOMPurify, highlight.js) and the same content rules, so a Markdown file can't load anything from the network.

**Status: first cut. It compiles and publishes, but it has not been run on Windows yet.** Expect rough edges.

## Features so far
Tabs (Ctrl+T / Ctrl+W / Ctrl+1-9 / Ctrl+Tab), open and drag/drop, live reload (poll, handles atomic saves), contents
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
Folder file tree, find-in-page UI (the WebView2 built-in Ctrl+F may work), open-recent, single-instance
(each double-click starts a new window), file association/installer, code signing (an unsigned exe triggers SmartScreen),
Explorer preview handler.
