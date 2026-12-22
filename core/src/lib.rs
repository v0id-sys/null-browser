//! Shared NULL privacy policy. No network, storage, logging or device access.
mod tor;
use std::ffi::{c_char, CStr, CString};
use url::Url;
use zeroize::Zeroize;

const TRACKERS: &[&str] = &[
    "doubleclick.net", "googlesyndication.com", "google-analytics.com",
    "analytics.google.com", "googletagmanager.com", "adservice.google.com",
    "facebook.net", "connect.facebook.net", "pixel.facebook.com",
    "scorecardresearch.com", "quantserve.com", "hotjar.com", "hotjar.io",
    "segment.io", "segment.com", "amplitude.com", "mixpanel.com",
    "adnxs.com", "taboola.com", "outbrain.com", "criteo.com",
    "criteo.net", "adsrvr.org", "demdex.net", "everesttech.net",
    "ads.linkedin.com", "bat.bing.com", "clarity.ms", "snap.licdn.com",
    "ads-twitter.com", "analytics.twitter.com", "tiktok-pixel.com",
    "branch.io", "app-measurement.com", "stats.g.doubleclick.net",
];

fn tracker(host: &str) -> bool {
    let host = host.trim_end_matches('.').to_ascii_lowercase();
    TRACKERS.iter().any(|d| host == *d ||
        host.strip_suffix(*d).is_some_and(|prefix| prefix.ends_with('.')))
}

fn tracking_parameter(key: &str) -> bool {
    let key = key.to_ascii_lowercase();
    key.starts_with("utm_") || matches!(key.as_str(),
      "fbclid" | "gclid" | "dclid" | "msclkid" | "ttclid" | "twclid" |
      "igshid" | "mc_cid" | "mc_eid" | "_ga" | "_gl" | "yclid" | "gbraid" | "wbraid")
}

pub fn allowed(input: &str) -> bool {
    if input == "about:blank" { return true; }
    Url::parse(input).ok().is_some_and(|url|
        url.scheme() == "https" && url.username().is_empty() &&
        url.password().is_none() && url.host_str().is_some_and(|h| !tracker(h)))
}

/// Normalize an explicitly entered address. Search uses explicit '? query' syntax.
/// Do not rewrite arbitrary in-page links or signed queries during navigation.
pub fn prepare(input: &str) -> Option<String> {
    let input = input.trim();
    if input.is_empty() || input.len() > 16384 || input.chars().any(char::is_control) {
        return None;
    }
    if let Some(query) = input.strip_prefix("? ") {
        let query = query.trim();
        if query.is_empty() { return None; }
        let mut url = Url::parse("https://duckduckgo.com/").ok()?;
        url.query_pairs_mut().append_pair("q", query);
        return Some(url.into());
    }
    let explicit_scheme = input.contains("://");
    let mut url = if explicit_scheme {
        Url::parse(input).ok()?
    } else {
        // Reject ambiguous text and custom schemes; allow normal host:port.
        if input.chars().any(char::is_whitespace) || input.starts_with('/') ||
           input.starts_with('?') || input.starts_with('#') ||
           input.starts_with("javascript:") || input.starts_with("data:") ||
           input.starts_with("file:") || input.starts_with("about:") { return None; }
        Url::parse(&format!("https://{input}")).ok()?
    };
    if url.scheme() == "http" { url.set_scheme("https").ok()?; }
    if !allowed(url.as_str()) { return None; }
    let pairs: Vec<(String,String)> = url.query_pairs().into_owned().collect();
    if pairs.iter().any(|(k,_)| tracking_parameter(k)) {
        url.set_query(None);
        let kept: Vec<_> = pairs.iter().filter(|(k,_)| !tracking_parameter(k)).collect();
        if !kept.is_empty() {
            url.query_pairs_mut().extend_pairs(kept.into_iter().map(|(k,v)| (k,v)));
        }
    }
    Some(url.into())
}

