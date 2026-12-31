# Makes the installer from a finished release build, with a pinned Inno Setup.
param(
  [Parameter(Mandatory = $true)][string]$Version,
  [string]$Build = 'build/windows/x64/runner/Release',
  [string]$Output = '.'
)
$ErrorActionPreference = 'Stop'

$inno = '6.7.4'
$sha256 = 'A549929319F9120716677C685535CA4671E4B937B5FDC87E2585F32D8EB30E8C'
$tools = Join-Path ([IO.Path]::GetTempPath()) "inno-$inno"
$compiler = Join-Path $tools 'ISCC.exe'

if (-not (Test-Path $compiler)) {
  $download = "$tools.exe"
  $tag = 'is-' + $inno.Replace('.', '_')
  Invoke-WebRequest "https://github.com/jrsoftware/issrc/releases/download/$tag/innosetup-$inno.exe" -OutFile $download
  $found = (Get-FileHash $download -Algorithm SHA256).Hash
  if ($found -ne $sha256) { throw "Inno Setup is not the file it was: $found" }
  $setup = Start-Process $download -Wait -PassThru -ArgumentList '/VERYSILENT', '/SUPPRESSMSGBOXES', '/CURRENTUSER', '/NOICONS', "/DIR=`"$tools`""
  if ($setup.ExitCode -ne 0) { throw "Inno Setup did not install ($($setup.ExitCode))." }
}

$folder = (Resolve-Path $Build).Path
$into = (Resolve-Path $Output).Path
& $compiler /Qp "/DAppVersion=$Version" "/DBuild=$folder" "/O$into" (Join-Path $PSScriptRoot 'marmelade.iss')
if ($LASTEXITCODE -ne 0) { throw "The installer could not be made ($LASTEXITCODE)." }
Join-Path $into "marmelade-$Version-windows-setup.exe"
