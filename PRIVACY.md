# NULL privacy and threat model (0.3.3)

NULL is a personal Tor-routed browser preview. It is designed to avoid retaining a browsing-history database and to require Tor for normal website connections. It cannot make an iPhone, Windows PC or user completely unidentifiable.

## Website data

- The iPhone browser uses a nonpersistent WebKit data store and in-memory Rust tab metadata. No history database, bookmarks, form history, app analytics, advertising SDK, account sync, cloud store or app-specific web browsing logs are implemented.
- Switching away from NULL covers its app-switcher preview, destroys tab views and the website data store, clears the address field and stops Tor. This releases active website data; it does not prove physical memory erasure from every OS process.
- iPhone uses no iCloud or network-extension entitlement. The Tor state directory is excluded from backup by the app and marked with Complete Data Protection. The app refuses to start Tor if setting these attributes fails. No third-party keyboards are permitted inside NULL. Autofill/dictation, OS diagnostics, crash logs and screenshots are controlled by the OS and may still reveal information.
- The Windows browser uses InPrivate WebView2 profiles in temporary directories, with autosave/autofill disabled and best-effort cleanup after closing. Crashes, other processes, the operating system and storage recovery may leave traces.
- WebKit's fraudulent-website warning is disabled to avoid reputation service lookups initiated by the WebView. This removes that phishing protection; always verify the address and do not enter sensitive credentials into unfamiliar sites. Normal HTTPS certificate checks remain enabled.

## Tor state

The embedded Arti client saves its directory cache, guard selection and other network state in an app-private directory, separate from the browser session. This is required for efficient reconnects and normal guard security. It is not a list of visited websites. Network connection records can still exist at the OS, carrier or Tor relay level. Do not repeatedly erase guard state as an anonymity tactic.

The SOCKS listener binds only 127.0.0.1 on a random OS-assigned port while Tor is running. It accepts SOCKS5 CONNECT for public domain names on TCP port 443, with a concurrency limit. It has no local protocol authentication because Chromium's SOCKS5 support is unauthenticated; another process on the same device might use the listener while it is open. It is never exposed to the internet. It opens destinations through Arti only. It never makes a direct TCP connection to a website or calls a local destination DNS resolver.

## Remaining visibility

- A website sees a Tor exit IP but can still recognize you from account logins, cookies within a session, fingerprinting and activity. Standard HTTPS protects content in transit, including against an exit relay, when certificates are valid.
- Your carrier and Tor's entry relay can observe network connection metadata. Traffic correlation is possible.
- Apple and Microsoft control their respective OS and browser engines. A privileged or compromised OS can potentially access active page contents, search terms, typed text and session credentials in memory, signing identifiers, diagnostics and network metadata. App signing does not by itself grant Apple routine access to every page you view, and NULL sends no app analytics to Apple. No absolute promise can be made against the OS.
- NULL does not implement all the official Tor Browser's protections, particularly platform fingerprint and third-party isolation. Claims of no IP leaks, guaranteed anonymity, or Apple having access to signing data alone would be misleading.
- No direct fallback is configured. The proxy failing should block web requests. Real-device network capture, including DNS and failed routes, is still required to validate the browser engines on each OS release.

## Verification and operational guidance

The SOCKS parser is tested offline for blocked hostnames, commands and ports. The Tor client bootstraps before the listener is exposed and opens a test TLS-port stream through Tor; this does not establish that every OS request is routed. Visit https://check.torproject.org/ inside NULL to verify the actual exit route when connected. Avoid using this preview for sensitive activity until end-to-end transport and storage testing on the target device are complete. For stronger established desktop browser anonymity use the official Tor Browser.

## iPhone session cleanup in 0.3.2

The tab sheet uses numbered placeholders and does not retain website titles or URLs. On iOS the HTTP user agent identifies a Linux desktop running WebKit. This can trigger desktop layouts. It does not change JavaScript platform signals, touch support or the rendering engine, so the combination may itself be distinctive. It cannot prevent fingerprinting. Active page URLs remain necessary for navigation and restoring evicted tabs until the session ends.

On loss of focus, NULL covers the window including any sheet, dismisses the sheet, clears the address field and undo history, requests WebKit data removal, releases tab views, and stops the local worker. Rust overwrites owned URL and title buffers before replacement or drop and clears returned C string buffers when released. The OS, WebKit and intermediate copies can retain data. These changes do not establish forensic erasure. The Tor state and visibility limitations above still apply.
