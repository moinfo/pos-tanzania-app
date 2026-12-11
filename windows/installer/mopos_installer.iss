; Inno Setup script for the Mopos Windows build.
; Compiled by the "Windows build (Mopos)" GitHub Actions workflow on a
; windows-latest runner, which ships Inno Setup preinstalled.
;
; Packages the Release output of `flutter build windows` into a normal
; Windows installer (Start Menu shortcut, optional desktop icon, uninstaller
; registered in "Add or remove programs"). Not code-signed: a paid
; certificate would be needed to avoid the SmartScreen "unknown publisher"
; warning on first run.

#define MyAppName "Mopos"
#define MyAppVersion "1.1.0"
#define MyAppPublisher "Moinfotech"
#define MyAppExeName "pos_tanzania_mobile.exe"

[Setup]
AppId={{B6B6B2C9-8C22-4B3D-9A4C-4F6E7C9A1234}
AppName={#MyAppName}
AppVersion={#MyAppVersion}
AppPublisher={#MyAppPublisher}
DefaultDirName={autopf}\{#MyAppName}
DefaultGroupName={#MyAppName}
DisableProgramGroupPage=yes
OutputDir=..\..\installer_output
OutputBaseFilename=Mopos-Setup
Compression=lzma
SolidCompression=yes
WizardStyle=modern
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
UninstallDisplayIcon={app}\{#MyAppExeName}

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Files]
Source: "..\..\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"
Name: "{autodesktop}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"; Tasks: desktopicon

[Tasks]
Name: "desktopicon"; Description: "Create a &desktop icon"; GroupDescription: "Additional icons:"

[Run]
Filename: "{app}\{#MyAppExeName}"; Description: "Launch {#MyAppName}"; Flags: nowait postinstall skipifsilent
