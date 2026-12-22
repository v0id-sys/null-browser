import UIKit
import WebKit
import Network

@main
class AppDelegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        let window = UIWindow(frame: UIScreen.main.bounds)
        window.rootViewController = BrowserController()
        window.overrideUserInterfaceStyle = .dark
        self.window = window
        window.makeKeyAndVisible()
        return true
    }
}

private final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

private enum Palette {
    static let base = UIColor(red: 0.025, green: 0.028, blue: 0.036, alpha: 1)
    static let chrome = UIColor(red: 0.057, green: 0.06, blue: 0.072, alpha: 1)
    static let panel = UIColor(red: 0.105, green: 0.11, blue: 0.135, alpha: 1)
    static let accent = UIColor(red: 1, green: 0.25, blue: 0.32, alpha: 1)
    static let muted = UIColor(red: 0.64, green: 0.66, blue: 0.71, alpha: 1)
}

private enum Policy {
    static func take(_ p: UnsafeMutablePointer<CChar>?) -> String? {
        guard let p else { return nil }
        defer { null_free(p) }
        return String(cString: p)
    }
    static func prepare(_ text: String) -> URL? {
        guard let value = text.withCString({ take(null_omnibox($0)) }) else { return nil }
        return URL(string: value)
    }
    static func allowed(_ url: URL?) -> Bool {
        guard let url else { return false }
        return url.absoluteString.withCString { null_allowed($0) == 1 }
    }
    static func rules() -> String? { take(null_ios_rules()) }
    static func relay(_ text: String) -> URL? {
        guard let value = text.withCString({ take(null_relay_endpoint($0)) }) else { return nil }
        return URL(string: value)
    }
}

private struct TabRow {
    let id: UInt32
    let title: String
    let url: String
    let selected: Bool
}

private final class TabsController: UITableViewController {
    var rows: [TabRow] = []
    var onSelect: ((UInt32) -> Void)?
    var onClose: ((UInt32) -> [TabRow])?
    var onAdd: (() -> Void)?
    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Private tabs"
        tableView.backgroundColor = Palette.base
        tableView.separatorColor = Palette.panel
        tableView.rowHeight = 68
        navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .add, primaryAction: UIAction { [weak self] _ in self?.onAdd?() })
        navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) })
        navigationController?.navigationBar.tintColor = Palette.accent
    }
    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { rows.count }
    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let row = rows[indexPath.row]
        let cell = UITableViewCell(style: .subtitle, reuseIdentifier: nil)
        cell.backgroundColor = Palette.chrome
        cell.textLabel?.text = row.title
        cell.textLabel?.textColor = .white
        cell.detailTextLabel?.text = URL(string: row.url)?.host ?? "Start page"
        cell.detailTextLabel?.textColor = Palette.muted
        cell.imageView?.image = UIImage(systemName: row.url.isEmpty ? "square.grid.2x2" : "globe")
        cell.imageView?.tintColor = Palette.accent
        cell.accessoryType = row.selected ? .checkmark : .none
        cell.tintColor = Palette.accent
        return cell
    }
    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        onSelect?(rows[indexPath.row].id)
    }
    override func tableView(_ tableView: UITableView, trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath) -> UISwipeActionsConfiguration? {
        let id = rows[indexPath.row].id
        let close = UIContextualAction(style: .destructive, title: "Close") { [weak self] _, _, done in
            guard let self else { done(false); return }
            self.rows = self.onClose?(id) ?? self.rows
            self.tableView.reloadData()
            done(true)
        }
        return UISwipeActionsConfiguration(actions: [close])
    }
}

