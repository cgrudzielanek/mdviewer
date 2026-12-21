# MDViewer UAT script (Windows)

MDViewer is a small Markdown viewer. You'll get it installed for you; about 15 minutes covers this. For each step note
**OK** or what went wrong (a screenshot helps). Open Help > About MDViewer and include the version in your feedback.

1. **Start:** Start menu > MDViewer. A window opens with the text "Open a Markdown file…".
2. **Open:** Press Ctrl+O and pick a `.md` file you use. It renders (headings, tables, code, images).
3. **Open from Explorer:** Right-click a `.md` > Open with > MDViewer. Do it again for a second file: it should open as a
   new tab in the same window, not a second window.
4. **Tabs and keys:** Ctrl+T new tab, Ctrl+W close, Ctrl+1/2 switch, Ctrl+Tab cycle, Ctrl+= / Ctrl+- / Ctrl+0 zoom.
5. **Drag and drop:** Drag one or two `.md` files onto the window. They open as tabs.
6. **Links and images:** In a doc with relative images or links to other `.md` files, do they work? If a banner offers
   "Choose folder…", pick the project folder and check again.
7. **Live reload:** With a file open, edit and save it elsewhere. The view updates within a second or two.
8. **Look:** View > Appearance: System, Light, Dark. Ctrl+P prints; File > Export as PDF works.
9. **Big file:** A file over 20 MB is refused with a message, no freezing.
10. **Anything else:** Things that felt slow, confusing or ugly. Known gaps (not bugs): no folder file tree, no
    find-in-page bar, no recent-files list.

Report problems with: Windows version, MDViewer version (Help > About), what you did, what you expected, what happened.
If it crashed, attach the log file named in the About box.
