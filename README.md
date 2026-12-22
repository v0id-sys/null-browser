# NULL Browser 0.3.3 — embedded Tor preview

NULL is a small personal browser built around a Rust policy and Tor client, with a UIKit/WebKit interface on iPhone and WPF/WebView2 on Windows. It opens ordinary HTTPS websites over Tor. No external VPN app, hosted relay, Tor Browser installation, or account is required for this build.

## Start

1. Install the IPA using a signing identity and profile valid for your iPhone, or extract the Windows package and launch NULL.exe.
2. Select **Connect to Tor**. The first connection fetches Tor directory information and establishes circuits. Allow several minutes, particularly on a cellular connection.
3. Enter a website or search. Visit https://check.torproject.org/ to check the browser's actual exit IP yourself. If Tor fails, the browsing route remains locked. There is no WARP or direct fallback.
4. On iPhone, leaving NULL clears its tabs, cookies and temporary website session and stops the embedded Tor client. Reconnect when you return.

## Route and performance

Arti, the Tor Project's Rust client library, builds standard Tor circuits. A loopback-only SOCKS5 listener forwards domain-name HTTPS TCP streams to Arti. WebKit has explicit SOCKS settings with failover disabled. WebView2 uses a SOCKS proxy with loopback bypass removed, DNS resolver restrictions and QUIC disabled. The proxy does not resolve destination hostnames locally. Both builds reject IP literals and non-HTTPS ports at the local gateway.

The browser avoids unnecessary IP checks on every page. It keeps Tor directory and guard state between sessions to reduce bootstrap overhead and maintain normal Tor guard security. No reduced-hop circuits or fixed exits. JavaScript is disabled, known tracking domains are blocked, common tracking parameters are removed from manually entered URLs, only two native page views are retained, and popups, media permissions and downloads are disabled. Some sites will not work, and Tor will still be slower than a direct connection. There is no guarantee that OS-level networking cannot bypass the browser route.

See [PRIVACY.md](PRIVACY.md) for exactly what is stored and the limits. This is a custom browser using Tor, not the official Tor Browser, and lacks its comprehensive anti-fingerprinting and first-party isolation protections.

## Builds

GitHub Actions compiles the Rust policy and embedded Tor client, runs offline protocol tests, builds Windows x64 and unsigned arm64 iOS device packages, then publishes the iOS IPA and SHA-256 checksums. The alternate re-sign-ready IPA still needs valid signing for your device. Windows builds are available as the NULL-Windows-x64 workflow artifact. V0ID.ONLINE discovers public IPA releases automatically.

No signing credentials, device identifiers, user browsing data, or private relay credentials are included in CI. Physical-device testing, including actual Tor bootstrap, packet capture and disconnected-proxy behavior, remains necessary before using this preview for sensitive browsing.

See [Tor Project](https://www.torproject.org/) and [Arti](https://arti.torproject.org/) for details on the network and its Rust implementation.
