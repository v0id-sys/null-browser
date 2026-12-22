# NULL
Private, personal surface-web browser. Windows x64 and iOS arm64.

This is a first implementation, **not an independently audited anonymity browser**.
No Tor, mandatory proxy, account, custom backend, advertising SDK or app analytics.
It makes no application-level HTTP requests other than explicitly requested browsing.
OS, engine and websites may still make network requests and retain logs.

## Download
Open **Actions → Build private browser → latest successful run → Artifacts** in this private repository.
- **NULL-Windows-x64**: extract the ZIP and launch NULL.exe. Windows 10/11 x64 and the Microsoft Edge WebView2 Evergreen Runtime are required. The EXE is unsigned; verify SHA256SUMS.txt before use. Keep any accompanying runtime files beside it.
- **NULL-iOS-unsigned**: extract NULL-unsigned.ipa. It must be signed with your own valid Apple provisioning profile/certificate, or a sideloading app you trust, before it will install on an iPhone. Do not upload signing keys, account credentials or provisioning profiles to this repo. The iOS app targets iOS 16+ and arm64, including iPhone 14 Pro Max.

- **NULL-iOS-resign-ready**: alternate package with a locally verified ad-hoc signature. It is prepared for re-signing tools that expect an existing Mach-O signature. It is still **not installable without a valid Apple signing identity and matching provisioning profile**. Prefer a locally controlled signer rather than sending the private binary to a third-party signing service.

Artifacts expire after 30 days; rerun the manually dispatchable build to regenerate them. No public releases or package hosting are configured.

## Use
- Enter a hostname or HTTPS URL and press Go. An explicit HTTP URL is upgraded to HTTPS. Enter `? search terms` to intentionally search DuckDuckGo. A fresh session opens no external homepage.
- JavaScript is disabled at startup. Turning it on starts a new isolated browser session; some standard websites require it. Enabling it increases fingerprinting and tracking exposure.
- New session discards the existing browser view and attempts to clear local session files. Downloads, popups and external navigation schemes are blocked.
- The interface is intentionally simple: one main page, back, forward, reload and session reset.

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
- `core/`: DNS-independent URI parsing, exact/suffix host blocklist, common tracking query removal, explicit search URL generation, WebKit rule generation, tests. No telemetry, filesystem, network client or identifiers in the Rust code.
- `windows/`: .NET WPF native UI, WebView2 (Chromium) engine in InPrivate controller mode, strict engine tracking prevention and Rust navigation/resource checks.
- `ios/`: UIKit native UI, WKWebView nonpersistent data store, Rust-generated WebKit content rules, denied camera/microphone and motion permissions, background preview cover.

See [PRIVACY.md](PRIVACY.md) before relying on it. The custom code is for your private use; Microsoft, Apple and third-party library licenses still apply. No public license is granted.
