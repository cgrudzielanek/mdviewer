; Inno Setup script for MDViewer (Windows). Built in CI; see .github/workflows/windows.yml.
; Silent install for Intune / scripts:  MDViewer-Setup-<ver>-<arch>.exe /VERYSILENT /SUPPRESSMSGBOXES /NORESTART /SP-
#ifndef AppVersion
  #define AppVersion "0.0.0"
#endif
#ifndef Arch
  #define Arch "win-x64"
#endif
#ifndef SourceDir
  #define SourceDir "..\..\out\full"
#endif

[Setup]
AppId={{1dea1df8-1d29-446c-a743-ffbe6aa36902}
AppName=MDViewer
AppVersion={#AppVersion}
AppPublisher=Chris Grudzielanek
AppPublisherURL=https://github.com/cgrudzielanek/mdviewer
DefaultDirName={autopf}\MDViewer
DisableProgramGroupPage=yes
UninstallDisplayIcon={app}\MDViewer.exe
OutputBaseFilename=MDViewer-Setup-{#AppVersion}-{#Arch}
LicenseFile={#SourceDir}\LICENSE.txt
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
PrivilegesRequired=admin
CloseApplications=yes
ChangesAssociations=yes
#if Arch == "win-arm64"
ArchitecturesAllowed=arm64
ArchitecturesInstallIn64BitMode=arm64
#else
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
#endif

[Files]
Source: "{#SourceDir}\MDViewer.exe"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#SourceDir}\LICENSE.txt"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#SourceDir}\THIRD-PARTY-LICENSES.txt"; DestDir: "{app}"; Flags: ignoreversion

[Icons]
Name: "{autoprograms}\MDViewer"; Filename: "{app}\MDViewer.exe"

[Registry]
; ProgID: how Windows opens a Markdown file with MDViewer.
Root: HKLM; Subkey: "Software\Classes\MDViewer.Markdown"; ValueType: string; ValueData: "Markdown document"; Flags: uninsdeletekey
Root: HKLM; Subkey: "Software\Classes\MDViewer.Markdown\DefaultIcon"; ValueType: string; ValueData: "{app}\MDViewer.exe,0"
Root: HKLM; Subkey: "Software\Classes\MDViewer.Markdown\shell\open\command"; ValueType: string; ValueData: """{app}\MDViewer.exe"" ""%1"""
; Offer it in "Open with" for each Markdown extension. This does NOT take over the default; the user (or policy) picks that.
Root: HKLM; Subkey: "Software\Classes\.md\OpenWithProgids"; ValueType: string; ValueName: "MDViewer.Markdown"; ValueData: ""; Flags: uninsdeletevalue
Root: HKLM; Subkey: "Software\Classes\.markdown\OpenWithProgids"; ValueType: string; ValueName: "MDViewer.Markdown"; ValueData: ""; Flags: uninsdeletevalue
Root: HKLM; Subkey: "Software\Classes\.mdown\OpenWithProgids"; ValueType: string; ValueName: "MDViewer.Markdown"; ValueData: ""; Flags: uninsdeletevalue
Root: HKLM; Subkey: "Software\Classes\.mkd\OpenWithProgids"; ValueType: string; ValueName: "MDViewer.Markdown"; ValueData: ""; Flags: uninsdeletevalue
; Lists MDViewer under Settings > Apps > Default apps.
Root: HKLM; Subkey: "Software\MDViewer\Capabilities"; ValueType: string; ValueName: "ApplicationName"; ValueData: "MDViewer"; Flags: uninsdeletekey
Root: HKLM; Subkey: "Software\MDViewer\Capabilities"; ValueType: string; ValueName: "ApplicationDescription"; ValueData: "A small Markdown viewer"
Root: HKLM; Subkey: "Software\MDViewer\Capabilities\FileAssociations"; ValueType: string; ValueName: ".md"; ValueData: "MDViewer.Markdown"
Root: HKLM; Subkey: "Software\MDViewer\Capabilities\FileAssociations"; ValueType: string; ValueName: ".markdown"; ValueData: "MDViewer.Markdown"
Root: HKLM; Subkey: "Software\MDViewer\Capabilities\FileAssociations"; ValueType: string; ValueName: ".mdown"; ValueData: "MDViewer.Markdown"
Root: HKLM; Subkey: "Software\MDViewer\Capabilities\FileAssociations"; ValueType: string; ValueName: ".mkd"; ValueData: "MDViewer.Markdown"
Root: HKLM; Subkey: "Software\RegisteredApplications"; ValueType: string; ValueName: "MDViewer"; ValueData: "Software\MDViewer\Capabilities"; Flags: uninsdeletevalue

[Run]
Filename: "{app}\MDViewer.exe"; Description: "Start MDViewer"; Flags: nowait postinstall skipifsilent
