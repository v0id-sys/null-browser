param([int]$RootPid = 0)
if ($RootPid -eq 0) {
  $root = Get-Process -Name 'v0id-browser' -ErrorAction SilentlyContinue | Sort-Object StartTime -Descending | Select-Object -First 1
  if (-not $root) { throw 'Start v0id-browser.exe before measuring.' }
  $RootPid = $root.Id
}
$all = @(Get-CimInstance Win32_Process)
$ids = [System.Collections.Generic.HashSet[int]]::new()
[void]$ids.Add($RootPid)
do {
  $changed = $false
  foreach ($p in $all) {
    if ($ids.Contains([int]$p.ParentProcessId) -and $ids.Add([int]$p.ProcessId)) { $changed = $true }
  }
} while ($changed)
$rows = foreach ($id in $ids) {
  $p = Get-Process -Id $id -ErrorAction SilentlyContinue
  if ($p) {
    [pscustomobject]@{ Name = $p.ProcessName; PID = $p.Id; WorkingSetMB = [math]::Round($p.WorkingSet64 / 1MB, 2); PrivateMB = [math]::Round($p.PrivateMemorySize64 / 1MB, 2) }
  }
}
$rows | Format-Table -AutoSize
'Summed working sets: {0:N2} MiB | Private committed: {1:N2} MiB' -f (($rows | Measure-Object WorkingSetMB -Sum).Sum), (($rows | Measure-Object PrivateMB -Sum).Sum)
try {
  $counters = @(Get-CimInstance -ClassName Win32_PerfRawData_PerfProc_Process -ErrorAction Stop |
      Where-Object { $ids.Contains([int]$_.IDProcess) -and $null -ne $_.WorkingSetPrivate })
  if ($counters.Count -ne @($rows).Count) { throw "Missing process counters" }
  $resident = ($counters | Measure-Object -Property WorkingSetPrivate -Sum).Sum / 1MB
  'Private working set across {0} processes: {1:N2} MiB' -f $counters.Count, $resident
} catch {
  Write-Warning "Private working set unavailable for this sample. Try again when the page settles."
}
