import UIKit
import WebKit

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

private enum Policy {
    static func prepare(_ text: String) -> URL? {
        let p = text.withCString { null_prepare($0) }
        guard let p else { return nil }
        defer { null_free(p) }
        return URL(string: String(cString: p))
    }
    static func allowed(_ url: URL?) -> Bool {
        guard let url else { return false }
        return url.absoluteString.withCString { null_allowed($0) == 1 }
    }
    static func rules() -> String? {
        guard let p = null_ios_rules() else { return nil }
        defer { null_free(p) }
        return String(cString: p)
    }
}

final class BrowserController: UIViewController, UITextFieldDelegate, WKNavigationDelegate, WKUIDelegate {
    private var browser: WKWebView?
    private var generation = UUID()
    private let address = UITextField()
    private let stage = UIView()
    private let welcome = UILabel()
    private let status = UILabel()
    private let scripts = UISwitch()
    private let cover = UIView()
    private let mint = UIColor(red: 0.57, green: 0.74, blue: 0.65, alpha: 1)
    private let panel = UIColor(red: 0.10, green: 0.15, blue: 0.13, alpha: 1)
    private var ready = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(red: 0.05, green: 0.08, blue: 0.07, alpha: 1)
        let title = UILabel()
        title.text = "NULL"
        title.font = .systemFont(ofSize: 27, weight: .bold)
        let subtitle = UILabel()
        subtitle.text = "PRIVATE SESSION"
        subtitle.textColor = mint
        subtitle.font = .monospacedSystemFont(ofSize: 11, weight: .medium)
        let brand = UIStackView(arrangedSubviews: [title, subtitle])
        brand.axis = .vertical
        let reset = button("New session", action: #selector(resetSession))
        let heading = UIStackView(arrangedSubviews: [brand, UIView(), reset])
        heading.alignment = .center
        address.placeholder = "Website or ? search query"
        address.accessibilityLabel = "Website address or question mark and search query"
        address.borderStyle = .roundedRect
        address.backgroundColor = panel
        address.textColor = .white
        address.clearButtonMode = .whileEditing
        address.autocapitalizationType = .none
        address.autocorrectionType = .no
        address.spellCheckingType = .no
        address.keyboardType = .URL
        address.returnKeyType = .go
        address.delegate = self
        let go = button("Go", action: #selector(navigate))
        let addressRow = UIStackView(arrangedSubviews: [address, go])
        addressRow.spacing = 8
        go.setContentHuggingPriority(.required, for: .horizontal)
        stage.backgroundColor = panel
        stage.layer.cornerRadius = 14
        stage.clipsToBounds = true
        welcome.text = "Browse with less exposure.\n\nEnter a website, or use ? followed by a search query. Your public IP remains visible to websites."
        welcome.textColor = mint
        welcome.font = .systemFont(ofSize: 17, weight: .medium)
        welcome.numberOfLines = 0
        welcome.textAlignment = .center
        welcome.translatesAutoresizingMaskIntoConstraints = false
        stage.addSubview(welcome)
        NSLayoutConstraint.activate([
            welcome.centerYAnchor.constraint(equalTo: stage.centerYAnchor),
            welcome.leadingAnchor.constraint(equalTo: stage.leadingAnchor, constant: 24),
            welcome.trailingAnchor.constraint(equalTo: stage.trailingAnchor, constant: -24)
        ])
        let navigation = UIStackView(arrangedSubviews: [
            button("←", action: #selector(back)), button("→", action: #selector(forward)),
            button("↻", action: #selector(reload)), UIView()
        ])
        navigation.spacing = 8
        let scriptLabel = UILabel()
        scriptLabel.text = "JavaScript (new session)"
        scriptLabel.font = .systemFont(ofSize: 13)
        scriptLabel.textColor = mint
        scripts.onTintColor = mint
        scripts.accessibilityLabel = "Allow JavaScript and begin a new session"
        scripts.addTarget(self, action: #selector(resetSession), for: .valueChanged)
        let settings = UIStackView(arrangedSubviews: [scriptLabel, UIView(), scripts])
        settings.alignment = .center
        status.font = .systemFont(ofSize: 12)
        status.textColor = mint
        status.numberOfLines = 0
        let stack = UIStackView(arrangedSubviews: [heading, addressRow, stage, navigation, settings, status])
        stack.axis = .vertical
        stack.spacing = 11
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: safe.topAnchor, constant: 10),
            stack.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -14),
            stack.bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -10),
            stage.heightAnchor.constraint(greaterThanOrEqualToConstant: 100)
        ])
        cover.backgroundColor = view.backgroundColor
        cover.frame = view.bounds
        cover.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        cover.isHidden = true
        let coverText = UILabel(frame: cover.bounds)
        coverText.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        coverText.text = "NULL"
        coverText.font = .systemFont(ofSize: 34, weight: .bold)
        coverText.textColor = mint
        coverText.textAlignment = .center
        cover.addSubview(coverText)
        view.addSubview(cover)
        NotificationCenter.default.addObserver(self, selector: #selector(hidePreview), name: UIApplication.willResignActiveNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(showPreview), name: UIApplication.didBecomeActiveNotification, object: nil)
        resetSession()
    }
    deinit { NotificationCenter.default.removeObserver(self) }
    private func button(_ title: String, action: Selector) -> UIButton {
        var configuration = UIButton.Configuration.filled()
        configuration.title = title
        configuration.baseBackgroundColor = panel
        configuration.baseForegroundColor = .white
        configuration.cornerStyle = .medium
        let button = UIButton(configuration: configuration)
        button.addTarget(self, action: action, for: .touchUpInside)
        return button
    }
    @objc private func hidePreview() {
        view.bringSubviewToFront(cover)
        cover.isHidden = false
    }
    @objc private func showPreview() { cover.isHidden = true }

