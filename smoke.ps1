$ErrorActionPreference = "Stop"
Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class WindowProbe {
  [DllImport("user32.dll", CharSet=CharSet.Unicode)]
  public static extern IntPtr FindWindowEx(IntPtr parent, IntPtr previous, string name, string title);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)]
  public static extern IntPtr SendMessage(IntPtr window, uint msg, IntPtr w, string text);
  [DllImport("user32.dll")]
  public static extern bool PostMessage(IntPtr window, uint msg, IntPtr w, IntPtr l);
}
'@
$browser=Start-Process -FilePath (Resolve-Path dist/v0id-browser.exe).Path -PassThru
$server = $null
try {
  for ($i=0; $i -lt 50; $i++) {
    Start-Sleep -Milliseconds 200
    $browser.Refresh()
    if ($browser.HasExited) { throw "Browser exited at startup" }
    if ($browser.MainWindowHandle -ne 0) { break }
  }
  $hwnd=$browser.MainWindowHandle
  if ($hwnd -eq 0) {throw "No native window appeared"}
  Start-Sleep -Seconds 2
  Write-Host "Native start page"
  & ./measure-memory.ps1 -RootPid $browser.Id
  $field=[WindowProbe]::FindWindowEx($hwnd,0,'Edit',$null)
  if ($field -eq 0) {throw "No search control"}
  $server=[Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback,0)
  $server.Start()
  $url="http://127.0.0.1:$($server.LocalEndpoint.Port)/"
  [void][WindowProbe]::SendMessage($field,12,0,$url)
  [void][WindowProbe]::PostMessage($field,256,13,0)
  $until=[DateTime]::UtcNow.AddSeconds(30)
  do {
    if ($server.Pending()) {
      $client=$server.AcceptTcpClient()
      try {
        $stream=$client.GetStream()
        $stream.ReadTimeout=1500
        $data=New-Object byte[] 4096
        try {$size=$stream.Read($data,0,$data.Length)} catch {continue}
        if ($size -gt 0) {
          $html='<!doctype html><title>AlpineTestPage</title><h1>Test page</h1><p>Local WebView2 smoke check</p>'
          $bytes=[Text.Encoding]::ASCII.GetBytes("HTTP/1.1 200 OK`r`nContent-Type: text/html`r`nContent-Length: $($html.Length)`r`nConnection: close`r`n`r`n$html")
          $stream.Write($bytes,0,$bytes.Length)
        }
      } finally { $client.Dispose() }
    }
    Start-Sleep -Milliseconds 100
    $browser.Refresh()
    if ($browser.HasExited) {throw "Browser exited during navigation"}
    if ($browser.MainWindowTitle -like '*AlpineTestPage*') {break}
  } while ([DateTime]::UtcNow -lt $until)
  if ($browser.MainWindowTitle -notlike '*AlpineTestPage*') {throw "WebView2 did not display the local fixture within 30 seconds"}
  Start-Sleep -Seconds 3
  Write-Host "Local HTML page loaded"
  & ./measure-memory.ps1 -RootPid $browser.Id
  [void][WindowProbe]::PostMessage($hwnd,0x8002,2,0)
  Start-Sleep -Milliseconds 600
  $browser.Refresh()
  if ($browser.MainWindowTitle -ne 'v0id Browser') {throw "New tab failed"}
  Write-Host "New-tab smoke test passed"
} finally {
  if ($server) {$server.Stop()}
  if (-not $browser.HasExited) {
    [void]$browser.CloseMainWindow()
    if (-not $browser.WaitForExit(5000)) {$browser.Kill()}
  }
}
