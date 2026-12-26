; Installer for Landscape Logics for Windows (WinUI 3). Built by ..\build.ps1 -Installer, or the Release · Windows (WinUI)
; workflow. Installs for the current user (no admin prompt) into %LOCALAPPDATA%\Programs\Landscape Logics for Windows.

#ifndef AppVersion
  #define AppVersion "0.0.0"
#endif
#ifndef Arch
  #define Arch "x64"
#endif
#ifndef SourceDir
  #define SourceDir "..\publish\win-" + Arch
#endif
#if FileExists(SourceDir + "\landscapelogics-mcp.exe")
  #define ConnectorIncluded "True"
#else
  #define ConnectorIncluded "False"
#endif

[Setup]
AppId={{6C9E3B9E-4F7A-4C55-9B0E-2D3B8A1F6E21}
AppName=Landscape Logics
AppVersion={#AppVersion}
AppVerName=Landscape Logics {#AppVersion}
AppPublisher=Landscape Logics
DefaultDirName={localappdata}\Programs\Landscape Logics for Windows
DefaultGroupName=Landscape Logics
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
ArchitecturesAllowed={#Arch == "arm64" ? "arm64" : "x64compatible"}
ArchitecturesInstallIn64BitMode={#Arch == "arm64" ? "arm64" : "x64compatible"}
OutputDir=Output
OutputBaseFilename=LandscapeLogics-Setup-{#AppVersion}-{#Arch}
SetupIconFile=..\icons\icon.ico
UninstallDisplayIcon={app}\LandscapeLogics.exe
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
ChangesAssociations=yes
CloseApplications=yes
MinVersion=10.0.17763

[Tasks]
Name: "desktopicon"; Description: "Create a desktop shortcut"; GroupDescription: "Shortcuts:"
Name: "claudedesktop"; Description: "Add Landscape Logics to Claude Desktop (keeps your other Claude settings; restart Claude afterwards)"; GroupDescription: "Assistants:"; Check: ConnectorIncluded

[Files]
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{userprograms}\Landscape Logics"; Filename: "{app}\LandscapeLogics.exe"
Name: "{userdesktop}\Landscape Logics"; Filename: "{app}\LandscapeLogics.exe"; Tasks: desktopicon

[Registry]
Root: HKCU; Subkey: "Software\Classes\.landscapelogics"; ValueType: string; ValueName: ""; ValueData: "LandscapeLogics.Design"; Flags: uninsdeletevalue
Root: HKCU; Subkey: "Software\Classes\.landscapelogics"; ValueType: string; ValueName: "Content Type"; ValueData: "application/x-landscapelogics"
; The ending designs had before December 2026; those files still open.
Root: HKCU; Subkey: "Software\Classes\.gwnative"; ValueType: string; ValueName: ""; ValueData: "LandscapeLogics.Design"; Flags: uninsdeletevalue
Root: HKCU; Subkey: "Software\Classes\.gwnative"; ValueType: string; ValueName: "Content Type"; ValueData: "application/x-landscapelogics"
Root: HKCU; Subkey: "Software\Classes\LandscapeLogics.Design"; ValueType: string; ValueName: ""; ValueData: "Landscape Logics Design"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\LandscapeLogics.Design\DefaultIcon"; ValueType: string; ValueName: ""; ValueData: "{app}\document.ico,0"
Root: HKCU; Subkey: "Software\Classes\LandscapeLogics.Design\shell\open\command"; ValueType: string; ValueName: ""; ValueData: """{app}\LandscapeLogics.exe"" ""%1"""
Root: HKCU; Subkey: "Software\Classes\.json\OpenWithProgids"; ValueType: string; ValueName: "LandscapeLogics.Design"; ValueData: ""; Flags: uninsdeletevalue

[Run]
Filename: "{app}\LandscapeLogics.exe"; Parameters: "--add-claude-connector"; StatusMsg: "Adding Landscape Logics to Claude Desktop..."; Flags: runhidden waituntilterminated; Tasks: claudedesktop
Filename: "{app}\LandscapeLogics.exe"; Description: "Start Landscape Logics"; Flags: nowait postinstall skipifsilent

[Code]
// Builds without Rust leave landscapelogics-mcp.exe out; then there is nothing to add to Claude Desktop.
function ConnectorIncluded(): Boolean;
begin
  Result := {#ConnectorIncluded};
end;

// Landscape Logics' design view needs Microsoft Edge WebView2, which Windows 11 includes. Offer the download if missing.
function WebView2Installed(): Boolean;
var
  Version: String;
begin
  Result :=
    RegQueryStringValue(HKLM, 'SOFTWARE\WOW6432Node\Microsoft\EdgeUpdate\Clients\{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}', 'pv', Version) or
    RegQueryStringValue(HKLM, 'SOFTWARE\Microsoft\EdgeUpdate\Clients\{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}', 'pv', Version) or
    RegQueryStringValue(HKCU, 'Software\Microsoft\EdgeUpdate\Clients\{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}', 'pv', Version);
  Result := Result and (Version <> '') and (Version <> '0.0.0.0');
end;

procedure CurStepChanged(CurStep: TSetupStep);
var
  ErrorCode: Integer;
begin
  if (CurStep = ssPostInstall) and not WebView2Installed() then
    if MsgBox('Landscape Logics needs Microsoft Edge WebView2 for its 3D design view. Open the download page now?', mbConfirmation, MB_YESNO) = IDYES then
      ShellExec('open', 'https://go.microsoft.com/fwlink/p/?LinkId=2124703', '', '', SW_SHOWNORMAL, ewNoWait, ErrorCode);
end;
