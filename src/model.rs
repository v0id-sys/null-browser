use url::Url;

pub const MAX_TABS: usize = 8;
pub const SEARCH: &str = "https://duckduckgo.com/";

pub fn web_url(value: &str) -> bool {
    Url::parse(value).is_ok_and(|u| {
        matches!(u.scheme(), "http" | "https") && u.host().is_some()
    })
}

pub fn resolve(input: &str) -> Option<String> {
    let input = input.trim();
    if input.is_empty() {
        return None;
    }
    if web_url(input) {
        return Url::parse(input).ok().map(|u| u.to_string());
    }
    if !input.contains(char::is_whitespace) {
        // Treat hostnames, IPs, and localhost with optional ports as addresses.
        let host = input.split('/').next().unwrap_or("");
        if host.contains('.') || host.starts_with("localhost") || host.starts_with('[') {
            if !input.contains("://") && !input.starts_with("javascript:") {
                let candidate = format!("https://{input}");
                if web_url(&candidate) {
                    return Some(candidate);
                }
            }
        }
    }
    let mut search = Url::parse(SEARCH).ok()?;
    search.query_pairs_mut().append_pair("q", input);
    Some(search.to_string())
}

#[derive(Debug)]
pub struct Tab {
    pub id: u64,
    pub url: String,
    pub title: String,
}

pub struct Tabs {
    pub items: Vec<Tab>,
    pub active: usize,
    next: u64,
}

impl Tabs {
    pub fn new() -> Self {
        Self { items: vec![Tab { id: 1, url: String::new(), title: "New tab".into() }], active: 0, next: 2 }
    }
    pub fn current(&self) -> &Tab { &self.items[self.active] }
    pub fn current_mut(&mut self) -> &mut Tab { &mut self.items[self.active] }
    pub fn add(&mut self) -> bool {
        if self.items.len() == MAX_TABS { return false; }
        let id = self.next;
        self.next += 1;
        self.items.push(Tab { id, url: String::new(), title: "New tab".into() });
        self.active = self.items.len() - 1;
        true
    }
    pub fn close(&mut self, index: usize) {
        if index >= self.items.len() { return; }
        self.items.remove(index);
        if self.items.is_empty() { self.add(); return; }
        if index < self.active || self.active == self.items.len() { self.active -= 1; }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test] fn urls() {
        assert_eq!(resolve("example.org").unwrap(), "https://example.org");
        assert_eq!(resolve("http://localhost:8080").unwrap(), "http://localhost:8080/");
        assert!(resolve("rust web browser").unwrap().contains("q=rust+web+browser"));
        assert!(resolve("javascript:alert(1)").unwrap().starts_with(SEARCH));
        assert!(!web_url("file:///secret.txt"));
        assert!(resolve(" ").is_none());
    }
    #[test] fn tabs() {
        let mut t = Tabs::new();
        for _ in 1..MAX_TABS { assert!(t.add()); }
        assert!(!t.add());
        t.close(0);
        assert_eq!(t.active, MAX_TABS - 2);
        while t.items.len() > 1 { t.close(0); }
        let id = t.current().id;
        t.close(0);
        assert_eq!(t.items.len(), 1);
        assert_ne!(t.current().id, id);
    }
}
