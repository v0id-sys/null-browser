import UIKit
import WebKit
import Network

@main
class AppDelegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?
    // Do not allow third-party keyboards to receive typed addresses.
    func application(_ application: UIApplication, shouldAllowExtensionPointIdentifier extensionPointIdentifier: UIApplication.ExtensionPointIdentifier) -> Bool {
        return extensionPointIdentifier != .keyboard
    }
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        let window = UIWindow(frame: UIScreen.main.bounds)
        window.rootViewController = BrowserController()
        window.overrideUserInterfaceStyle = .dark
        self.window = window
        window.makeKeyAndVisible()
        return true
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

}

private struct TabRow {
    let id: UInt32
    let hasPage: Bool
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
        cell.textLabel?.text = "Private tab \(indexPath.row + 1)"
        cell.textLabel?.textColor = .white
        cell.detailTextLabel?.text = row.hasPage ? "Website" : "Start page"
        cell.detailTextLabel?.textColor = Palette.muted
        cell.imageView?.image = UIImage(systemName: row.hasPage ? "globe" : "square.grid.2x2")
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
    private var torPort: UInt16?
    private var checkingTor = false
    private var torTask: Task<Void, Never>?
    private let startInfo = UILabel()
    private var hasRoute: Bool { torPort != nil }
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
        address.smartQuotesType = .no
        address.smartDashesType = .no
        address.smartInsertDeleteType = .no
        address.inlinePredictionType = .no
        address.textContentType = nil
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

