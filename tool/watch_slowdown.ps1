# Records what the PC is doing, once a second, while you reproduce a slowdown.
#
#   powershell -File tool\watch_slowdown.ps1            # 120 seconds, then stops
#   powershell -File tool\watch_slowdown.ps1 -Seconds 300
#
# Start it, switch to marmelade, resize the window / open an artist a few times,
# wait for it to finish. It only READS performance counters: it touches no app, no
# database and no setting. The result is a CSV in the temp folder, not the repo.
param(
  [int]$Seconds = 120,
  [string]$Out = (Join-Path $env:TEMP 'marmelade_slowdown_watch.csv')
)
$ErrorActionPreference = 'SilentlyContinue'

'time,cpu_total_pct,ram_available_mb,commit_pct,gpu_adapter_vram_mb,app_pid,app_private_mb,app_cpu_pct,app_vram_mb,busiest_three' |
  Set-Content -Path $Out -Encoding UTF8

$end = (Get-Date).AddSeconds($Seconds)
Write-Host "Recording for $Seconds s to $Out -- go and reproduce it now."
while ((Get-Date) -lt $end) {
  $s = Get-Counter -SampleInterval 1 -Counter @(
    '\Processor Information(_Total)\% Processor Time',
    '\Memory\Available MBytes',
    '\Memory\% Committed Bytes In Use',
    '\Process(*)\% Processor Time',
    '\GPU Adapter Memory(*)\Dedicated Usage',
    '\GPU Process Memory(*)\Dedicated Usage')
  $cooked = $s.CounterSamples

  $cpuTotal = ($cooked | Where-Object { $_.Path -like '*processor information(_total)*' }).CookedValue
  $ram      = ($cooked | Where-Object { $_.Path -like '*available mbytes' }).CookedValue
  $commit   = ($cooked | Where-Object { $_.Path -like '*committed bytes in use' }).CookedValue
  $adapter  = ($cooked | Where-Object { $_.Path -like '*gpu adapter memory*' } | Measure-Object CookedValue -Maximum).Maximum / 1MB

  $logical = [Environment]::ProcessorCount
  # Per-process CPU is in "% of one core" and can pass 100; divided by the number
  # of logical processors it is the share of the whole machine, as Task Manager shows.
  $busy = $cooked | Where-Object { $_.Path -like '*\process(*)\% processor time' -and $_.InstanceName -notin '_total', 'idle' } |
    Sort-Object CookedValue -Descending | Select-Object -First 3 |
    ForEach-Object { '{0} {1:F1}%' -f $_.InstanceName, ($_.CookedValue / $logical) }

  $app = Get-Process marmelade | Select-Object -First 1
  $appVram = 0
  if ($app) {
    $appVram = ($cooked | Where-Object { $_.Path -like '*gpu process memory*' -and $_.InstanceName -like "pid_$($app.Id)_*" } |
      Measure-Object CookedValue -Sum).Sum / 1MB
  }

  # F formats, never N: a thousands separator would be a stray comma in a CSV.
  '{0},{1:F1},{2:F0},{3:F1},{4:F0},{5},{6:F0},{7:F1},{8:F0},"{9}"' -f `
    (Get-Date -Format 'HH:mm:ss'), $cpuTotal, $ram, $commit, $adapter,
    $(if ($app) { $app.Id } else { '' }),
    $(if ($app) { $app.PrivateMemorySize64 / 1MB } else { 0 }),
    $(if ($app) { ($cooked | Where-Object { $_.Path -like '*\process(marmelade)\% processor time' }).CookedValue / $logical } else { 0 }),
    $appVram, ($busy -join '; ') | Add-Content -Path $Out -Encoding UTF8
}
Write-Host "Done. Send me: $Out"
