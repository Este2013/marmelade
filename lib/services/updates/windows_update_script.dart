/// The half of a Windows update that runs outside the app.
///
/// A running program's files cannot be replaced, so the app hands over to this
/// script and closes. The approach is the one jira_watch uses.
///
/// What makes it safe is the order. The new files are first copied next to the
/// old ones, on the same drive, which is the slow part and the one that can run
/// out of space. After that everything is a rename: old file aside, new file
/// in. Each is written down as it happens, so any failure is undone exactly.
///
/// Only names that are in the new version are ever touched. The app is a zip
/// people unpack where they like, so its folder can hold things of theirs.
library;

const applyUpdateScript = r'''
param(
  [Parameter(Mandatory = $true)][int]$OldPid,
  [Parameter(Mandatory = $true)][string]$Install,
  [Parameter(Mandatory = $true)][string]$Payload,
  [Parameter(Mandatory = $true)][string]$Version,
  [Parameter(Mandatory = $true)][string]$State,
  [Parameter(Mandatory = $true)][string]$Database,
  [Parameter(Mandatory = $true)][string]$Snapshot,
  [string]$ExeName = 'marmelade.exe',
  [string]$UninstallKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\{97AD0E8F-6824-46A3-AF98-9981B667885B}_is1',
  [int]$ExitTimeoutSeconds = 120,
  [int]$HealthTimeoutSeconds = 60
)

$ErrorActionPreference = 'Stop'

$exe    = Join-Path $Install $ExeName
$work   = Join-Path $Install '.marmelade_update'
$run    = Join-Path $work ([guid]::NewGuid().ToString('N'))
$old    = Join-Path $run 'old'
$new    = Join-Path $run 'new'
$log    = Join-Path $State 'update.log'
$ok     = Join-Path $State "ok-$Version"
$moves  = New-Object System.Collections.ArrayList

function Write-Log([string]$message) {
  $line = '{0}  {1}' -f (Get-Date -Format 'yyyy-MM-ddTHH:mm:ss.fff'), $message
  Add-Content -LiteralPath $log -Value $line -Encoding UTF8
}

# Antivirus and indexers hold files for a moment after a program closes.
function Move-Patiently([string]$from, [string]$to) {
  for ($attempt = 1; ; $attempt++) {
    try { Move-Item -LiteralPath $from -Destination $to -Force; return }
    catch {
      if ($attempt -ge 10) { throw }
      Start-Sleep -Milliseconds 300
    }
  }
}

function Test-Unlocked([string]$path) {
  try { [System.IO.File]::Open($path, 'Open', 'ReadWrite', 'None').Close(); return $true }
  catch { return $false }
}

function Write-Failure([string]$reason) {
  Write-Log "failed: $reason"
  @{ version = $Version; reason = $reason } | ConvertTo-Json |
    Set-Content -LiteralPath (Join-Path $State 'failed.json') -Encoding UTF8
}

function Move-Recorded([string]$from, [string]$to) {
  Move-Patiently $from $to
  [void]$moves.Add(@($from, $to))
}

function Undo-Swap() {
  while ($moves.Count -gt 0) {
    $last = $moves[$moves.Count - 1]
    Move-Patiently $last[1] $last[0]
    $moves.RemoveAt($moves.Count - 1)
  }
  Write-Log 'the previous version is back in place'
}

# The new version may have changed the library's format before it gave up, and
# the previous one cannot read that. What it left is set aside, not deleted.
function Restore-Library() {
  if (-not (Test-Path -LiteralPath $Snapshot)) { return }
  foreach ($suffix in '-wal', '-shm', '') {
    $file = "$Database$suffix"
    if (Test-Path -LiteralPath $file) { Move-Patiently $file "$Database.from-$Version$suffix" }
  }
  Copy-Item -LiteralPath $Snapshot -Destination $Database
  Write-Log 'the library is back to how it was before the update'
}

# A copy that was installed is in Windows' list of apps, with its version. An
# unpacked copy is not, even when there is an installed one somewhere else.
function Update-AppList() {
  try {
    $entry = Get-ItemProperty -LiteralPath $UninstallKey -ErrorAction SilentlyContinue
    if ($entry -and "$($entry.InstallLocation)".TrimEnd('\') -eq $Install.TrimEnd('\')) {
      Set-ItemProperty -LiteralPath $UninstallKey -Name DisplayVersion -Value $Version
    }
  } catch { Write-Log "the list of installed apps still shows the previous version: $($_.Exception.Message)" }
}

function Start-Old() {
  try { Start-Process -FilePath $exe -WorkingDirectory $Install }
  catch { Write-Log "could not start the previous version: $($_.Exception.Message)" }
}

Write-Log "updating to $Version in $Install"

# 1. Wait for the app to be gone.
$deadline = (Get-Date).AddSeconds($ExitTimeoutSeconds)
while ((Get-Date) -lt $deadline) {
  $process = Get-Process -Id $OldPid -ErrorAction SilentlyContinue
  if ((-not $process -or ($process.Path -and $process.Path -ne $exe)) -and (Test-Unlocked $exe)) { break }
  Start-Sleep -Milliseconds 250
}
if (-not (Test-Unlocked $exe)) {
  Write-Failure 'Marmelade did not close in time. Nothing was changed.'
  exit 2
}

# 2. Bring the new files over. Nothing installed is touched yet.
try {
  New-Item -ItemType Directory -Force -Path $old, $new | Out-Null
  (Get-Item -LiteralPath $work -Force).Attributes = 'Directory, Hidden'
  foreach ($item in Get-ChildItem -LiteralPath $Payload -Force) {
    Copy-Item -LiteralPath $item.FullName -Destination $new -Recurse -Force
  }
} catch {
  Write-Failure "The new files could not be copied ($($_.Exception.Message)). Nothing was changed."
  Remove-Item -LiteralPath $run -Recurse -Force -ErrorAction SilentlyContinue
  Start-Old
  exit 3
}

# 3. Swap, one name at a time.
try {
  foreach ($name in @(Get-ChildItem -LiteralPath $new -Force | ForEach-Object { $_.Name })) {
    $here = Join-Path $Install $name
    if (Test-Path -LiteralPath $here) { Move-Recorded $here (Join-Path $old $name) }
    Move-Recorded (Join-Path $new $name) $here
  }
  Write-Log 'the new version is in place'
} catch {
  $reason = $_.Exception.Message
  try { Undo-Swap } catch {
    Write-Failure "A file could not be replaced ($reason), and putting the old ones back failed too. They are in $old"
    exit 5
  }
  Write-Failure "A file could not be replaced ($reason). The previous version was put back."
  Start-Old
  exit 4
}

# 4. Start it, and see that it gets as far as showing the library.
$failure = $null
try {
  $started = Start-Process -FilePath $exe -WorkingDirectory $Install -ArgumentList '--post-update', $Version -PassThru
  # Without this, ExitCode is empty once the process has ended.
  [void]$started.Handle
  $deadline = (Get-Date).AddSeconds($HealthTimeoutSeconds)
  while ((Get-Date) -lt $deadline -and -not (Test-Path -LiteralPath $ok)) {
    if ($started.HasExited) { break }
    Start-Sleep -Milliseconds 300
  }
  # Asked after the wait, so that one ending in its last moment counts too.
  # Zero is somebody closing the window.
  if (-not (Test-Path -LiteralPath $ok) -and $started.HasExited -and $started.ExitCode -ne 0) {
    $failure = "Version $Version could not start (code $($started.ExitCode))."
  }
} catch {
  $failure = "Version $Version could not be started ($($_.Exception.Message))."
}

if ($failure) {
  try { Undo-Swap; Restore-Library } catch {
    Write-Failure "$failure Going back failed too ($($_.Exception.Message)). The previous version is in $old, and your library is in $Snapshot"
    exit 7
  }
  Write-Failure "$failure The previous version was put back."
  Start-Old
  exit 6
}

if (Test-Path -LiteralPath $ok) {
  Write-Log "updated to $Version"
  Update-AppList
  # Something from the old version can still be running, such as the MCP
  # adapter. What cannot go now is removed the next time Marmelade starts.
  Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
} else {
  Write-Log "$Version is running but has not said so; keeping the previous version in $old"
}
exit 0
''';

/// Says whether scripts may run here, and whether a second copy of the app is
/// open from the same place.
const updateProbeScript = r'''
param([Parameter(Mandatory = $true)][string]$Exe)
$ErrorActionPreference = 'SilentlyContinue'
$name = [System.IO.Path]::GetFileNameWithoutExtension($Exe)
$copies = @(Get-Process -Name $name | Where-Object { $_.Path -eq $Exe }).Count
$free = ([System.IO.DriveInfo]::new([System.IO.Path]::GetPathRoot($Exe))).AvailableFreeSpace
Write-Output "copies=$copies free=$free"
''';