/// WebKit compiles these rules before the web view is made available.
/// JSON is assembled only from compile-time, ascii domain constants.
pub fn ios_rules() -> String {
    let mut rules = vec![
      r#"{"trigger":{"url-filter":"^http://"},"action":{"type":"block"}}"#.to_string(),
      r#"{"trigger":{"url-filter":".*","load-type":["third-party"]},"action":{"type":"block-cookies"}}"#.to_string(),
    ];
    for domain in TRACKERS {
        let escaped = domain.replace('.', r"\\.");
        // An HTTP URL has a slash after the host; explicit ports use a colon.
        rules.push(format!(r#"{{"trigger":{{"url-filter":"^https://([^/:]+\\.)?{escaped}[:/]"}},"action":{{"type":"block"}}}}"#));
    }
    format!("[{}]", rules.join(","))
}

fn result(s: Option<String>) -> *mut c_char {
    s.and_then(|s| CString::new(s).ok()).map_or(std::ptr::null_mut(), CString::into_raw)
}

/// # Safety
/// Input must be null or a valid NUL-terminated UTF-8 C string for this call.
#[no_mangle]
pub unsafe extern "C" fn null_prepare(input: *const c_char) -> *mut c_char {
    if input.is_null() { return std::ptr::null_mut(); }
    result(CStr::from_ptr(input).to_str().ok().and_then(prepare))
}

/// # Safety
/// Input must be null or a valid NUL-terminated UTF-8 C string for this call.
#[no_mangle]
pub unsafe extern "C" fn null_allowed(input: *const c_char) -> u8 {
    if input.is_null() { return 0; }
    CStr::from_ptr(input).to_str().ok().is_some_and(allowed) as u8
}

#[no_mangle]
pub extern "C" fn null_ios_rules() -> *mut c_char { result(Some(ios_rules())) }

/// # Safety
/// Pointer must be null or returned by this library, and freed exactly once.
#[no_mangle]
pub unsafe extern "C" fn null_free(ptr: *mut c_char) {
    if !ptr.is_null() {
        // Recover ownership before clearing the NUL-terminated allocation.
        let mut bytes = CString::from_raw(ptr).into_bytes_with_nul();
        bytes.zeroize();
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test] fn upgrade_and_clean() {
        assert_eq!(prepare("http://example.org/?utm_source=a&keep=42&fbclid=x#test").unwrap(),
            "https://example.org/?keep=42#test");
        assert_eq!(prepare("example.org").unwrap(),"https://example.org/");
        assert_eq!(prepare("https://example.org/?signed=%2F").unwrap(),"https://example.org/?signed=%2F");
    }
    #[test] fn reject_unsafe_and_trackers() {
        for s in ["http://example.org/", "file:///etc/passwd", "javascript:alert(1)",
                  "https://google-analytics.com/", "https://x.doubleclick.net/",
                  "https://doubleclick.net./", "https://user:password@example.org/"] {
            assert!(!allowed(s), "{s}");
        }
        assert!(allowed("https://doubleclick.net.example.org/"));
        assert!(allowed("https://notdoubleclick.net/"));
        assert!(prepare("data:text/html,foo").is_none());
        assert!(prepare("ordinary search terms").is_none());
    }
    #[test] fn explicit_search_only() {
        assert_eq!(prepare("? test & privacy").unwrap(),
            "https://duckduckgo.com/?q=test+%26+privacy");
    }
    #[test] fn suffix_and_case() {
        assert!(tracker("Sub.DoubleClick.NET."));
        assert!(!tracker("doubleclick.net.evil.org"));
    }
    #[test] fn local_rules() {
        let rules = ios_rules();
        assert!(rules.contains("block-cookies"));
        assert!(rules.contains(r"doubleclick\\.net"));
        assert!(rules.contains("^http://"));
    }
}

// Tab metadata and the address/search policy are shared by both native shells.
// No page DOMs, disk history, thumbnail images, or unbounded caches in Rust.
const MAX_TABS: usize = 24;
struct Tab { id: u32, url: String, title: String }
impl Tab {
    fn wipe(&mut self) {
        self.url.zeroize();
        self.title.zeroize();
    }
}
impl Drop for Tab {
    fn drop(&mut self) { self.wipe(); }
}
pub struct NullTabs { tabs: Vec<Tab>, active: u32, next: u32 }
impl NullTabs {
    fn new() -> Self {
        let mut deck = Self { tabs: vec![], active: 0, next: 1 };
        deck.add(); deck
    }
    fn add(&mut self) -> u32 {
        if self.tabs.len() >= MAX_TABS { return 0; }
        let id = self.next;
        if self.next == u32::MAX { return 0; }
        self.next += 1;
        self.tabs.push(Tab { id, url: String::new(), title: String::from("New tab") });
        self.active = id; id
    }
    fn select(&mut self, id: u32) -> bool {
        if !self.tabs.iter().any(|t| t.id == id) { return false; }
        self.active = id; true
    }
    fn close(&mut self, id: u32) -> u32 {
        let Some(pos) = self.tabs.iter().position(|t| t.id == id) else { return self.active; };
        self.tabs.remove(pos);
        if self.tabs.is_empty() { return self.add(); }
        if self.active == id { self.active = self.tabs[pos.min(self.tabs.len()-1)].id; }
        self.active
    }
    fn set(&mut self, id: u32, url: &str, title: &str) -> bool {
        if url.len() > 16384 || url.chars().any(char::is_control) ||
            (!url.is_empty() && !allowed(url)) { return false; }
        let Some(tab) = self.tabs.iter_mut().find(|t| t.id == id) else { return false; };
        tab.wipe();
        tab.url = url.to_owned();
        let title: String = title.chars().filter(|c| !c.is_control()).take(160).collect();
        tab.title = if title.trim().is_empty() { "New tab".into() } else { title };
        true
    }
}