final class BrowserController: UIViewController, UITextFieldDelegate, WKNavigationDelegate, WKUIDelegate {
    // Rust owns the bounded metadata. Keep at most two native page views alive.
    private var deck = null_tabs_new()
    private var views: [UInt32: WKWebView] = [:]
    private var recentlyUsed: [UInt32] = []
    private var dataStore = WKWebsiteDataStore.nonPersistent()
    private var filter: WKContentRuleList?
    private var generation = UUID()
    private var ready = false
    private let scripts = false
    private var relay: URL?
    // WARP is opt-in and never a fallback for the HTTPS proxy.
    private var warp = false
    private var checkingWarp = false
    private var pathMonitor: NWPathMonitor?
    private let startInfo = UILabel()
    private var hasRoute: Bool { relay != nil || warp }
    private var warpEpoch = UUID()
    private var relayUser = ""
    private var relayPassword = ""
    private var active: UInt32 { null_tabs_active(deck) }
    private var browser: WKWebView? { views[active] }
    private var progressObservation: NSKeyValueObservation?

    private let address = UITextField()
    private let stage = UIView()
    private let startPage = UIView()
    private let status = UILabel()
    private let privacy = UILabel()
    private let progress = UIProgressView(progressViewStyle: .bar)
    private let cover = UIView()
    private var startButton: UIButton?
    private lazy var backButton = icon("chevron.left", "Back", #selector(back))
    private lazy var forwardButton = icon("chevron.right", "Forward", #selector(forward))
    private lazy var reloadButton = icon("arrow.clockwise", "Reload", #selector(reload))
    private lazy var tabsButton = icon("square.on.square", "Private tabs", #selector(showTabs))
    private lazy var settingsButton = icon("slider.horizontal.3", "Privacy settings", #selector(showSettings))

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Palette.base
        view.tintColor = Palette.accent
        let safe = view.safeAreaLayoutGuide
        let logo = UILabel()
        let word = NSMutableAttributedString(string: "NULL", attributes: [.font: UIFont.systemFont(ofSize: 20, weight: .black), .foregroundColor: UIColor.white])
        word.append(NSAttributedString(string: ".", attributes: [.font: UIFont.systemFont(ofSize: 20, weight: .black), .foregroundColor: Palette.accent]))
        logo.attributedText = word
        privacy.font = .systemFont(ofSize: 12, weight: .semibold)
        privacy.textColor = Palette.muted
        privacy.text = "Private browsing"
        let header = UIStackView(arrangedSubviews: [logo, UIView(), privacy, settingsButton])
        header.alignment = .center
        header.spacing = 10

        address.placeholder = "Search or enter website"
        address.accessibilityLabel = "Search or enter website address"
        address.textColor = .white
        address.font = .systemFont(ofSize: 15)
        address.autocapitalizationType = .none
        address.autocorrectionType = .no
        address.spellCheckingType = .no
        address.keyboardType = .webSearch
        address.returnKeyType = .go
        address.clearButtonMode = .whileEditing
        address.delegate = self
        address.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let shield = UIImageView(image: UIImage(systemName: "lock.shield.fill"))
        shield.tintColor = Palette.accent
        shield.contentMode = .scaleAspectFit
        shield.widthAnchor.constraint(equalToConstant: 21).isActive = true
        let addressBox = UIStackView(arrangedSubviews: [shield, address, reloadButton])
        addressBox.spacing = 10
        addressBox.alignment = .center
        addressBox.isLayoutMarginsRelativeArrangement = true
        addressBox.layoutMargins = UIEdgeInsets(top: 1, left: 14, bottom: 1, right: 5)
        addressBox.backgroundColor = Palette.panel
        addressBox.layer.cornerRadius = 15
        addressBox.heightAnchor.constraint(equalToConstant: 48).isActive = true
        let top = UIStackView(arrangedSubviews: [header, addressBox])
        top.axis = .vertical
        top.spacing = 7
        top.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(top)

        stage.backgroundColor = Palette.base
        stage.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stage)
        buildStartPage()
        progress.trackTintColor = Palette.chrome
        progress.progressTintColor = Palette.accent
        progress.translatesAutoresizingMaskIntoConstraints = false
        progress.isHidden = true
        view.addSubview(progress)

        let navigation = UIStackView(arrangedSubviews: [
            backButton, forwardButton, icon("house", "Start page", #selector(home)),
            icon("plus", "New tab", #selector(addTab)), tabsButton
        ])
        navigation.distribution = .fillEqually
        navigation.alignment = .center
        navigation.heightAnchor.constraint(equalToConstant: 46).isActive = true
        status.font = .systemFont(ofSize: 11, weight: .medium)
        status.textColor = Palette.muted
        status.textAlignment = .center
        status.numberOfLines = 2
        status.text = "Preparing private browsing…"
        let bottom = UIStackView(arrangedSubviews: [navigation, status])
        bottom.axis = .vertical
        bottom.spacing = 2
        bottom.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(bottom)

        NSLayoutConstraint.activate([
            top.topAnchor.constraint(equalTo: safe.topAnchor, constant: 5),
            top.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 12),
            top.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -12),
            progress.topAnchor.constraint(equalTo: top.bottomAnchor, constant: 6),
            progress.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            progress.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            progress.heightAnchor.constraint(equalToConstant: 2),
            stage.topAnchor.constraint(equalTo: progress.bottomAnchor),
            stage.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            stage.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            stage.bottomAnchor.constraint(equalTo: bottom.topAnchor, constant: -4),
            bottom.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 6),
            bottom.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -6),
            bottom.bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -3)
        ])
        cover.backgroundColor = Palette.base
        cover.frame = view.bounds
        cover.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        let coverLabel = UILabel(frame: cover.bounds)
        coverLabel.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        coverLabel.text = "NULL."
        coverLabel.font = .systemFont(ofSize: 40, weight: .black)
        coverLabel.textColor = Palette.accent
        coverLabel.textAlignment = .center
        cover.addSubview(coverLabel)
        cover.isHidden = true
        view.addSubview(cover)
        NotificationCenter.default.addObserver(self, selector: #selector(hidePreview), name: UIApplication.willResignActiveNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(showPreview), name: UIApplication.didBecomeActiveNotification, object: nil)
        resetSession()
    }

    deinit { pathMonitor?.cancel(); NotificationCenter.default.removeObserver(self); null_tabs_free(deck) }

    private func icon(_ symbol: String, _ label: String, _ action: Selector) -> UIButton {
        var config = UIButton.Configuration.plain()
        config.image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 20, weight: .medium))
        config.baseForegroundColor = .white
        config.contentInsets = NSDirectionalEdgeInsets(top: 9, leading: 9, bottom: 9, trailing: 9)
        let button = UIButton(configuration: config)
        button.accessibilityLabel = label
        button.addTarget(self, action: action, for: .touchUpInside)
        return button
    }
    private func buildStartPage() {
        startPage.translatesAutoresizingMaskIntoConstraints = false
        stage.addSubview(startPage)
        let mark = UILabel()
        mark.text = "NULL."
        mark.font = .systemFont(ofSize: 56, weight: .black)
        mark.textColor = Palette.accent
        mark.textAlignment = .center
        let heading = UILabel()
        heading.text = "New private tab"
        heading.font = .systemFont(ofSize: 22, weight: .semibold)
        heading.textColor = .white
        heading.textAlignment = .center
        let description = startInfo
        description.text = "A trusted HTTPS relay is required to browse.\nNULL does not use a direct connection."
        description.textColor = Palette.muted
        description.font = .systemFont(ofSize: 14)
        description.numberOfLines = 0
        description.textAlignment = .center
        var config = UIButton.Configuration.filled()
        config.title = "Configure relay"
        config.image = UIImage(systemName: "magnifyingglass")
        config.imagePadding = 10
        config.baseBackgroundColor = Palette.panel
        config.baseForegroundColor = .white
        config.cornerStyle = .large
        let search = UIButton(configuration: config, primaryAction: UIAction { [weak self] _ in self?.startAction() })
        startButton = search
        search.heightAnchor.constraint(equalToConstant: 49).isActive = true
        let card = UIStackView(arrangedSubviews: [mark, heading, description, search])
        card.axis = .vertical
        card.spacing = 14
        card.translatesAutoresizingMaskIntoConstraints = false
        startPage.addSubview(card)
        NSLayoutConstraint.activate([
            startPage.topAnchor.constraint(equalTo: stage.topAnchor), startPage.bottomAnchor.constraint(equalTo: stage.bottomAnchor),
            startPage.leadingAnchor.constraint(equalTo: stage.leadingAnchor), startPage.trailingAnchor.constraint(equalTo: stage.trailingAnchor),
            card.centerYAnchor.constraint(equalTo: startPage.centerYAnchor, constant: -10),
            card.centerXAnchor.constraint(equalTo: startPage.centerXAnchor),
            card.widthAnchor.constraint(lessThanOrEqualToConstant: 350),
            card.leadingAnchor.constraint(greaterThanOrEqualTo: startPage.leadingAnchor, constant: 28),
            card.trailingAnchor.constraint(lessThanOrEqualTo: startPage.trailingAnchor, constant: -28),
            card.topAnchor.constraint(greaterThanOrEqualTo: startPage.topAnchor, constant: 8),
            card.bottomAnchor.constraint(lessThanOrEqualTo: startPage.bottomAnchor, constant: -8)
        ])
    }
    @objc private func hidePreview() {
        view.bringSubviewToFront(cover)
        cover.isHidden = false
        if warp || checkingWarp { lockWarp("Session locked. Check WARP again to browse.") }
    }
    @objc private func showPreview() { cover.isHidden = true }

    private func tabURL(_ id: UInt32) -> String { Policy.take(null_tabs_url(deck, id)) ?? "" }
    private func tabTitle(_ id: UInt32) -> String { Policy.take(null_tabs_title(deck, id)) ?? "New tab" }
    private func updateTab(_ id: UInt32, url: String, title: String) {
        _ = url.withCString { u in title.withCString { t in null_tabs_set(deck, id, u, t) } }
    }
    private func rows() -> [TabRow] {
        (0..<null_tabs_count(deck)).map { index in
            let id = null_tabs_id(deck, index)
            return TabRow(id: id, title: tabTitle(id), url: tabURL(id), selected: id == active)
        }
    }
    private func id(for web: WKWebView) -> UInt32? { views.first(where: { $0.value === web })?.key }
    private func touch(_ id: UInt32) {
        recentlyUsed.removeAll { $0 == id }
        recentlyUsed.append(id)
    }
    private func evict(_ id: UInt32) {
        if let web = views.removeValue(forKey: id) {
            web.stopLoading()
            web.navigationDelegate = nil
            web.uiDelegate = nil
            web.removeFromSuperview()
        }
        recentlyUsed.removeAll { $0 == id }
    }
    override func didReceiveMemoryWarning() {
        super.didReceiveMemoryWarning()
        for id in Array(views.keys) where id != active { evict(id) }
    }
    private func resetSession() {
        generation = UUID()
        let current = generation
        ready = false
        filter = nil
        progressObservation = nil
        for id in Array(views.keys) { evict(id) }
        null_tabs_free(deck)
        deck = null_tabs_new()
        dataStore = .nonPersistent()
        refreshChrome()
        address.isEnabled = false
        address.text = ""
        startPage.isHidden = false
        status.text = "Preparing privacy filters…"
        guard hasRoute else {
            status.text = "Relay required · browsing locked"
            refreshChrome()
            return
        }
        if let relay {
        guard #available(iOS 17.0, *), let host = relay.host,
              let port = NWEndpoint.Port(rawValue: UInt16(relay.port ?? 443)) else {
            status.text = "Secure proxy unavailable on this device; browsing locked."
            return
        }
        let endpoint = NWEndpoint.hostPort(host: NWEndpoint.Host(host), port: port)
        var proxy = ProxyConfiguration(httpCONNECTProxy: endpoint, tlsOptions: NWProtocolTLS.Options())
        proxy.allowFailover = false
        if !relayUser.isEmpty { proxy.applyCredential(username: relayUser, password: relayPassword) }
        dataStore.proxyConfigurations = [proxy]
        }
        guard let rules = Policy.rules(), Policy.allowed(URL(string: "https://example.org/")), !Policy.allowed(URL(string: "http://example.org/")) else {
            status.text = "Privacy policy unavailable; browsing disabled."
            return
        }
        WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "null-filter-v2", encodedContentRuleList: rules) { [weak self] list, error in
            DispatchQueue.main.async {
                guard let self, self.generation == current else { return }
                guard let list, error == nil else { self.status.text = "Content filters unavailable; browsing disabled."; return }
                self.filter = list
                self.ready = true
                self.address.isEnabled = true
                self.status.text = self.sessionNote
                self.refreshChrome()
            }
        }
    }
    private var sessionNote: String {
        if warp { return "WARP checked · JavaScript off" }
        return relay == nil ? "Browsing locked" : "HTTPS relay configured · JavaScript off"
    }
    private func makeBrowser(for id: UInt32) -> WKWebView? {
        guard ready, let filter else { return nil }
        if let previous = views[id] { touch(id); return previous }
        while views.count >= 2 {
            guard let oldest = recentlyUsed.first(where: { $0 != id }) else { return nil }
            evict(oldest)
        }
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = dataStore
        configuration.defaultWebpagePreferences.allowsContentJavaScript = scripts
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        configuration.mediaTypesRequiringUserActionForPlayback = .all
        configuration.userContentController.add(filter)
        let web = WKWebView(frame: .zero, configuration: configuration)
        web.navigationDelegate = self
        web.uiDelegate = self
        web.allowsBackForwardNavigationGestures = true
        web.translatesAutoresizingMaskIntoConstraints = false
        views[id] = web
        touch(id)
        return web
    }
    private func attach(_ web: WKWebView) {
        progressObservation = nil
        for other in views.values where other !== web { other.removeFromSuperview() }
        startPage.isHidden = true
        if web.superview !== stage {
            stage.addSubview(web)
            NSLayoutConstraint.activate([
                web.leadingAnchor.constraint(equalTo: stage.leadingAnchor), web.trailingAnchor.constraint(equalTo: stage.trailingAnchor),
                web.topAnchor.constraint(equalTo: stage.topAnchor), web.bottomAnchor.constraint(equalTo: stage.bottomAnchor)
            ])
        }
        progressObservation = web.observe(\.estimatedProgress, options: [.initial, .new]) { [weak self, weak web] _, _ in
            DispatchQueue.main.async {
                guard let self, let web, self.browser === web else { return }
                self.progress.setProgress(Float(web.estimatedProgress), animated: true)
                self.progress.isHidden = web.estimatedProgress >= 1 || !web.isLoading
            }
        }
    }
    private func load(_ url: URL, in web: WKWebView) {
        var request = URLRequest(url: url)
        request.setValue("1", forHTTPHeaderField: "DNT")
        request.setValue("1", forHTTPHeaderField: "Sec-GPC")
        web.load(request)
    }
    private func activateTab() {
        view.endEditing(true)
        progressObservation = nil
        progress.isHidden = true
        for web in views.values { web.removeFromSuperview() }
        address.text = tabURL(active)
        status.text = ready ? sessionNote : relay == nil ? "Relay required · browsing locked" : "Preparing privacy filters…"
        if let web = views[active] {
            touch(active)
            attach(web)
        } else if let url = URL(string: tabURL(active)), Policy.allowed(url), let web = makeBrowser(for: active) {
            attach(web)
            load(url, in: web)
        } else {
            startPage.isHidden = false
        }
        refreshChrome()
    }
    private func refreshChrome() {
        backButton.isEnabled = browser?.canGoBack == true
        forwardButton.isEnabled = browser?.canGoForward == true
        reloadButton.isEnabled = browser != nil
        privacy.text = warp ? "WARP session" : relay == nil ? "Locked" : "HTTPS relay"
        startInfo.text = warp ? "WARP was detected. Keep it connected.\nChanging networks closes this session." : relay == nil ? "Use Cloudflare WARP on this iPhone or connect to your own HTTPS relay." : "Your HTTPS relay is configured. Direct fallback is disabled."
        startButton?.isEnabled = !checkingWarp
        if var config = startButton?.configuration {
            config.title = checkingWarp ? "Checking WARP…" : hasRoute ? "Search the web" : "Choose connection"
            startButton?.configuration = config
        }
        var c = tabsButton.configuration ?? .plain()
        c.title = String(null_tabs_count(deck))
        c.imagePadding = 4
        tabsButton.configuration = c
        tabsButton.accessibilityLabel = "\(null_tabs_count(deck)) private tabs"
    }
    @objc private func navigate() {
        guard hasRoute else { showSettings(); return }
        guard ready, let url = Policy.prepare(address.text ?? ""), let web = makeBrowser(for: active) else {
            status.text = "Enter a valid website or search term."
            return
        }
        view.endEditing(true)
        updateTab(active, url: url.absoluteString, title: url.host ?? "Website")
        address.text = url.absoluteString
        attach(web)
        load(url, in: web)
        refreshChrome()
    }
    func textFieldShouldReturn(_ textField: UITextField) -> Bool { navigate(); return true }
    func textFieldDidBeginEditing(_ textField: UITextField) {
        DispatchQueue.main.async { textField.selectAll(nil) }
    }
    @objc private func back() { browser?.goBack() }
    @objc private func forward() { browser?.goForward() }
    @objc private func reload() {
        if browser?.isLoading == true { browser?.stopLoading(); progress.isHidden = true }
        else { browser?.reload() }
    }
    @objc private func home() {
        evict(active)
        updateTab(active, url: "", title: "New tab")
        activateTab()
    }
    @objc private func addTab() {
        guard null_tabs_add(deck) != 0 else { status.text = "24-tab limit. Close a tab first."; return }
        activateTab()
    }
    @objc private func showTabs() {
        let controller = TabsController(style: .insetGrouped)
        controller.rows = rows()
        controller.onSelect = { [weak self, weak controller] id in
            guard let self else { return }
            _ = null_tabs_select(self.deck, id)
            controller?.dismiss(animated: true) { self.activateTab() }
        }
        controller.onClose = { [weak self] id in
            guard let self else { return [] }
            let wasActive = self.active == id
            self.evict(id)
            _ = null_tabs_close(self.deck, id)
            if wasActive { self.activateTab() } else { self.refreshChrome() }
            return self.rows()
        }
        controller.onAdd = { [weak self, weak controller] in controller?.dismiss(animated: true) { self?.addTab() } }
        let nav = UINavigationController(rootViewController: controller)
        if let sheet = nav.sheetPresentationController { sheet.detents = [.medium(), .large()]; sheet.prefersGrabberVisible = true }
        present(nav, animated: true)
    }
    private func startAction() {
        if !hasRoute { showSettings() } else { address.becomeFirstResponder() }
    }
    private func confirmWarp() {
        let alert = UIAlertController(title: "Use Cloudflare WARP?", message: "Connect 1.1.1.1 in WARP mode first. NULL contacts Cloudflare to check WARP before browsing and before top-level navigation. This is a point-in-time check. A VPN drop can expose your IP between checks. Changing networks or leaving NULL closes your tabs. Starting this mode clears any proxy settings.", preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: "Check WARP", style: .default) { [weak self] _ in self?.beginWarp() })
        present(alert, animated: true)
    }

    private static func warpDetected() async -> Bool {
        guard let endpoint = URL(string: "https://www.cloudflare.com/cdn-cgi/trace") else { return false }
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCache = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForResource = 9
        let session = URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        do {
            let request = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 7)
            let (body, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200,
                  http.url == endpoint, body.count < 8192, let text = String(data: body, encoding: .utf8) else { return false }
            let fields = text.components(separatedBy: .newlines).filter { $0.hasPrefix("warp=") }
            return fields == ["warp=on"] || fields == ["warp=plus"]
        } catch { return false }
    }

    private func stopWarpChecks() {
        warpEpoch = UUID()
        warpProbeStarted = false
        pathMonitor?.cancel()
        pathMonitor = nil
        checkingWarp = false
        warp = false
    }

    private func lockWarp(_ reason: String) {
        stopWarpChecks()
        resetSession()
        status.text = reason
    }

    private func beginWarp() {
        stopWarpChecks()
        relay = nil
        relayUser = ""
        relayPassword = ""
        checkingWarp = true
        resetSession()
        status.text = "Checking Cloudflare WARP…"
        let epoch = warpEpoch
        let monitor = NWPathMonitor()
        pathMonitor = monitor
        monitor.pathUpdateHandler = { [weak self] path in
            Task { @MainActor [weak self] in
                guard let self, epoch == self.warpEpoch else { return }
                guard path.status == .satisfied, self.checkingWarp, !self.warp else {
                    self.lockWarp("Network changed. Recheck WARP to browse.")
                    return
                }
                // Exactly one initial check. Any later path notification invalidates it.
                guard !self.warpProbeStarted else {
                    self.lockWarp("Network changed. Recheck WARP to browse.")
                    return
                }
                self.warpProbeStarted = true
                let ok = await Self.warpDetected()
                guard epoch == self.warpEpoch, self.checkingWarp else { return }
                guard ok, UIApplication.shared.applicationState == .active else {
                    self.lockWarp("WARP not detected. Connect 1.1.1.1 in WARP mode and retry.")
                    return
                }
                self.checkingWarp = false
                self.warp = true
                self.resetSession()
            }
        }
        monitor.start(queue: DispatchQueue.main)
    }

    private var warpProbeStarted = false

    private func configureRelay() {
        let alert = UIAlertController(title: "Trusted HTTPS relay", message: "Enter an HTTPS CONNECT proxy you own or trust. This is not a free proxy service. Your address and credentials stay in memory; direct browsing is locked without a relay.", preferredStyle: .alert)
        alert.addTextField { field in
            field.placeholder = "relay.example.com:443"
            field.text = self.relay?.absoluteString
            field.autocapitalizationType = .none
            field.autocorrectionType = .no
            field.keyboardType = .URL
        }
        alert.addTextField { field in
            field.placeholder = "Username (optional)"
            field.autocapitalizationType = .none
            field.autocorrectionType = .no
        }
        alert.addTextField { field in
            field.placeholder = "Password (optional)"
            field.isSecureTextEntry = true
        }
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: "Use relay", style: .default) { [weak self, weak alert] _ in
            guard let self, let fields = alert?.textFields,
                  let url = Policy.relay(fields[0].text ?? "") else {
                self?.status.text = "Enter a valid HTTPS relay address. Direct browsing is blocked."
                return
            }
            self.stopWarpChecks()
            self.relay = url
            self.relayUser = fields[1].text ?? ""
            self.relayPassword = fields[2].text ?? ""
            self.resetSession()
        })
        present(alert, animated: true)
    }
    @objc private func showSettings() {
        let menu = UIAlertController(title: "Connection & privacy", message: "Choose an encrypted HTTPS proxy or use the Cloudflare WARP app on this phone. JavaScript stays off.", preferredStyle: .actionSheet)
        if !warp && !checkingWarp {
            menu.addAction(UIAlertAction(title: "Use Cloudflare WARP", style: .default) { [weak self] _ in self?.confirmWarp() })
        }
        menu.addAction(UIAlertAction(title: relay == nil ? "Configure trusted HTTPS relay" : "Change trusted HTTPS relay", style: .default) { [weak self] _ in self?.configureRelay() })
        menu.addAction(UIAlertAction(title: "Clear tabs and session", style: .destructive) { [weak self] _ in self?.confirmReset(removeRelay: false) })
        if hasRoute { menu.addAction(UIAlertAction(title: "Disconnect and lock browsing", style: .destructive) { [weak self] _ in self?.confirmReset(removeRelay: true) }) }
        menu.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        menu.popoverPresentationController?.sourceView = settingsButton
        menu.popoverPresentationController?.sourceRect = settingsButton.bounds
        present(menu, animated: true)
    }
    private func confirmReset(removeRelay: Bool) {
        let alert = UIAlertController(title: "Start a new private session?", message: "This closes all open tabs and discards temporary website data.", preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: "Clear session", style: .destructive) { [weak self] _ in
            guard let self else { return }
            if removeRelay { self.stopWarpChecks(); self.relay = nil; self.relayUser = ""; self.relayPassword = "" }
            self.resetSession()
        })
        present(alert, animated: true)
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard ready, hasRoute, id(for: webView) != nil, navigationAction.targetFrame != nil,
              Policy.allowed(navigationAction.request.url), !navigationAction.shouldPerformDownload else {
            if webView === browser { status.text = "Navigation, popup or download blocked." }
            decisionHandler(.cancel); return
        }
        if warp, navigationAction.targetFrame?.isMainFrame == true {
            let session = generation
            Task { @MainActor [weak self, weak webView] in
                let ok = await Self.warpDetected()
                guard let self, let webView, self.generation == session, self.warp,
                      self.id(for: webView) != nil else { decisionHandler(.cancel); return }
                guard ok else {
                    decisionHandler(.cancel)
                    self.lockWarp("WARP check failed. Browsing locked.")
                    return
                }
                decisionHandler(.allow)
            }
            return
        }
        decisionHandler(.allow)
    }
    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse, decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        decisionHandler(ready && hasRoute && id(for: webView) != nil && Policy.allowed(navigationResponse.response.url) && navigationResponse.canShowMIMEType ? .allow : .cancel)
    }
    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        guard let id = id(for: webView), let url = webView.url, Policy.allowed(url) else { return }
        updateTab(id, url: url.absoluteString, title: url.host ?? "Website")
        if webView === browser {
            if !address.isFirstResponder { address.text = url.absoluteString }
            refreshChrome()
        }
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard let id = id(for: webView), let url = webView.url, Policy.allowed(url) else { return }
        updateTab(id, url: url.absoluteString, title: webView.title ?? url.host ?? "Website")
        if webView === browser {
            if !address.isFirstResponder { address.text = url.absoluteString }
            status.text = sessionNote
            progress.isHidden = true
            refreshChrome()
        }
    }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        if webView === browser { status.text = "Page unavailable or blocked."; progress.isHidden = true; refreshChrome() }
    }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if webView === browser { status.text = "Page unavailable or blocked."; progress.isHidden = true; refreshChrome() }
    }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        guard let id = id(for: webView) else { return }
        evict(id)
        if id == active { startPage.isHidden = false; status.text = "Page suspended. Enter the address again to reload."; refreshChrome() }
    }
    func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin, initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType, decisionHandler: @escaping (WKPermissionDecision) -> Void) { decisionHandler(.deny) }
    func webView(_ webView: WKWebView, requestDeviceOrientationAndMotionPermissionFor origin: WKSecurityOrigin, initiatedByFrame frame: WKFrameInfo, decisionHandler: @escaping (WKPermissionDecision) -> Void) { decisionHandler(.deny) }
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if webView === browser { status.text = "Popup blocked." }
        return nil
    }
}
