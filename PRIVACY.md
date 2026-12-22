## iPhone 0.2.2 update

The original HTTPS proxy mode below still uses WebKit with direct failover disabled. The optional iPhone WARP mode depends on the system VPN and contacts Cloudflare before activation and main-frame navigations. It clears the session on a detected path change, failed check or loss of app focus. VPN drops and split routing can expose the IP between checks. This mode is opt-in, has no in-app kill switch and cannot promise anonymity.

# Privacy boundaries and verification checklist

## Intended controls in v0.2.1
| Control | Windows | iOS |
|---|---|---|
| Separate, temporary sessions | InPrivate, unique temp runtime profile, best-effort deletion | WKWebsiteDataStore.nonPersistent |
| HTTP/unsafe top-level URLs | Rust policy | Rust policy plus iOS ATS |
| Resource filtering | WebResourceRequested checks, strict tracking prevention | WKContentRuleList blocking known destination hosts, HTTP, and third-party cookies |
| Known tracker domains | Small local Rust blocklist | Same local blocklist compiled into WebKit rules |
| Tracking query parameters | Removed from explicitly typed URL | Removed from explicitly typed URL |
| JavaScript | Disabled in relay-only mode | Disabled in relay-only mode |
| Permissions | WebView2 permission requests denied | Camera/microphone and motion explicitly denied; no location permission declaration |
| Downloads and popups | Blocked | Blocked through delegates, no download handler |
| App analytics | None added | None added |
| Privacy signals | DNT and GPC attempted on filtered resource requests | DNT and GPC on explicitly entered navigation request |
| App switcher | Not masked | Best-effort view cover before backgrounding |

## What is NOT promised
- Direct internet access exposes your public IP. This release locks normal browsing until a trusted HTTPS CONNECT relay is configured. iOS uses WebKit proxy configurations with failover disabled; Windows configures an explicit HTTPS proxy with no explicit direct fallback. The relay sees the client IP. The OS and engine can still make connections outside these application controls; proxy behavior and leaks have not been independently measured. No guarantee of anonymity or zero leakage is made.
- WebView2 is a Microsoft runtime that collects required diagnostic data, independently of this app. The runtime/OS may update or communicate outside the app's request callbacks. WebKit, iOS and signing services can also produce system-level records. See https://learn.microsoft.com/en-us/microsoft-edge/webview2/concepts/data-privacy.
- HTTP filters and Rust request checks are not a network sandbox. Some engine/protocol traffic may bypass application callbacks. DNT/GPC are voluntary signals and headers may not be set on every request.
- A small denylist cannot cover every tracker, first-party tracking, CNAME cloaking or tracking by authenticated accounts.
- Temporary sessions are not a forensic deletion guarantee. Crashes, OS logs, caches, paging, backups and engine writing can leave traces. Windows best-effort deletion can fail if files remain locked. Data is not isolated per site or tab within one session. The Rust deck stores up to 24 titles/URLs in RAM only. Native pages are capped at two live views; older tabs reload their last URL when selected. Browser memory use is page- and engine-dependent.
- Enabling JavaScript allows browser fingerprinting, including WebRTC, canvas, WebGL, hardware and time-zone characteristics. Disabling it reduces script-based profiling, but does not standardize network, rendering or HTTP fingerprints. Device identity cannot be guaranteed hidden. No anti-fingerprinting spoofing, Face ID lock or secure erase is claimed.
- Strict mode blocks or breaks legitimate widgets, logins and websites. TLS validation remains enabled; do not bypass certificate errors.
- There is no background app-originated telemetry or search suggestion service. This does not guarantee zero system/engine background traffic.
- No claim of reproducible builds, total dependency auditing, or independent security review. Toolchain and transitive dependencies may change until lockfiles and toolchain versions are pinned and reviewed.
- GitHub is a hosted service: private visibility restricts ordinary public access, not access by authorized GitHub integrations or the hosting provider.

## Before trusting either build
1. Run the Rust policy unit tests and verify CI succeeds. Confirm SHA-256 file hashes.
2. Launch the Windows EXE on a clean Windows host and signed IPA on a test iPhone. Verify no auto-homepage, no unsolicited browser navigation, and settings persist only as designed.
3. Capture device traffic on an authorized test network in idle, browsing, redirect, iframe, media and JavaScript-on scenarios. Inspect DNS, HTTP, WebRTC and other traffic; verify tracker and HTTPS rules, and document OS/engine traffic separately.
4. Test known tracker URLs and subdomains, query removal, external schemes, popups, downloads, permissions, authentication and normal site compatibility.
5. Test app-switcher masking, restart, crash recovery and session reset; inspect runtime temp files/cookies and saved credentials.
6. Test fingerprint visibility with BrowserLeaks and Cover Your Tracks using an isolated test session, remembering those sites receive your IP. Verify all claimed protections before using sensitive sites.

The first CI build compiles and packages the apps; it does not run these device/network tests. This app is a work in progress.
