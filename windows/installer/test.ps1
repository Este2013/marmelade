# Installs, updates and uninstalls for real, and looks at what is left. For
# GitHub's computers only: it uses the real folders, library included.
#
# With -NextZip, the installed app also updates itself to that build. That
# takes an installer whose app was built with
# --dart-define=MARMELADE_UPDATE_API=http://localhost:8099
param(
  [Parameter(Mandatory = $true)][string]$Setup,
  [Parameter(Mandatory = $true)][string]$Version,
  [string]$Build = 'build/windows/x64/runner/Release',
  [string]$NextZip,
  [string]$NextVersion
)
$ErrorActionPreference = 'Stop'
if ($env:GITHUB_ACTIONS -ne 'true') { throw 'This would install over your own Marmelade.' }

$app = "$env:LOCALAPPDATA\Programs\Marmelade"
$exe = "$app\marmelade.exe"
$library = "$env:APPDATA\dev.este2013\marmelade"
$key = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\{97AD0E8F-6824-46A3-AF98-9981B667885B}_is1'
$shortcut = "$env:APPDATA\Microsoft\Windows\Start Menu\Programs\Marmelade.lnk"
$Setup = (Resolve-Path $Setup).Path
$script:started = @()

function Check([string]$what, $holds) {
  if (-not $holds) { throw "Not so: $what" }
  Write-Host "ok  $what"
}
function Wait-For([string]$what, [int]$seconds, [scriptblock]$test) {
  $deadline = (Get-Date).AddSeconds($seconds)
  while (-not (& $test)) {
    if ((Get-Date) -gt $deadline) { throw "Did not happen in ${seconds}s: $what" }
    Start-Sleep -Milliseconds 500
  }
  Write-Host "ok  $what"
}
function Invoke-Setup([string[]]$more) {
  $log = Join-Path $env:RUNNER_TEMP 'setup.log'
  $run = Start-Process $Setup -Wait -PassThru -ArgumentList (@('/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', "/LOG=`"$log`"") + $more)
  if ($run.ExitCode -ne 0) { Get-Content $log | Select-Object -Last 25 | Write-Host }
  $run.ExitCode
}
function Start-Adapter([string]$path) {
  # Waits on its input, the way an AI app keeps it.
  $info = [Diagnostics.ProcessStartInfo]::new($path)
  $info.RedirectStandardInput = $true
  $info.UseShellExecute = $false
  $process = [Diagnostics.Process]::Start($info)
  Start-Sleep 2
  if ($process.HasExited) { throw 'The adapter did not stay open.' }
  $script:started += $process
  $process
}
function Shown-Version { (Get-ItemProperty $key).DisplayVersion }

try {
  # A library, and an unpacked copy with something of its owner's beside it.
  $old = "$env:RUNNER_TEMP\Mes applis é\marmelade"
  New-Item -ItemType Directory -Force $old, "$library\updates", "$library\control" | Out-Null
  Copy-Item "$Build\*" $old -Recurse
  Set-Content "$old\holiday.txt" 'mine'
  Set-Content "$library\keep.txt" 'mine'
  # As Windows PowerShell writes it, for the updater.
  [IO.File]::WriteAllText("$library\updates\update.log", "2026-01-01T00:00:00.000  updating to $Version in $old`r`n", [Text.UTF8Encoding]::new($true))

  Write-Host '--- installing'
  Check 'installs' ((Invoke-Setup) -eq 0)
  Check 'is in the person''s own programs' (Test-Path $exe)
  Check 'has the adapter' ((& "$app\marmelade_mcp.exe" --version) -eq "marmelade_mcp $Version")
  Check 'is in the Start menu' (Test-Path $shortcut)
  Check 'Windows shows its version' ((Shown-Version) -eq $Version)
  foreach ($runtime in 'msvcp140.dll', 'vcruntime140.dll', 'vcruntime140_1.dll') { Check "brings $runtime" (Test-Path "$app\$runtime") }
  $trial = Start-Process $exe '--self-test' -Wait -PassThru
  Check 'starts' ($trial.ExitCode -eq 0)
  Check 'leaves the unpacked copy when not asked' (Test-Path "$old\marmelade.exe")

  Write-Host '--- installing again, with an AI app using the adapter, and moving over'
  $adapter = Start-Adapter "$app\marmelade_mcp.exe"
  Check 'installs over itself' ((Invoke-Setup '/REMOVEOLDCOPY=1') -eq 0)
  Check 'the adapter goes on running' (-not $adapter.HasExited)
  Check 'the adapter was replaced' ((& "$app\marmelade_mcp.exe" --version) -eq "marmelade_mcp $Version")
  $left = (Get-ChildItem $old -Force | Sort-Object Name).Name -join ','
  Check "the unpacked copy is gone, but not the adapter or their file ($left)" ($left -eq 'holiday.txt,marmelade_mcp.exe')

  if ($NextZip) {
    Write-Host '--- while it is open'
    $env:MARMELADE_SECTION = 'albums'
    $open = Start-Process $exe -WorkingDirectory $app -PassThru
    Start-Sleep 15
    $second = Start-Process $exe -WorkingDirectory $app -PassThru
    [void]$second.Handle
    Wait-For 'starting it again ends by itself' 30 { $second.HasExited }
    Check 'without an error' ($second.ExitCode -eq 0)
    Check 'and leaves the first one open, alone' ((@(Get-Process marmelade).Id -join ',') -eq "$($open.Id)")
    Check 'installing stops' ((Invoke-Setup) -ne 0)
    Check 'and leaves it open' (-not $open.HasExited)
    [void]$open.CloseMainWindow()
    Wait-For 'it closes' 60 { $open.HasExited }

    Write-Host '--- the app updates itself'
    $site = New-Item -ItemType Directory -Force "$env:RUNNER_TEMP\site\repos\Este2013\marmelade"
    $name = "marmelade-$NextVersion-windows-x64.zip"
    Copy-Item $NextZip "$env:RUNNER_TEMP\site\$name"
    # The installer is listed too, first, as in a real release.
    $files = @(
      @{ name = "marmelade-$NextVersion-windows-setup.exe"; url = 'nowhere'; from = $Setup },
      @{ name = $name; url = "http://localhost:8099/$name"; from = $NextZip }
    ) | ForEach-Object {
      @{ name = $_.name; state = 'uploaded'; browser_download_url = $_.url; size = (Get-Item $_.from).Length
         digest = 'sha256:' + (Get-FileHash $_.from).Hash.ToLower() }
    }
    ConvertTo-Json -Depth 5 @(@{ tag_name = "v$NextVersion"; draft = $false; prerelease = $false; html_url = 'http://localhost:8099'; body = ''; assets = $files }) |
      Set-Content "$site\releases" -Encoding utf8NoBOM
    $server = Start-Process python -PassThru -WindowStyle Hidden -ArgumentList '-m', 'http.server', '8099', '--bind', '127.0.0.1', '-d', "`"$env:RUNNER_TEMP\site`""
    $script:started += $server
    Start-Sleep 3

    $env:MARMELADE_UPDATE = '1'
    Start-Process $exe -WorkingDirectory $app
    Remove-Item Env:MARMELADE_UPDATE
    Wait-For 'the new version is installed, and Windows shows it' 180 { (Shown-Version) -eq $NextVersion }
    Check 'it is the new program' ((Get-Item $exe).VersionInfo.ProductVersion -like "$NextVersion*")
    Check 'the uninstaller is still there' (Test-Path "$app\unins000.exe")

    Write-Host '--- while it is open, and with an older installer'
    Check 'it is open' (@(Get-Process marmelade).Path -contains $exe)
    Check 'an older installer stops' ((Invoke-Setup) -ne 0)
    $removal = Start-Process "$app\unins000.exe" -Wait -PassThru -ArgumentList '/VERYSILENT', '/SUPPRESSMSGBOXES'
    Check 'uninstalling stops while it is open' (Test-Path $exe)
    Get-Process marmelade | ForEach-Object { [void]$_.CloseMainWindow() }
    Wait-For 'it closes' 60 { -not (Get-Process marmelade -ErrorAction SilentlyContinue) }
    Check 'an older installer still stops' ((Invoke-Setup) -ne 0)
    Check 'and changed nothing' ((Get-Item $exe).VersionInfo.ProductVersion -like "$NextVersion*")
  }

  Write-Host '--- uninstalling, with an AI app using the adapter'
  $adapter = Start-Adapter "$app\marmelade_mcp.exe"
  Start-Process "$app\unins000.exe" -Wait -ArgumentList '/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART'
  Wait-For 'its folder is gone' 60 { -not (Test-Path $app) }
  Check 'it left the Start menu' (-not (Test-Path $shortcut))
  Check 'Windows no longer lists it' (-not (Test-Path $key))
  Check 'the library is still there' (Test-Path "$library\keep.txt")
} catch {
  if (Test-Path $app) { Get-ChildItem $app -Force | Out-String | Write-Host }
  Get-Content "$library\updates\*.log" -ErrorAction SilentlyContinue | Write-Host
  Get-ChildItem "$library\logs\*.log" -ErrorAction SilentlyContinue | ForEach-Object { Get-Content $_ | Select-Object -Last 60 | Write-Host }
  throw
} finally {
  $script:started | Where-Object { -not $_.HasExited } | ForEach-Object { $_.Kill() }
}
