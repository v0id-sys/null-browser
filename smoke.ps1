$ErrorActionPreference = "Stop"
Add-Type -AssemblyName System.Drawing
Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class WindowProbe {
  [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h,int cmd);
  [DllImport("user32.dll")] public static extern IntPtr GetLastActivePopup(IntPtr h);
  [DllImport("user32.dll")] public static extern IntPtr GetDlgItem(IntPtr h,int id);
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out Rect r);
  [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint id);
  [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
  public static IntPtr Menu(uint pid) {
    IntPtr h=IntPtr.Zero;
    while ((h=FindWindowEx(IntPtr.Zero,h,"#32768",null))!=IntPtr.Zero) {
      uint id;
      GetWindowThreadProcessId(h,out id);
      if (pid==id && IsWindowVisible(h)) return h;
    }
    return IntPtr.Zero;
  }
  [StructLayout(LayoutKind.Sequential)]
  public struct Rect {public int Left,Top,Right,Bottom;}
  [DllImport("user32.dll")]
  public static extern bool GetClientRect(IntPtr window,out Rect rect);
  [DllImport("user32.dll")]
  public static extern bool PrintWindow(IntPtr window,IntPtr dc,uint flags);
  [DllImport("user32.dll")]
  public static extern bool MoveWindow(IntPtr window,int x,int y,int width,int height,bool redraw);
  [DllImport("user32.dll")]
  public static extern IntPtr SetThreadDpiAwarenessContext(IntPtr context);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)]
  public static extern IntPtr FindWindowEx(IntPtr parent, IntPtr previous, string name, string title);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)]
  public static extern IntPtr SendMessage(IntPtr window, uint msg, IntPtr w, string text);
  [DllImport("user32.dll")]
  public static extern bool PostMessage(IntPtr window, uint msg, IntPtr w, IntPtr l);
}
'@
function Save-BrowserFrame([string]$Name) {
  # Only the test browser's own client area, never the desktop.
  Start-Sleep -Milliseconds 500
  $bounds=[WindowProbe+Rect]::new()
  if (-not [WindowProbe]::GetClientRect($hwnd,[ref]$bounds)) {throw "No window bounds"}
  $width=$bounds.Right
  $height=$bounds.Bottom
  $bmp = [System.Drawing.Bitmap]::new($width,$height,[System.Drawing.Imaging.PixelFormat]::Format24bppRgb)
  try {
    $graphics = [System.Drawing.Graphics]::FromImage($bmp)
    $dc = $graphics.GetHdc()
    try {
      if (-not [WindowProbe]::PrintWindow($hwnd,$dc,3)) {throw "Window capture failed"}
    } finally { $graphics.ReleaseHdc($dc); $graphics.Dispose() }
    $palette = @{}
    for ($x=9;$x -lt $width;$x+=13) {
      for ($y=4;$y -lt $height;$y+=13) { $palette[$bmp.GetPixel($x,$y).ToArgb()]=$true }
    }
    if ($palette.Count -lt 10) {throw "Blank window capture for $Name"}
    $bmp.Save((Join-Path $PWD "dist/$Name.png"),[System.Drawing.Imaging.ImageFormat]::Png)
    Write-Host "Saved $Name.png with $($palette.Count) sampled colours"
  } finally { $bmp.Dispose() }
}
[void][WindowProbe]::SetThreadDpiAwarenessContext(-4)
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
  [void][WindowProbe]::MoveWindow($hwnd,0,0,1000,688,$true)
  Start-Sleep -Seconds 2
  Write-Host "Native start page"
  & ./measure-memory.ps1 -RootPid $browser.Id
  [void][WindowProbe]::PostMessage($hwnd,0x8002,32,0)
  Save-BrowserFrame 'Light'
  [void][WindowProbe]::PostMessage($hwnd,0x8002,33,0)
  Save-BrowserFrame 'Alpine'
  # Native menus occupy their own top-level HWND. Print only this process's
  # menu, at its exact window coordinates, over its own browser capture.
  $frame=[Drawing.Bitmap]::new((Join-Path $PWD 'dist/Alpine.png'))
  try {
    [void][WindowProbe]::PostMessage($hwnd,0x8002,16,0)
    Start-Sleep -Milliseconds 650
    $menu=[WindowProbe]::Menu($browser.Id)
    if ($menu -eq 0) {throw "Menu did not open"}
    $r=[WindowProbe+Rect]::new()
    $parent=[WindowProbe+Rect]::new()
    [void][WindowProbe]::GetWindowRect($menu,[ref]$r)
    [void][WindowProbe]::GetWindowRect($hwnd,[ref]$parent)
    $popup=[Drawing.Bitmap]::new(($r.Right-$r.Left),($r.Bottom-$r.Top),[Drawing.Imaging.PixelFormat]::Format24bppRgb)
    $g=[Drawing.Graphics]::FromImage($popup)
    $dc=$g.GetHdc()
    try {
      if (-not [WindowProbe]::PrintWindow($menu,$dc,2)) {throw "Menu capture failed"}
    } finally {$g.ReleaseHdc($dc); $g.Dispose()}
    $g=[Drawing.Graphics]::FromImage($frame)
    $g.DrawImageUnscaled($popup,($r.Left-$parent.Left),($r.Top-$parent.Top))
    $g.Dispose()
    $popup.Dispose()
    $frame.Save((Join-Path $PWD 'dist/Menu.png'),[Drawing.Imaging.ImageFormat]::Png)
  } finally {
    $frame.Dispose()
    [void][WindowProbe]::PostMessage($hwnd,31,0,0)
    Start-Sleep -Milliseconds 250
  }
  [void][WindowProbe]::PostMessage($hwnd,0x8002,14,0)
  Save-BrowserFrame 'Midnight'
  [void][WindowProbe]::PostMessage($hwnd,0x8002,14,0)
  [void][WindowProbe]::PostMessage($hwnd,0x8002,2,0)
  Start-Sleep -Milliseconds 300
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
          $html=@'
