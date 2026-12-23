; This Source Code Form is subject to the terms of the Mozilla Public
; License, v. 2.0. If a copy of the MPL was not distributed with this
; file, You can obtain one at https://mozilla.org/MPL/2.0/.
;
; Per-user Windows installer for the Fira Player Flutter desktop build.
;
; release.yml compiles it after `flutter build windows --release`:
;   ISCC.exe /DVersion=0.1.0-beta.2 /DFiraPayloadDir=<Release dir> /DFiraOutDir=<dist dir> tools\fira-installer.iss
;
; Installing under %LOCALAPPDATA% keeps the install directory writable without
; triggering a UAC prompt and allows in-place updates. The portable zip stays
; available for users who prefer a zero-install archive.

#ifndef Version
  #define Version "0.0.0"
#endif

#ifndef FiraPayloadDir
  #error FiraPayloadDir must be defined
#endif

#ifndef FiraOutDir
  #define FiraOutDir "dist"
#endif

[Setup]
AppId={{4F9A6E21-7C3B-4D8E-9A15-6B2F8C4E0D73}
AppName=Fira Player
AppVersion={#Version}
AppVerName=Fira Player {#Version}
AppPublisher=Fira Player
AppPublisherURL=https://github.com/aoxzh/fira-player
AppSupportURL=https://github.com/aoxzh/fira-player/issues
AppUpdatesURL=https://github.com/aoxzh/fira-player/releases
DefaultDirName={localappdata}\Programs\FiraPlayer
DefaultGroupName=Fira Player
DisableProgramGroupPage=yes
LicenseFile=..\LICENSE
SetupIconFile=..\app\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\fira_player.exe
UninstallDisplayName={code:GetLocalizedAppName}
OutputDir={#FiraOutDir}
OutputBaseFilename=fira-player-{#Version}-windows-x64-setup
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
PrivilegesRequired=lowest
ArchitecturesAllowed=x64
ArchitecturesInstallIn64BitMode=x64
MinVersion=10.0
AppMutex=Local\dev.fira.player.SingleInstance
CloseApplications=yes
RestartApplications=no

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"

[Files]
Source: "{#FiraPayloadDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs; Excludes: "*.pdb,*.lib,*.exp,*.ilk"

[Icons]
Name: "{group}\{code:GetLocalizedAppName}"; Filename: "{app}\fira_player.exe"
Name: "{group}\{code:GetLocalizedUninstallName}"; Filename: "{uninstallexe}"
Name: "{autodesktop}\{code:GetLocalizedAppName}"; Filename: "{app}\fira_player.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\fira_player.exe"; Description: "{code:GetLocalizedLaunchLabel}"; Flags: nowait postinstall skipifsilent

[Code]
function IsChineseUILanguage: Boolean;
begin
  { PRIMARYLANGID(GetUILanguage) == LANG_CHINESE (0x04) }
  Result := (GetUILanguage and $3FF) = $04;
end;

function GetLocalizedAppName(Param: String): String;
begin
  if IsChineseUILanguage then
    Result := #$7130#$72EE#$5F71#$9662
  else
    Result := 'Fira Player';
end;

function GetLocalizedUninstallName(Param: String): String;
begin
  if IsChineseUILanguage then
    Result := #$5378#$8F7D' '#$7130#$72EE#$5F71#$9662
  else
    Result := 'Uninstall Fira Player';
end;

function GetLocalizedLaunchLabel(Param: String): String;
begin
  if IsChineseUILanguage then
    Result := #$542F#$52A8' '#$7130#$72EE#$5F71#$9662
  else
    Result := 'Launch Fira Player';
end;