/// Browser omnibox: search ordinary words only when the user submits.
/// Malformed or non-web schemes must never silently become a search.
pub fn omnibox(raw: &str) -> Option<String> {
    let input = raw.trim();
    if input.is_empty() || input.len() > 16384 || input.chars().any(char::is_control) { return None; }
    if input.starts_with("? ") { return prepare(input); }
    if input.starts_with('/') || input.starts_with('#') || input.starts_with('?') { return None; }
    if input.contains("://") || input.contains(':') { return prepare(input); }
    let host = input.split(['/', '?', '#']).next()?;
    if input.chars().any(char::is_whitespace) || (!host.contains('.') && host != "localhost") {
        return prepare(&format!("? {input}"));
    }
    prepare(input)
}

#[no_mangle]
pub unsafe extern "C" fn null_omnibox(input: *const c_char) -> *mut c_char {
    if input.is_null() { return std::ptr::null_mut(); }
    result(CStr::from_ptr(input).to_str().ok().and_then(omnibox))
}

#[no_mangle]
pub extern "C" fn null_tabs_new() -> *mut NullTabs { Box::into_raw(Box::new(NullTabs::new())) }
#[no_mangle]
pub unsafe extern "C" fn null_tabs_free(deck: *mut NullTabs) {
    if !deck.is_null() { drop(Box::from_raw(deck)); }
}
#[no_mangle]
pub unsafe extern "C" fn null_tabs_active(deck: *const NullTabs) -> u32 {
    deck.as_ref().map_or(0, |d| d.active)
}
#[no_mangle]
pub unsafe extern "C" fn null_tabs_count(deck: *const NullTabs) -> u32 {
    deck.as_ref().map_or(0, |d| d.tabs.len() as u32)
}
#[no_mangle]
pub unsafe extern "C" fn null_tabs_id(deck: *const NullTabs, index: u32) -> u32 {
    deck.as_ref().and_then(|d| d.tabs.get(index as usize)).map_or(0, |t| t.id)
}
#[no_mangle]
pub unsafe extern "C" fn null_tabs_add(deck: *mut NullTabs) -> u32 {
    deck.as_mut().map_or(0, NullTabs::add)
}
#[no_mangle]
pub unsafe extern "C" fn null_tabs_select(deck: *mut NullTabs, id: u32) -> u8 {
    deck.as_mut().is_some_and(|d| d.select(id)) as u8
}
#[no_mangle]
pub unsafe extern "C" fn null_tabs_close(deck: *mut NullTabs, id: u32) -> u32 {
    deck.as_mut().map_or(0, |d| d.close(id))
}
#[no_mangle]
pub unsafe extern "C" fn null_tabs_url(deck: *const NullTabs, id: u32) -> *mut c_char {
    result(deck.as_ref().and_then(|d| d.tabs.iter().find(|t| t.id == id)).map(|t| t.url.clone()))
}
#[no_mangle]
pub unsafe extern "C" fn null_tabs_title(deck: *const NullTabs, id: u32) -> *mut c_char {
    result(deck.as_ref().and_then(|d| d.tabs.iter().find(|t| t.id == id)).map(|t| t.title.clone()))
}
#[no_mangle]
pub unsafe extern "C" fn null_tabs_set(deck: *mut NullTabs, id: u32, url: *const c_char, title: *const c_char) -> u8 {
    if url.is_null() || title.is_null() { return 0; }
    let (Ok(url), Ok(title)) = (CStr::from_ptr(url).to_str(), CStr::from_ptr(title).to_str()) else { return 0; };
    deck.as_mut().is_some_and(|d| d.set(id, url, title)) as u8
}