<!doctype html><meta charset="utf-8"><title>Alpine Field Notes</title>
<style>
body{margin:0;background:#eff2ee;color:#162a2b;font:16px "Segoe UI",sans-serif}main{width:78%;max-width:880px;margin:auto}
header,footer{display:flex;align-items:center;justify-content:space-between;padding:26px 0;border-bottom:1px solid #c7d1cb}
aside{font:13px Consolas,monospace;color:#406660;letter-spacing:2px}h1{font:normal 62px/1.06 Georgia,serif;letter-spacing:-2px;margin:19px 0}
article{padding:65px 0 47px}p{font:20px/1.6 Georgia,serif;color:#46625e;max-width:610px}
footer{border-top:1px solid #c7d1cb;border-bottom:0;font-size:14px}
</style>
<main><header><strong>Alpine Field Notes</strong><aside>FIELD JOURNAL</aside></header>
<article><aside>01 &nbsp; / &nbsp; THE HIGH COUNTRY</aside><h1>First light on the ridge</h1>
<p>The trail climbs through the last stand of snow gums. Above the tree line, the only sound is the wind moving through the grass.</p></article>
<footer><span>Morning walk</span><span>3 min read</span></footer></main>
'@
          $bytes=[Text.Encoding]::ASCII.GetBytes("HTTP/1.1 200 OK`r`nContent-Type: text/html`r`nContent-Length: $($html.Length)`r`nConnection: close`r`n`r`n$html")
          $stream.Write($bytes,0,$bytes.Length)
        }
      } finally { $client.Dispose() }
    }
    Start-Sleep -Milliseconds 100
    $browser.Refresh()
    if ($browser.HasExited) {throw "Browser exited during navigation"}
    if ($browser.MainWindowTitle -like '*Alpine Field Notes*') {break}
  } while ([DateTime]::UtcNow -lt $until)
  if ($browser.MainWindowTitle -notlike '*Alpine Field Notes*') {throw "WebView2 did not display the local fixture within 30 seconds"}
  Start-Sleep -Seconds 3
  Write-Host "Local HTML page loaded"
  & ./measure-memory.ps1 -RootPid $browser.Id
  Save-BrowserFrame 'Browsing'
  [void][WindowProbe]::PostMessage($hwnd,0x8002,49,0)
  Start-Sleep -Milliseconds 500
  [void][WindowProbe]::ShowWindow($hwnd,6)
  Start-Sleep -Seconds 3
  Write-Host "Minimized gaming mode"
  & ./measure-memory.ps1 -RootPid $browser.Id
  [void][WindowProbe]::ShowWindow($hwnd,9)
  Start-Sleep -Milliseconds 500
  $browser.Refresh()
  if ($browser.MainWindowTitle -notlike '*Alpine Field Notes*') {throw 'Lost active page on restore'}
  [void][WindowProbe]::PostMessage($hwnd,0x8002,50,0)
  Start-Sleep -Seconds 1
  $dlg=[WindowProbe]::GetLastActivePopup($hwnd)
  if ($dlg -eq $hwnd -or $dlg -eq 0) {throw 'Missing sleep confirmation'}
  $yes=[WindowProbe]::GetDlgItem($dlg,6)
  if ($yes -eq 0) {throw 'Missing sleep button'}
  [void][WindowProbe]::PostMessage($yes,245,0,0)
  Start-Sleep -Seconds 5
  $browser.Refresh()
  if ($browser.MainWindowTitle -notlike 'Tab asleep*') {throw 'Tab sleep failed'}
  Write-Host "Manual standby sample"
  & ./measure-memory.ps1 -RootPid $browser.Id
  [void][WindowProbe]::PostMessage($hwnd,0x8002,49,0)
  Start-Sleep -Milliseconds 300
  [void][WindowProbe]::PostMessage($hwnd,0x8002,2,0)
  Start-Sleep -Milliseconds 600
  $browser.Refresh()
  if ($browser.MainWindowTitle -ne 'v0id Browser') {throw "New tab failed"}
  Save-BrowserFrame 'Tabs'
  Write-Host "New-tab smoke test passed"
} finally {
  if ($server) {$server.Stop()}
  if (-not $browser.HasExited) {
    [void]$browser.CloseMainWindow()
    if (-not $browser.WaitForExit(5000)) {$browser.Kill()}
  }
}