    @objc private func resetSession() {
        generation = UUID()
        let current = generation
        ready = false
        address.isEnabled = false
        scripts.isEnabled = false
        browser?.stopLoading()
        browser?.navigationDelegate = nil
        browser?.uiDelegate = nil
        browser?.removeFromSuperview()
        browser = nil
        address.text = ""
        welcome.isHidden = false
        status.text = "Preparing privacy controls…"
        guard let rules = Policy.rules(),
            Policy.allowed(URL(string: "https://example.org/")),
            !Policy.allowed(URL(string: "http://example.org/")) else {
            status.text = "Privacy policy unavailable; browsing disabled."
            return
        }
        WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "null-filter-v1", encodedContentRuleList: rules) { [weak self] list, error in
            DispatchQueue.main.async {
                guard let self, self.generation == current else { return }
                self.scripts.isEnabled = true
                guard let list, error == nil else {
                    self.status.text = "Content filters unavailable; browsing disabled."
                    return
                }
                let configuration = WKWebViewConfiguration()
                configuration.websiteDataStore = .nonPersistent()
                configuration.defaultWebpagePreferences.allowsContentJavaScript = self.scripts.isOn
                configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
                configuration.mediaTypesRequiringUserActionForPlayback = .all
                configuration.userContentController.add(list)
                let browser = WKWebView(frame: .zero, configuration: configuration)
                browser.navigationDelegate = self
                browser.uiDelegate = self
                browser.allowsBackForwardNavigationGestures = true
                browser.translatesAutoresizingMaskIntoConstraints = false
                browser.isHidden = true
                self.stage.addSubview(browser)
                NSLayoutConstraint.activate([
                    browser.leadingAnchor.constraint(equalTo: self.stage.leadingAnchor),
                    browser.trailingAnchor.constraint(equalTo: self.stage.trailingAnchor),
                    browser.topAnchor.constraint(equalTo: self.stage.topAnchor),
                    browser.bottomAnchor.constraint(equalTo: self.stage.bottomAnchor)
                ])
                self.browser = browser
                self.ready = true
                self.address.isEnabled = true
                self.status.text = self.scripts.isOn
                    ? "Temporary session · JavaScript allowed · IP visible"
                    : "Temporary session · JavaScript off · IP visible"
            }
        }
    }
    @objc private func navigate() {
        guard ready, let browser, let url = Policy.prepare(address.text ?? "") else {
            status.text = "Enter an HTTPS address or ? followed by a search query."
            return
        }
        address.resignFirstResponder()
        browser.isHidden = false
        welcome.isHidden = true
        var request = URLRequest(url: url)
        request.setValue("1", forHTTPHeaderField: "DNT")
        request.setValue("1", forHTTPHeaderField: "Sec-GPC")
        browser.load(request)
    }
    func textFieldShouldReturn(_ textField: UITextField) -> Bool { navigate(); return true }
    @objc private func back() { browser?.goBack() }
    @objc private func forward() { browser?.goForward() }
    @objc private func reload() { browser?.reload() }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard ready, webView === browser, navigationAction.targetFrame != nil,
              Policy.allowed(navigationAction.request.url), !navigationAction.shouldPerformDownload else {
            status.text = "Navigation, popup or download blocked."
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }
    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse, decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        decisionHandler(ready && webView === browser && Policy.allowed(navigationResponse.response.url) && navigationResponse.canShowMIMEType ? .allow : .cancel)
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard webView === browser else { return }
        address.text = webView.url?.absoluteString
        status.text = "Temporary session · IP visible"
    }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        status.text = "Navigation failed or was blocked."
    }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        status.text = "Navigation failed or was blocked."
    }
    func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin, initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType, decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        decisionHandler(.deny)
    }
    func webView(_ webView: WKWebView, requestDeviceOrientationAndMotionPermissionFor origin: WKSecurityOrigin, initiatedByFrame frame: WKFrameInfo, decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        decisionHandler(.deny)
    }
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        status.text = "Popup blocked."
        return nil
    }
}
