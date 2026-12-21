# Deploying MDViewer with Intune (Windows)

CI builds `MDViewer-Setup-<version>-win-x64.exe` and `-win-arm64.exe` (Actions > Windows build > Artifacts).
Wrap one as a Win32 app:

1. Put the setup exe in an empty folder and run (Microsoft Win32 Content Prep Tool):
   `IntuneWinAppUtil.exe -c <folder> -s MDViewer-Setup-<version>-win-x64.exe -o <output folder>`
2. Intune admin center > Apps > Windows > Add > Windows app (Win32), upload the `.intunewin`.
3. Settings:
   - Install command: `MDViewer-Setup-<version>-win-x64.exe /VERYSILENT /SUPPRESSMSGBOXES /NORESTART /SP-`
   - Uninstall command: `"%ProgramFiles%\MDViewer\unins000.exe" /VERYSILENT /SUPPRESSMSGBOXES /NORESTART`
   - Install behavior: **System** (it installs per machine into Program Files)
   - Requirements: 64-bit OS; use the x64 package for Intel/AMD devices and the arm64 package for ARM devices
     (two apps, or an architecture requirement rule).
   - Detection rule: File, path `%ProgramFiles%\MDViewer`, file `MDViewer.exe`, "File or folder exists"
     (or "String (version)" greater than or equal to the version you shipped, so updates redeploy).
4. Assign to the pilot group (Required for a UAT group, or Available for self-service in Company Portal).

Notes
- Intune delivers the file without the internet "mark of the web", so SmartScreen doesn't prompt. Defender for Endpoint,
  AppLocker or WDAC can still block an **unsigned** exe. If they do, either allow the publisher/hash in that policy or
  sign the exe and installer with a certificate your devices trust.
- The app needs the WebView2 Runtime. It's included with current Windows 11 and Microsoft 365 Apps; if a device lacks
  it, deploy the Evergreen runtime as a dependency app.
- Making MDViewer the default for `.md` is a per-user choice in Windows. The installer only adds it to "Open with"
  and Default apps. To set it as default for new profiles, use `DefaultAssociations.xml` in this folder.
- Updates: ship a newer setup exe with a higher version; it upgrades in place (it closes a running MDViewer first).