# Fresh process, no full page visits. Use a direct HTTPS HTML page.
$reader=Start-Process -FilePath (Resolve-Path dist/v0id-browser.exe).Path -PassThru
try {
  Start-Sleep -Seconds 2
  $reader.Refresh()
  $hwnd=$reader.MainWindowHandle
  [void][WindowProbe]::PostMessage($hwnd,0x8002,48,0)
  Start-Sleep -Milliseconds 400
  $field=[WindowProbe]::FindWindowEx($hwnd,0,'Edit',$null)
  [void][WindowProbe]::SendMessage($field,12,0,'https://www.wikipedia.org/')
  [void][WindowProbe]::PostMessage($field,256,13,0)
  for ($i=0;$i -lt 100;$i++){
    Start-Sleep -Milliseconds 200
    $reader.Refresh()
    if ($reader.MainWindowTitle -like 'Text *'){break}
  }
  Write-Host "Native reader result" $reader.MainWindowTitle
  & ./measure-memory.ps1 -RootPid $reader.Id
  if ($reader.MainWindowTitle -notlike 'Text loaded*'){throw 'Native reader test failed'}
  if (Get-CimInstance Win32_Process | Where-Object { $_.ParentProcessId -eq $reader.Id -and $_.Name -eq 'msedgewebview2.exe' }){throw 'Reader started WebView2'}
} finally {
  if (!$reader.HasExited){[void]$reader.CloseMainWindow();[void]$reader.WaitForExit(5000)}
}
