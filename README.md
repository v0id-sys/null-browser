# v0id Browser — Windows Rust preview

Direct-browsing desktop port inspired by the existing NULL Windows design. This branch is a separate Windows-only application; the original Tor and iOS code remains on main.

## Download

Go to **[GitHub Releases](https://github.com/v0id-sys/null-browser/releases)** and select the newest **v0id Browser — Windows x64** preview. Download `v0id-Windows-x64.zip`, extract it and launch `v0id-browser.exe`. You can also download the standalone executable from the release. Windows 11 normally includes the Microsoft Edge WebView2 Runtime; if it is missing, install the Evergreen Runtime from Microsoft.

This is an unsigned testing build, not an installer. No Rust, .NET or Node installation is necessary.

## Features

- Compact dark/red native Windows chrome and native new-tab screen.
- HTTP / HTTPS, address bar with DuckDuckGo search, ordinary JavaScript-enabled sites.
- Back, forward, reload, home, eight logical tabs, link popups redirected to tabs.
- Keyboard: Ctrl+L, Ctrl+T, Ctrl+W, Ctrl+R, Ctrl+Tab, Alt+Left / Right when the native shortcut is received.
- Persistent WebView2 profile in `%LOCALAPPDATA%\v0id\Browser\WebView2`.

## Performance design

The browser shell is Rust and Win32/GDI; there is no Electron, WPF, HTML-based chrome, Tor, background service or polling loop. A blank new tab allocates no web engine. Only the foreground tab has a live renderer; switching tabs unloads the old view and restores its last URL. This saves memory at the cost of reloading tabs and potentially losing in-page state, media playback and native back/forward history on a switch. Native input is independent of page JavaScript. Browser engine rendering and hardware acceleration are provided by WebView2.

The 150–200 MB goal is not an enforced ceiling: WebView2 is multiprocess and page complexity dominates memory. Use the supplied `measure-memory.ps1` to sample the shell and its child processes, including WebView2, after opening a blank tab and again on a lightweight page. Restart between measurements if other browser instances are running. Task Manager working sets can count shared pages more than once, so also record summed private memory. The measurement is a process-tree estimate, not exact attribution of every system WebView2 process.

This preview does not yet include a full downloads UI, extensions management, bookmarks, session restore or a persistent browsing-history UI. It is not designed for anonymity. Website traffic uses the system network directly, and sites can observe your ordinary network address. No custom proxy is configured. Do not use this preview for sensitive browsing until it has been tested and reviewed.

## Build locally

On Windows with Rust stable and the MSVC build tools installed:

```powershell
cargo test
cargo build --release
.\target\release\v0id-browser.exe
```