    deinit { torTask?.cancel(); null_tor_stop(); NotificationCenter.default.removeObserver(self); null_tabs_free(deck) }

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
        description.text = "Tor is required to browse the normal web.\nDirect browsing is disabled."
        description.textColor = Palette.muted
        description.font = .systemFont(ofSize: 14)
        description.numberOfLines = 0
        description.textAlignment = .center
        var config = UIButton.Configuration.filled()
        config.title = "Connect to Tor"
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
        // Cover presented sheets as well as the root view before app-switcher capture.
        if let window = view.window {
            cover.frame = window.bounds
            window.addSubview(cover)
        } else {
            view.bringSubviewToFront(cover)
        }
        cover.isHidden = false
        if let nav = presentedViewController as? UINavigationController,
           let tabs = nav.topViewController as? TabsController {
            tabs.rows.removeAll()
            tabs.onSelect = nil
            tabs.onClose = nil
            tabs.onAdd = nil
            tabs.tableView.reloadData()
        }
        presentedViewController?.dismiss(animated: false)
        lockTor("Private session cleared. Reconnect Tor to continue.")
    }
    @objc private func showPreview() {
        cover.isHidden = true
        cover.removeFromSuperview()
        cover.frame = view.bounds
        view.addSubview(cover)
    }

    private func tabURL(_ id: UInt32) -> String { Policy.take(null_tabs_url(deck, id)) ?? "" }
    private func updateTab(_ id: UInt32, url: String) {
        let title = url.isEmpty ? "New tab" : "Private tab"
        _ = url.withCString { u in title.withCString { t in null_tabs_set(deck, id, u, t) } }
    }
    private func rows() -> [TabRow] {
        (0..<null_tabs_count(deck)).map { index in
            let id = null_tabs_id(deck, index)
            return TabRow(id: id, hasPage: !tabURL(id).isEmpty, selected: id == active)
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
        view.endEditing(true)
        address.undoManager?.removeAllActions()
        let oldStore = dataStore
        dataStore = .nonPersistent()
        oldStore.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast) {}
        URLCache.shared.removeAllCachedResponses()
        refreshChrome()
        address.isEnabled = false
        address.text = ""
        address.undoManager?.removeAllActions()
        startPage.isHidden = false
        status.text = "Preparing privacy filters…"
        guard hasRoute else {
            status.text = "Tor required · browsing locked"
            refreshChrome()
            return
        }
        guard let torPort, let port = NWEndpoint.Port(rawValue: torPort) else {
            status.text = "Tor unavailable. Browsing locked."
            return
        }
        let endpoint = NWEndpoint.hostPort(host: NWEndpoint.Host("127.0.0.1"), port: port)
        var proxy = ProxyConfiguration(socksv5Proxy: endpoint)
        proxy.allowFailover = false
        dataStore.proxyConfigurations = [proxy]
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
        return hasRoute ? "Tor route · JavaScript off" : "Browsing locked"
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
        // No system reputation lookup initiated by this WebView. This also
        // disables WebKit's fraudulent-site warning; HTTPS verification remains.
        configuration.preferences.isFraudulentWebsiteWarningEnabled = false
        configuration.mediaTypesRequiringUserActionForPlayback = .all
        configuration.userContentController.add(filter)
        let web = WKWebView(frame: .zero, configuration: configuration)
        // Use a consistent Linux desktop label. Other WebKit signals may still reveal the OS.
        web.customUserAgent = "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"
        web.navigationDelegate = self
        web.uiDelegate = self
        web.allowsBackForwardNavigationGestures = true
        web.allowsLinkPreview = false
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
        status.text = ready ? sessionNote : !hasRoute ? "Tor required · browsing locked" : "Preparing privacy filters…"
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
        privacy.text = hasRoute ? "Tor" : checkingTor ? "Connecting" : "Locked"
        startInfo.text = hasRoute ? "Normal HTTPS websites through Tor.\nNo browsing history saved by NULL." :
            checkingTor ? "Establishing Tor circuits. First connection can take a few minutes." :
            "Connect to Tor over mobile data.\nNo server account or VPN profile needed."
        startButton?.isEnabled = !checkingTor
        if var config = startButton?.configuration {
            config.title = checkingTor ? "Connecting to Tor…" : hasRoute ? "Search the web" : "Connect to Tor"
            startButton?.configuration = config
        }
        var c = tabsButton.configuration ?? .plain()
        c.title = String(null_tabs_count(deck))
        c.imagePadding = 4
        tabsButton.configuration = c
        tabsButton.accessibilityLabel = "\(null_tabs_count(deck)) private tabs"
    }
    @objc private func navigate() {
        guard hasRoute else { beginTor(); return }
        guard ready, let url = Policy.prepare(address.text ?? ""), let web = makeBrowser(for: active) else {
            status.text = "Enter a valid website or search term."
            return
        }
        view.endEditing(true)
        updateTab(active, url: url.absoluteString)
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
        updateTab(active, url: "")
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
        if !hasRoute { beginTor() } else { address.becomeFirstResponder() }
    }

    private func lockTor(_ reason: String) {
        torTask?.cancel()
        torTask = nil
        checkingTor = false
        torPort = nil
        null_tor_stop()
        resetSession()
        status.text = reason
    }

    private func beginTor() {
        guard !checkingTor, !hasRoute, UIApplication.shared.applicationState == .active else { return }
        do {
            var root = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true).appendingPathComponent("NULL-Tor", isDirectory: true)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700, .protectionKey: FileProtectionType.complete])
            // Keep Tor guard selection and directory cache between launches.
            // This contains connection state, not website history. Exclude it
            // from device/iCloud backups and fail closed if that fails.
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try root.setResourceValues(values)
            try FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: root.path)
            guard root.path.withCString({ null_tor_start($0) }) == 1 else {
                status.text = "Tor is still stopping or could not start. Wait a moment and retry."
                return
            }
        } catch {
            status.text = "Private Tor storage unavailable. Browsing locked."
            return
        }
        checkingTor = true
        refreshChrome()
        status.text = "Connecting to Tor over your current network…"
        torTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let result = null_tor_status()
                if result < 0 {
                    self.lockTor("Tor unavailable. Browsing locked. Try again.")
                    return
                }
                if result > 0, let port = UInt16(exactly: result), self.checkingTor {
                    guard UIApplication.shared.applicationState == .active else {
                        self.lockTor("Private session cleared.")
                        return
                    }
                    self.torPort = port
                    self.checkingTor = false
                    self.resetSession()
                }
                // Poll the local worker only. No per-page external IP lookups.
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
        }
    }
    @objc private func showSettings() {
        let menu = UIAlertController(title: "Connection & privacy", message: "Tor routes normal HTTPS websites. NULL keeps temporary website data in a private session. JavaScript and media permissions are disabled. Tor is not a guarantee against OS access or browser fingerprinting.", preferredStyle: .actionSheet)
        if !hasRoute && !checkingTor {
            menu.addAction(UIAlertAction(title: "Connect to Tor", style: .default) { [weak self] _ in self?.beginTor() })
        }
        if hasRoute {
            menu.addAction(UIAlertAction(title: "Clear tabs and website data", style: .destructive) { [weak self] _ in self?.resetSession() })
        }
        if hasRoute || checkingTor {
            menu.addAction(UIAlertAction(title: "Disconnect Tor and clear session", style: .destructive) { [weak self] _ in self?.lockTor("Tor disconnected. Browsing locked.") })
        }
        menu.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        menu.popoverPresentationController?.sourceView = settingsButton
        menu.popoverPresentationController?.sourceRect = settingsButton.bounds
        present(menu, animated: true)
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard ready, hasRoute, null_tor_status() > 0, id(for: webView) != nil, navigationAction.targetFrame != nil,
              Policy.allowed(navigationAction.request.url), !navigationAction.shouldPerformDownload else {
            if webView === browser { status.text = "Navigation, popup or download blocked." }
            decisionHandler(.cancel); return
        }
        decisionHandler(.allow)
    }
    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse, decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        decisionHandler(ready && hasRoute && null_tor_status() > 0 && id(for: webView) != nil && Policy.allowed(navigationResponse.response.url) && navigationResponse.canShowMIMEType ? .allow : .cancel)
    }
    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        guard let id = id(for: webView), let url = webView.url, Policy.allowed(url) else { return }
        updateTab(id, url: url.absoluteString)
        if webView === browser {
            if !address.isFirstResponder { address.text = url.absoluteString }
            refreshChrome()
        }
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard let id = id(for: webView), let url = webView.url, Policy.allowed(url) else { return }
        updateTab(id, url: url.absoluteString)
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
