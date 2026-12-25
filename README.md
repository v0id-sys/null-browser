# v0id Browser 0.2.2 · Alpine

A Windows 11 x64 browser with a Linux desktop feel. [Open Releases](https://github.com/v0id-sys/null-browser/releases) and choose the newest **v0id Browser — Windows x64** preview. Download the standalone `v0id-browser.exe` or extract `v0id-Windows-x64.zip` for the memory tool. Requires the [Microsoft WebView2 Evergreen Runtime](https://developer.microsoft.com/microsoft-edge/webview2/). The test executable is unsigned.

## Start browsing

Type a URL or DuckDuckGo query into either search field. Click the mountain/picture control at bottom right or use the menu to switch between the landscape and a solid dark background for this session. The shortcuts open only when clicked. Drag empty space in the tab strip to move the window. Double-click it to maximise or restore.

| Action | Key |
| --- | --- |
| Focus the address bar | Ctrl+L |
| Select all text in a native field | Ctrl+A |
| Open a tab | Ctrl+T |
| Close a tab | Ctrl+W or middle click |
| Next tab | Ctrl+Tab |
| Back or forward | Alt+Left or Alt+Right |
| Start page | Alt+Home |
| Reload | Ctrl+R or F5 |

Some key combinations are handled by the web engine while a page has focus. The toolbar remains available.

## Footprint and limitations

The shell, input and static wallpaper run in Rust with native Win32 controls and GDI. No web engine on an initial blank tab, remote wallpaper requests, animation loops or background service. The original pixel landscape uses 864 × 480 × 4 bytes while displayed. The image buffer is dropped when browsing. The one active WebView2 instance hosts the web page. Inactive tabs remember their URL and title. Up to eight tabs are supported. Switching away can discard unsaved input, playback and back/forward history. A page can use more than the 150–200 MB goal. There is no hard RAM limit.

With one browser instance open, run `./measure-memory.ps1` in PowerShell from the extracted ZIP directory. Compare the start page with a loaded page. The private working set counts physical memory unique to each process. The script also sums working sets (shared pages can be double counted) and private committed bytes (which may not all be resident) in MiB across the current process tree. External WebView2 processes and GPU allocations may not be attributed. GitHub Actions checks startup, loads a minimal local HTML page and samples both states before publication.

The Windows preview uses normal system networking and a WebView2 profile at `%LOCALAPPDATA%\\v0id\\Browser\\WebView2`. It has no Tor routing. Cookies and site data can persist. There is no dedicated history, bookmarks or extensions UI yet. This is an early preview for testing.

## Development

Use Rust stable with Visual Studio C++ Build Tools and the Windows SDK. Run `cargo test`, then `cargo build --release`. GitHub Actions publishes successful builds on the windows-rust branch as Windows previews. The original NULL project is preserved on main.
