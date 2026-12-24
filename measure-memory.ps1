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
'Total working set: {0:N2} MB | Total private committed: {1:N2} MB' -f (($rows | Measure-Object WorkingSetMB -Sum).Sum), (($rows | Measure-Object PrivateMB -Sum).Sum)
