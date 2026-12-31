; The Windows installer, made with Inno Setup from a finished release build:
;
;   ISCC /DAppVersion=1.2.3 /DBuild=<folder of marmelade.exe> /O<output folder> marmelade.iss
;
; It installs for one person, in %LOCALAPPDATA%\Programs. That needs no
; administrator, and leaves the app able to replace its own files, which is how
; it updates itself. Program Files would break that.
;
; The library, in %APPDATA%\dev.este2013\marmelade, is not the installer's:
; installing never touches it, and uninstalling asks before deleting it.
;
; This file has to stay UTF-8 with a byte order mark, for the accents.

#ifndef AppVersion
  #error AppVersion is missing
#endif
#ifndef Build
  #error Build is missing
#endif

; windows_update_script.dart keeps the version under this id up to date.
#define Id "{97AD0E8F-6824-46A3-AF98-9981B667885B}"

[Setup]
AppId={{#Id}
AppName=Marmelade
AppVersion={#AppVersion}
AppVerName=Marmelade {#AppVersion}
AppPublisher=Este2013
AppPublisherURL=https://github.com/Este2013/marmelade
AppUpdatesURL=https://github.com/Este2013/marmelade/releases
VersionInfoVersion={#GetVersionNumbersString(Build + "\marmelade.exe")}
; Without the version, which the app's own updates would leave behind.
UninstallDisplayName=Marmelade
UninstallDisplayIcon={app}\marmelade.exe
; Not ending in -windows-x64.zip or -windows-x64.exe: installed versions look
; for their files among a release's by those.
OutputBaseFilename=marmelade-{#AppVersion}-windows-setup
SetupIconFile=..\runner\resources\app_icon.ico
WizardStyle=modern
PrivilegesRequired=lowest
DefaultDirName={userpf}\Marmelade
DisableDirPage=auto
DisableProgramGroupPage=yes
DisableReadyPage=yes
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0.17763
Compression=lzma2/max
SolidCompression=yes
; Checked below instead, for every copy that is open and not only this one.
CloseApplications=no

[Languages]
Name: "en"; MessagesFile: "compiler:Default.isl"
Name: "fr"; MessagesFile: "compiler:Languages\French.isl"

[CustomMessages]
en.StillOpen=Marmelade is open:%n%n%1%n%nClose it, then choose Retry.
fr.StillOpen=Marmelade est ouvert :%n%n%1%n%nFermez-le, puis choisissez Réessayer.
en.StillOpenStop=Marmelade is still open. Close it and start again.
fr.StillOpenStop=Marmelade est encore ouvert. Fermez-le et recommencez.
en.Newer=A newer version of Marmelade is already on this computer:%n%n%1%n%nAn older one may not be able to open your library. Install version {#AppVersion} anyway?
fr.Newer=Une version plus récente de Marmelade est déjà sur cet ordinateur :%n%n%1%n%nUne version plus ancienne risque de ne pas pouvoir ouvrir votre bibliothèque. Installer quand même la version {#AppVersion} ?
en.Protected=Marmelade updates itself, and could not do that in this folder. Choose one that is yours, such as the one suggested.
fr.Protected=Marmelade se met à jour tout seul, et ne pourrait pas le faire dans ce dossier. Choisissez-en un qui est à vous, comme celui proposé.
en.OldTitle=The copy you already have
fr.OldTitle=La copie que vous avez déjà
en.OldSubtitle=Your library, playlists and settings carry over by themselves.
fr.OldSubtitle=Votre bibliothèque, vos playlists et vos réglages sont repris tels quels.
en.OldText=There is a copy of Marmelade in:%n%n%1%n%nIt is no longer needed once this one is installed. Only Marmelade's own files are removed from that folder. Shortcuts to the old copy will stop working.
fr.OldText=Il y a une copie de Marmelade dans :%n%n%1%n%nElle ne sert plus une fois celle-ci installée. Seuls les fichiers de Marmelade sont retirés de ce dossier. Les raccourcis vers l'ancienne copie ne marcheront plus.
en.OldAdapter=%n%nmarmelade_mcp.exe stays there, because AI apps may be using it. To move them over, connect them again in Settings > Connections.
fr.OldAdapter=%n%nmarmelade_mcp.exe y reste, car des applications d'IA l'utilisent peut-être. Pour les faire suivre, reconnectez-les dans Réglages > Connexions.
en.OldRemove=Remove the old copy
fr.OldRemove=Retirer l'ancienne copie
en.DeleteLibrary=Delete your Marmelade library too?%n%nThat is your playlists, tags, lyrics, settings and everything else you did in Marmelade, for every copy of it on this computer. It cannot be undone.%n%nYour music files are not touched either way.
fr.DeleteLibrary=Supprimer aussi votre bibliothèque Marmelade ?%n%nCe sont vos playlists, tags, paroles, réglages et tout ce que vous avez fait dans Marmelade, pour toutes ses copies sur cet ordinateur. C'est irréversible.%n%nVos fichiers de musique ne sont touchés dans aucun cas.

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; Flags: unchecked

[InstallDelete]
; What a previous version had there and this one does not.
Type: filesandordirs; Name: "{app}\data"

[Files]
Source: "{#Build}\*"; DestDir: "{app}"; Excludes: "*.exp,*.lib,*.pdb"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{userprograms}\Marmelade"; Filename: "{app}\marmelade.exe"; WorkingDir: "{app}"
Name: "{userdesktop}\Marmelade"; Filename: "{app}\marmelade.exe"; WorkingDir: "{app}"; Tasks: desktopicon

[Run]
Filename: "{app}\marmelade.exe"; WorkingDir: "{app}"; Description: "{cm:LaunchProgram,Marmelade}"; Flags: nowait postinstall skipifsilent

[UninstallDelete]
; The app's own updates bring files the installer never knew about.
Type: filesandordirs; Name: "{app}\data"
Type: filesandordirs; Name: "{app}\.marmelade_update"
Type: files; Name: "{app}\marmelade*.exe"
Type: files; Name: "{app}\marmelade.exp"
Type: files; Name: "{app}\marmelade.lib"
Type: files; Name: "{app}\*.dll"
Type: dirifempty; Name: "{app}"

[Code]
const
  UninstallKey = 'Software\Microsoft\Windows\CurrentVersion\Uninstall\{#Id}_is1';

var
  { The folder of an unpacked copy, or empty. }
  OldCopy: String;
  OldCopyPage: TInputOptionWizardPage;

function Library(): String;
begin
  Result := ExpandConstant('{userappdata}\dev.este2013\marmelade');
end;

{ Whether the control API was ever switched on, and so whether some AI app may
  have been told where the adapter is. }
function AdapterMayBeUsed(): Boolean;
begin
  Result := DirExists(Library() + '\control');
end;

{ The programs of this name that are running, one path a line. With Stop, those
  at that path are ended as well. }
function Running(const Name, Stop: String): String;
var
  Locator, Service, Found, Process: Variant;
  I: Integer;
  Path: String;
begin
  Result := '';
  try
    Locator := CreateOleObject('WbemScripting.SWbemLocator');
    Service := Locator.ConnectServer('.', 'root\CIMV2');
    Found := Service.ExecQuery('SELECT * FROM Win32_Process WHERE Name = ''' + Name + '''');
    for I := 0 to Found.Count - 1 do
    begin
      Process := Found.ItemIndex(I);
      { Null for another person's. }
      if not VarIsNull(Process.ExecutablePath) then
      begin
        Path := Process.ExecutablePath;
        if CompareText(Path, Stop) = 0 then
          Process.Terminate(0)
        { Builds from the source folder have a library of their own to break. }
        else if (Stop = '') and (Pos('\build\windows\', Lowercase(Path)) = 0) and (Pos(Path, Result) = 0) then
          Result := Result + Path + #13#10;
      end;
    end;
  except
    Log('Could not list what is running: ' + GetExceptionMessage);
  end;
  Result := Trim(Result);
end;

{ Asks for every open Marmelade to be closed. False when one stays open: two at
  once would share a library. Asked rather than done, so that the app closes
  its library properly. }
function AllClosed(): Boolean;
var
  Open: String;
begin
  repeat
    Open := Running('marmelade.exe', '');
    Result := Open = '';
    if Result then
      Exit;
    Log('Still open: ' + Open);
  until SuppressibleMsgBox(FmtMessage(CustomMessage('StillOpen'), [Open]), mbError, MB_RETRYCANCEL, IDCANCEL) <> IDRETRY;
end;

function InstalledIn(): String;
begin
  Result := '';
  RegQueryStringValue(HKCU, UninstallKey, 'InstallLocation', Result);
  Result := RemoveBackslashUnlessRoot(Result);
end;

{ Whether this is an unpacked copy: complete, not one of ours, and not a build
  from the source folder. }
function IsUnpackedCopy(const Folder: String): Boolean;
begin
  Result := (Folder <> '') and
    FileExists(Folder + '\marmelade.exe') and
    FileExists(Folder + '\data\app.so') and
    not FileExists(Folder + '\unins000.exe') and
    (Pos('\build\windows\', Lowercase(Folder + '\')) = 0) and
    (CompareText(Folder, InstalledIn()) <> 0);
end;

{ An unpacked copy leaves no trace of where it is, except by running, or by
  having updated itself: the updater's log names the folder. }
function FindOldCopy(): String;
var
  Lines: TArrayOfString;
  I, At: Integer;
begin
  Result := Running('marmelade.exe', '');
  if Pos(#13#10, Result) > 0 then
    Result := Copy(Result, 1, Pos(#13#10, Result) - 1);
  Result := ExtractFileDir(Result);
  if IsUnpackedCopy(Result) then
    Exit;
  if LoadStringsFromFile(Library() + '\updates\update.log', Lines) then
    for I := 0 to GetArrayLength(Lines) - 1 do
      if Pos('  updating to ', Lines[I]) > 0 then
      begin
        At := Pos(' in ', Lines[I]);
        Result := RemoveBackslashUnlessRoot(Trim(Copy(Lines[I], At + 4, Length(Lines[I]))));
        if IsUnpackedCopy(Result) then
          Exit;
      end;
  Result := '';
end;

{ False when the copy in Folder is newer, and the person would rather keep it. }
function MayReplace(const Folder: String): Boolean;
var
  There, Ours: Int64;
  Name: String;
begin
  Result := True;
  if (Folder = '') or not GetPackedVersion(Folder + '\marmelade.exe', There) then
    Exit;
  if not StrToVersion('{#GetVersionNumbersString(Build + "\marmelade.exe")}', Ours) then
    Exit;
  if ComparePackedVersion(There, Ours) <= 0 then
    Exit;
  Name := VersionToStr(There) + ' (' + Folder + ')';
  Log('Newer: ' + Name);
  Result := SuppressibleMsgBox(FmtMessage(CustomMessage('Newer'), [Name]), mbConfirmation, MB_YESNO or MB_DEFBUTTON2, IDNO) = IDYES;
end;

function InitializeSetup(): Boolean;
begin
  OldCopy := FindOldCopy();
  Log('Unpacked copy: ' + OldCopy);
  Result := MayReplace(InstalledIn()) and MayReplace(OldCopy);
end;

procedure InitializeWizard();
var
  Text: String;
begin
  Text := FmtMessage(CustomMessage('OldText'), [OldCopy]);
  if AdapterMayBeUsed() then
    Text := Text + CustomMessage('OldAdapter');
  OldCopyPage := CreateInputOptionPage(wpSelectDir, CustomMessage('OldTitle'), CustomMessage('OldSubtitle'), Text, False, False);
  OldCopyPage.Add(CustomMessage('OldRemove'));
  { Nobody sees the page in a silent install, so there it has to be asked for. }
  OldCopyPage.Values[0] := not WizardSilent() or (ExpandConstant('{param:REMOVEOLDCOPY|0}') = '1');
end;

function InstallingOverOldCopy(): Boolean;
begin
  Result := CompareText(OldCopy, RemoveBackslashUnlessRoot(WizardDirValue())) = 0;
end;

function ShouldSkipPage(PageID: Integer): Boolean;
begin
  Result := (PageID = OldCopyPage.ID) and ((OldCopy = '') or InstallingOverOldCopy());
end;

function IsInside(const Folder, Parent: String): Boolean;
begin
  Result := Pos(Lowercase(AddBackslash(Parent)), Lowercase(AddBackslash(Folder))) = 1;
end;

function NextButtonClick(CurPageID: Integer): Boolean;
begin
  Result := True;
  if CurPageID = wpSelectDir then
    if IsInside(WizardDirValue(), ExpandConstant('{commonpf64}')) or
       IsInside(WizardDirValue(), ExpandConstant('{commonpf32}')) or
       IsInside(WizardDirValue(), ExpandConstant('{win}')) then
    begin
      SuppressibleMsgBox(CustomMessage('Protected'), mbError, MB_OK, IDOK);
      Result := False;
    end;
end;

function PrepareToInstall(var NeedsRestart: Boolean): String;
var
  Adapter, Aside: String;
begin
  Result := '';
  if not AllClosed() then
  begin
    Result := CustomMessage('StillOpenStop');
    Exit;
  end;
  { AI apps keep the adapter running. Windows lets it be renamed all the same,
    and the app empties this folder the next time it starts. }
  Adapter := ExpandConstant('{app}\marmelade_mcp.exe');
  if FileExists(Adapter) and not DeleteFile(Adapter) then
  begin
    Aside := ExpandConstant('{app}\.marmelade_update');
    ForceDirectories(Aside);
    RenameFile(Adapter, Aside + '\old-' + GetDateTimeString('yyyymmddhhnnss', #0, #0) + '.exe');
  end;
end;

{ Whether the old copy's data folder holds nothing but a build's own. }
function DataIsOurs(const Data: String): Boolean;
var
  Entry: TFindRec;
begin
  Result := True;
  if FindFirst(Data + '\*', Entry) then
  try
    repeat
      if (Entry.Name <> '.') and (Entry.Name <> '..') and (Entry.Name <> 'app.so') and
         (Entry.Name <> 'icudtl.dat') and (Entry.Name <> 'flutter_assets') then
        Result := False;
    until not FindNext(Entry);
  finally
    FindClose(Entry);
  end;
end;

{ Only by names that are ours: people unpack the zip where they like, so there
  can be things of theirs around it. }
procedure RemoveOldCopy();
var
  Entry: TFindRec;
begin
  if FindFirst(ExpandConstant('{app}\*'), Entry) then
  try
    repeat
      if (Entry.Attributes and FILE_ATTRIBUTE_DIRECTORY = 0) and (Pos('unins', Entry.Name) <> 1) and
         not ((Entry.Name = 'marmelade_mcp.exe') and AdapterMayBeUsed()) then
        DeleteFile(OldCopy + '\' + Entry.Name);
    until not FindNext(Entry);
  finally
    FindClose(Entry);
  end;
  DeleteFile(OldCopy + '\marmelade.exp');
  DeleteFile(OldCopy + '\marmelade.lib');
  if DataIsOurs(OldCopy + '\data') then
    DelTree(OldCopy + '\data', True, True, True);
  DelTree(OldCopy + '\.marmelade_update', True, True, True);
  { Does nothing when something is left in it. }
  RemoveDir(OldCopy);
end;

procedure CurStepChanged(CurStep: TSetupStep);
begin
  if (CurStep = ssPostInstall) and (OldCopy <> '') and OldCopyPage.Values[0] and not InstallingOverOldCopy() then
    RemoveOldCopy();
end;

function InitializeUninstall(): Boolean;
begin
  Result := AllClosed();
end;

procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
begin
  if CurUninstallStep = usUninstall then
  begin
    { An AI app that has the adapter running would keep its file here. }
    Running('marmelade_mcp.exe', ExpandConstant('{app}\marmelade_mcp.exe'));
    Sleep(500);
  end;
  { In a silent uninstall, nobody can say yes. }
  if (CurUninstallStep = usPostUninstall) and DirExists(Library()) then
    if SuppressibleMsgBox(CustomMessage('DeleteLibrary'), mbConfirmation, MB_YESNO or MB_DEFBUTTON2, IDNO) = IDYES then
    begin
      DelTree(Library(), True, True, True);
      RemoveDir(ExtractFileDir(Library()));
    end;
end;
