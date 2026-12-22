//! Shared NULL privacy policy. No network, storage, logging or device access.
use std::ffi::{c_char, CStr, CString};
use url::Url;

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
    if !ptr.is_null() { drop(CString::from_raw(ptr)); }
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
