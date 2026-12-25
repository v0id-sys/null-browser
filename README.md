# v0id Browser 0.7.0 · Alpine

A Windows 11 x64 browser with a Linux desktop feel. [Open Releases](https://github.com/v0id-sys/null-browser/releases) and choose the newest **v0id Browser — Windows x64** preview. Download the standalone `v0id-browser.exe` or extract `v0id-Windows-x64.zip` for the memory tool. Requires the [Microsoft WebView2 Evergreen Runtime](https://developer.microsoft.com/microsoft-edge/webview2/). The test executable is unsigned.

## Start browsing

Type a URL or DuckDuckGo query into either search field. Click the mountain/picture control at bottom right or use the menu to switch between the landscape and a solid background. The shortcuts open only when clicked. Drag empty space in the tab strip to move the window. Double-click it to maximise or restore.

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

The shell, input and static wallpaper run in Rust with native Win32 controls and GDI. No web engine on an initial blank tab, remote wallpaper requests, animation loops or background service. The original pixel landscape uses 864 × 480 × 4 bytes while displayed. The image buffer is dropped when browsing. By default only the active tab has a WebView2 instance. Settings can retain one additional loaded tab, increasing memory use. Inactive tabs remember their URL and title. Up to eight tabs are supported. Switching away can discard unsaved input, playback and back/forward history. A page can use more than the 150–200 MB goal. There is no hard RAM limit.

With one browser instance open, run `./measure-memory.ps1` in PowerShell from the extracted ZIP directory. Compare the start page with a loaded page. The private working set counts physical memory unique to each process. The script also sums working sets (shared pages can be double counted) and private committed bytes (which may not all be resident) in MiB across the current process tree. External WebView2 processes and GPU allocations may not be attributed. GitHub Actions checks startup, loads a minimal local HTML page and samples both states before publication.

The Windows preview uses normal system networking and a WebView2 profile at `%LOCALAPPDATA%\\v0id\\Browser\\WebView2`. It has no Tor routing. Cookies and site data can persist. Recent pages keeps the last 100 distinct paths in memory, removing queries and fragments. Clearing that list does not erase WebView2 data. Downloads opens the Windows Downloads folder. This is an early preview for testing.

## Development

Use Rust stable with Visual Studio C++ Build Tools and the Windows SDK. Run `cargo test`, then `cargo build --release`. GitHub Actions publishes successful builds on the windows-rust branch as Windows previews. The original NULL project is preserved on main.

## Settings and migration

Open ☰ → Settings for Windows, light or dark appearance, system or custom accent, wallpaper, search provider and the previous-tab option. Colours are adjusted for contrast. These options persist under the Windows user profile. Native file and security dialogs follow the OS.

Use ☰ → Import passwords for UTF-8 CSV exports with URL, username and password columns from Chrome, Edge, Brave or Firefox. Review the count before saving. Existing logins win on duplicate site and username. Saved login data is protected by Windows DPAPI for your user. Other software running as your user may still have access. Delete the original plaintext CSV after checking the import. Use Fill saved login on the matching HTTPS origin and confirm only on a page you trust.

Import bookmarks accepts exported HTML or compatible Chromium and Firefox JSON, flattened into a single list. Both importers accept up to 8 MiB and 10,000 entries. Use Settings to export bookmarks as HTML or remove an individual bookmark.

## Low-memory reading

Choose ☰ → Text only on a fresh tab, then enter a direct public HTTPS article URL. This persistent option fetches UTF-8 HTML up to 1 MiB with WinHTTP and shows plain text in a native scrolling control. No scripts, linked media, tracking pixels, sign-in cookies, redirects or interactive links. Switching modes reloads the active address and discards live page state. Disable Text only for full websites and video. Text mode works best with direct article links. WebView2 remains required for full browsing.

## Gaming mode

Use ☰ → Gaming mode or Ctrl+F8 to skip start-page artwork and mark the web view as hidden when minimised. This leaves the current page loaded. Websites may pause when hidden. The previous-tab preference remains in effect. For a larger saving use Sleep this tab after saving your work. This unloads the foreground page, interrupting any playback, and F5 requests its URL again. No CPU or RAM ceiling is enforced.