#[cfg(test)]
mod browser_tests {
    use super::*;
    #[test] fn normal_omnibox() {
        assert_eq!(omnibox("privacy browser").unwrap(), "https://duckduckgo.com/?q=privacy+browser");
        assert_eq!(omnibox("weather").unwrap(), "https://duckduckgo.com/?q=weather");
        assert_eq!(omnibox("example.org").unwrap(), "https://example.org/");
        assert_eq!(omnibox("http://example.org/?utm_source=x&ok=1").unwrap(), "https://example.org/?ok=1");
        assert_eq!(omnibox("example.org:443/path").unwrap(), "https://example.org/path");
        assert!(omnibox("file:///tmp/secret").is_none());
        assert!(omnibox("javascript:alert(1)").is_none());
        assert!(omnibox("https://doubleclick.net/").is_none());
    }
    #[test] fn clear_owned_tab_buffers() {
        let mut deck = NullTabs::new();
        let id = deck.active;
        assert!(deck.set(id, "https://example.org/?s=private", "private title"));
        deck.tabs[0].wipe();
        assert!(deck.tabs[0].url.is_empty() && deck.tabs[0].title.is_empty());
        assert!(deck.set(id, "https://example.org/", "replacement"));
        assert_eq!(deck.tabs[0].title, "replacement");
        unsafe { null_free(null_tabs_url(&deck, id)); null_free(null_tabs_title(&deck, id)); }
    }
    #[test] fn bounded_tabs_and_close() {
        let mut d=NullTabs::new(); let first=d.active;
        let second=d.add(); assert_ne!(second,first);
        assert!(d.set(first,"https://example.org/","Example"));
        assert!(d.select(first)); assert_eq!(d.tabs[0].title,"Example");
        assert!(!d.set(first,"http://example.org/","bad"));
        assert_eq!(d.close(first),second); assert_eq!(d.tabs.len(),1);
        let replacement=d.close(second); assert_ne!(replacement,second);
        for _ in 1..MAX_TABS { assert_ne!(d.add(),0); }
        assert_eq!(d.add(),0); assert_eq!(d.tabs.len(),MAX_TABS);
        assert!(!d.select(0));
    }
}

/// Strict, TLS-protected proxy endpoint syntax. No credentials, paths, or
/// command-line metacharacters can enter an engine's proxy setting.
pub fn relay_endpoint(raw: &str) -> Option<String> {
    let input = raw.trim();
    if input.is_empty() || input.len() > 512 || input.chars().any(|c| c.is_whitespace() || c.is_control()) { return None; }
    let url = if input.contains("://") { Url::parse(input).ok()? } else { Url::parse(&format!("https://{input}")).ok()? };
    if url.scheme() != "https" || !url.username().is_empty() || url.password().is_some() ||
       url.path() != "/" || url.query().is_some() || url.fragment().is_some() ||
       url.port_or_known_default()? == 0 { return None; }
    let host = url.host_str()?;
    if host.is_empty() || !host.bytes().all(|c| c.is_ascii_alphanumeric() || matches!(c, b'.'|b'-'|b':'|b'['|b']')) { return None; }
    Some(format!("https://{}:{}", host, url.port_or_known_default()?))
}
#[no_mangle]
pub unsafe extern "C" fn null_relay_endpoint(input: *const c_char) -> *mut c_char {
    if input.is_null() { return std::ptr::null_mut(); }
    result(CStr::from_ptr(input).to_str().ok().and_then(relay_endpoint))
}

#[cfg(test)]
mod relay_tests {
    use super::*;
    #[test] fn relay_only_allows_https_connect_endpoint() {
        assert_eq!(relay_endpoint("relay.example.net:8443").unwrap(), "https://relay.example.net:8443");
        assert_eq!(relay_endpoint("https://relay.example.net").unwrap(), "https://relay.example.net:443");
        for input in ["http://relay.example.net:8080", "https://u:p@relay.example.net",
            "https://relay.example.net/path", "relay.example.net:0", "https://relay.example.net/?x=1",
            "relay.example.net:443 --no-proxy-server", "", "https://relay.example.net/#x"] {
            assert!(relay_endpoint(input).is_none(), "{input}");
        }
    }
}
