# NULL

## iPhone 0.2.2 • connection options

Start locked. Choose an HTTPS CONNECT proxy or explicitly enable the optional Cloudflare WARP session. On the iPhone, first install the official 1.1.1.1 app, allow its VPN profile, and connect in full WARP mode. Then choose **Choose connection → Use Cloudflare WARP → Check WARP**. There is no embedded proxy password, VPN account, or hosting account.

The WARP option depends on the phone VPN. It calls Cloudflare's HTTPS trace endpoint on activation and before main-frame navigations, including redirects, without sending the destination URL. A failed check, a detected network change or leaving the app clears the WARP session. The trace result is a point-in-time signal. It cannot enforce a network kill switch, verify every WebKit subresource, or guarantee that a connection drop never reveals the mobile IP. Cloudflare sees the source IP. Use the explicit HTTPS proxy mode if you require WebKit's no-fallback proxy configuration. Windows retains the HTTPS proxy requirement.

Private, personal surface-web browser. Windows x64 and iOS arm64.

This is a private browser preview, **not an independently audited anonymity browser**.
No Tor, account, custom backend, advertising SDK or app analytics. Windows requires an HTTPS CONNECT proxy. iOS also offers the WARP session described above. No proxy server or credentials are supplied.
WARP checks contact Cloudflare only when that mode is selected.
OS, engine and websites may still make network requests and retain logs.

## Download
Open **Actions → Build private browser → latest successful run → Artifacts** in this private repository.
- **NULL-Windows-x64**: extract the ZIP and launch NULL.exe. Windows 10/11 x64 and the Microsoft Edge WebView2 Evergreen Runtime are required. The EXE is unsigned; verify SHA256SUMS.txt before use. Keep any accompanying runtime files beside it.
- **NULL-iOS-unsigned**: extract NULL-unsigned.ipa. It must be signed with your own valid Apple provisioning profile/certificate, or a sideloading app you trust, before it will install on an iPhone. Do not upload signing keys, account credentials or provisioning profiles to this repo. The iOS app targets iOS 17+ for relay support and arm64, including iPhone 14 Pro Max.

Artifacts expire after 30 days. Successful iOS builds on main now also publish the unsigned and resign-ready IPAs, with checksums, as private GitHub releases. V0ID.ONLINE discovers these builds automatically. No signing identities or relay credentials are published; the repository and its releases remain private.

## Use
- Enter a hostname, HTTPS URL or ordinary search terms in the omnibox and submit. Search requests go to DuckDuckGo only when submitted; no remote suggestions or automatic homepage. Explicit HTTP URLs upgrade to HTTPS.
- JavaScript is disabled in this strict relay-only build to reduce script-based IP exposure; some ordinary websites that rely on JavaScript may not work. Configure a trusted HTTPS CONNECT relay from the start page. Relay settings are held in memory only. iOS supports optional proxy credentials; Windows does not store or automatically supply proxy credentials.
- New session discards the existing browser view and attempts to clear local session files. Downloads, popups and external navigation schemes are blocked.
- Native black/crimson browser chrome, back/forward/reload, start page, tab management and privacy menu. Up to 24 in-memory tab records live in Rust; at most two page views stay loaded. Older tabs reload their last URL (not their back history, form state or scroll position). iOS also evicts inactive views on memory warnings. No tab previews or screenshots are stored. Windows shortcuts: Ctrl+T, Ctrl+W, Ctrl+L, Ctrl+R.

## Local developer builds
The shared Rust library is built for each native platform and called through a minimal C ABI.

Windows x64, with Rust stable MSVC target, Visual Studio C++ build tools, .NET 8 SDK, and WebView2 runtime:
```powershell
rustup target add x86_64-pc-windows-msvc
cargo test --manifest-path core/Cargo.toml
cargo rustc --manifest-path core/Cargo.toml --lib --release --target x86_64-pc-windows-msvc --crate-type cdylib
dotnet publish windows/NullBrowser.csproj -c Release -r win-x64 --self-contained true -o dist/windows
```

macOS with Xcode, Rust stable and XcodeGen:
```sh
rustup target add aarch64-apple-ios
cargo test --manifest-path core/Cargo.toml
cargo rustc --manifest-path core/Cargo.toml --lib --release --target aarch64-apple-ios --crate-type staticlib
brew install xcodegen
(cd ios && xcodegen generate)
xcodebuild -project ios/NULL.xcodeproj -scheme NULL -configuration Release -sdk iphoneos -destination 'generic/platform=iOS' -derivedDataPath dist/DerivedData CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO build
mkdir -p dist/ios/Payload
cp -R dist/DerivedData/Build/Products/Release-iphoneos/NULL.app dist/ios/Payload/
(cd dist/ios && zip -qr NULL-unsigned.ipa Payload)
```

## Architecture
- `core/`: Rust omnibox, bounded tab management, DNS-independent URI parsing, exact/suffix host blocklist, common tracking query removal, WebKit rule generation, tests. No telemetry, filesystem, network client or identifiers in the Rust code.
- `windows/`: .NET WPF native UI, WebView2 (Chromium) engine in InPrivate controller mode, strict engine tracking prevention and Rust navigation/resource checks.
- `ios/`: UIKit native UI, WKWebView nonpersistent data store, Rust-generated WebKit content rules, denied camera/microphone and motion permissions, background preview cover.

Memory is bounded by view count, not a promised RAM target: WebKit and Chromium still allocate memory for page rendering, and this has not been benchmarked on a device. See [PRIVACY.md](PRIVACY.md) before relying on it. The custom code is for your private use; Microsoft, Apple and third-party library licenses still apply. No public license is granted.
