using System.ComponentModel;
using System.IO;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using Microsoft.Web.WebView2.Core;
using Microsoft.Web.WebView2.Wpf;

namespace NullBrowser;
public partial class MainWindow : Window
{
    private readonly Dictionary<uint, WebView2> pages = new();
    private readonly List<uint> recentlyUsed = new();
    private IntPtr deck;
    private CoreWebView2Environment? environment;
    private string? sessionDirectory;
    private bool ready, busy, closing;
    private string? relay; // internal loopback SOCKS endpoint; no external proxies
    private System.Windows.Threading.DispatcherTimer? torMonitor;
    private bool connectingTor;
    private int blocked;
    private uint Active => null_tabs_active(deck);
    private WebView2? Browser => pages.GetValueOrDefault(Active);

    [DllImport("null_privacy.dll", CallingConvention = CallingConvention.Cdecl)]
    private static extern byte null_tor_start([MarshalAs(UnmanagedType.LPUTF8Str)] string root);
    [DllImport("null_privacy.dll", CallingConvention = CallingConvention.Cdecl)]
    private static extern int null_tor_status();
    [DllImport("null_privacy.dll", CallingConvention = CallingConvention.Cdecl)]
    private static extern void null_tor_stop();
    [DllImport("null_privacy.dll", CallingConvention = CallingConvention.Cdecl)]
    private static extern IntPtr null_omnibox([MarshalAs(UnmanagedType.LPUTF8Str)] string input);
    [DllImport("null_privacy.dll", CallingConvention = CallingConvention.Cdecl)]
    private static extern byte null_allowed([MarshalAs(UnmanagedType.LPUTF8Str)] string input);
    [DllImport("null_privacy.dll", CallingConvention = CallingConvention.Cdecl)]
    private static extern void null_free(IntPtr ptr);
    [DllImport("null_privacy.dll", CallingConvention = CallingConvention.Cdecl)]
    private static extern IntPtr null_tabs_new();
    [DllImport("null_privacy.dll", CallingConvention = CallingConvention.Cdecl)]
    private static extern void null_tabs_free(IntPtr deck);
    [DllImport("null_privacy.dll", CallingConvention = CallingConvention.Cdecl)]
    private static extern uint null_tabs_active(IntPtr deck);
    [DllImport("null_privacy.dll", CallingConvention = CallingConvention.Cdecl)]
    private static extern uint null_tabs_count(IntPtr deck);
    [DllImport("null_privacy.dll", CallingConvention = CallingConvention.Cdecl)]
    private static extern uint null_tabs_id(IntPtr deck, uint index);
    [DllImport("null_privacy.dll", CallingConvention = CallingConvention.Cdecl)]
    private static extern uint null_tabs_add(IntPtr deck);
    [DllImport("null_privacy.dll", CallingConvention = CallingConvention.Cdecl)]
    private static extern byte null_tabs_select(IntPtr deck, uint id);
    [DllImport("null_privacy.dll", CallingConvention = CallingConvention.Cdecl)]
    private static extern uint null_tabs_close(IntPtr deck, uint id);
    [DllImport("null_privacy.dll", CallingConvention = CallingConvention.Cdecl)]
    private static extern IntPtr null_tabs_url(IntPtr deck, uint id);
    [DllImport("null_privacy.dll", CallingConvention = CallingConvention.Cdecl)]
    private static extern IntPtr null_tabs_title(IntPtr deck, uint id);
    [DllImport("null_privacy.dll", CallingConvention = CallingConvention.Cdecl)]
    private static extern byte null_tabs_set(IntPtr deck, uint id, [MarshalAs(UnmanagedType.LPUTF8Str)] string url, [MarshalAs(UnmanagedType.LPUTF8Str)] string title);

    public MainWindow() => InitializeComponent();
    private async void OnLoaded(object sender, RoutedEventArgs e) => await StartSession();
    private void ShowStatus(string message) => Status.Text = message;
    private string SessionNote => relay == null ? "Tor required · browsing locked" : $"Tor route · {blocked} filtered requests · JavaScript off";
    private static bool Allowed(string input) {
        try { return null_allowed(input) == 1; } catch { return false; }
    }
    private static string? Take(IntPtr p) {
        try { return p == IntPtr.Zero ? null : Marshal.PtrToStringUTF8(p); }
        finally { if (p != IntPtr.Zero) null_free(p); }
    }
    private string TabUrl(uint id) => Take(null_tabs_url(deck, id)) ?? "";
    private string TabTitle(uint id) => Take(null_tabs_title(deck, id)) ?? "New tab";
    private static SolidColorBrush Brush(string hex) => new((Color)ColorConverter.ConvertFromString(hex));
    private void SetBusy(bool value) {
        busy = value;
        Address.IsEnabled = ready && !busy;
        TabStrip.IsEnabled = ready && !busy;
        NewTabButton.IsEnabled = ready && !busy;
        PrivacyButton.IsEnabled = !busy;
        RefreshChrome();
    }
    private void RefreshChrome() {
        BackButton.IsEnabled = ready && !busy && Browser?.CanGoBack == true;
        ForwardButton.IsEnabled = ready && !busy && Browser?.CanGoForward == true;
        ReloadButton.IsEnabled = ready && !busy && Browser != null;
        if (deck == IntPtr.Zero || closing) return;
        ScriptStatus.Text = relay == null ? "Tor required" : "Tor connected";
        HomeDescription.Text = relay == null ? "Connect to Tor to browse ordinary HTTPS websites. Direct browsing is disabled." : "Search or enter a website to browse through Tor.";
        HomeAction.Content = relay == null ? "Connect to Tor" : "Search the web     Ctrl+L";
        TabStrip.Children.Clear();
        for (uint index = 0; index < null_tabs_count(deck); index++) {
            uint id = null_tabs_id(deck, index);
            var row = new StackPanel { Orientation = Orientation.Horizontal, Margin = new Thickness(3,1,3,1) };
            var title = new TextBlock { Text = TabTitle(id), MaxWidth = 145, TextTrimming = TextTrimming.CharacterEllipsis };
            var select = new Button { Content = title, MinWidth = 100, Padding = new Thickness(13,8,9,8), ToolTip = TabUrl(id), Background = Brush(id == Active ? "#3A2630" : "#20232D") };
            select.Click += async (_, _) => await SelectTab(id);
            var close = new Button { Content = "×", Padding = new Thickness(8,6,8,6), ToolTip = "Close tab", Background = Brush("#20232D"), FontSize = 15 };
            close.Click += async (_, _) => await CloseTab(id);
            row.Children.Add(select); row.Children.Add(close);
            TabStrip.Children.Add(row);
        }
    }
    private void Touch(uint id) { recentlyUsed.Remove(id); recentlyUsed.Add(id); }
    private void Evict(uint id) {
        if (pages.Remove(id, out var page)) {
            if (ReferenceEquals(BrowserHost.Content, page)) BrowserHost.Content = null;
            try { page.CoreWebView2?.Stop(); } catch {}
            try { page.Dispose(); } catch {}
        }
        recentlyUsed.Remove(id);
    }

    private async Task StartSession()
    {
        if (busy || closing) return;
        ready = false; SetBusy(true);
        blocked = 0;
        Welcome.Visibility = Visibility.Visible;
        Progress.Visibility = Visibility.Collapsed;
        ShowStatus("Preparing an isolated session…");
        try {
            await DisposeSession();
            if (deck != IntPtr.Zero) null_tabs_free(deck);
            deck = null_tabs_new();
            Address.Clear();
            if (!Allowed("https://example.org/") || Allowed("http://example.org/") || Allowed("https://doubleclick.net/"))
                throw new InvalidOperationException("Privacy policy unavailable.");
            if (relay == null || null_tor_status() <= 0) { ShowStatus("Tor required · browsing locked"); return; }
            // Refuse externally supplied command-line overrides that may alter the explicit proxy.
            if (!string.IsNullOrEmpty(Environment.GetEnvironmentVariable("WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS")))
                throw new InvalidOperationException("External browser flags present.");
            sessionDirectory = Path.Combine(Path.GetTempPath(), "NULL-session-" + Guid.NewGuid().ToString("N"));
            var options = new CoreWebView2EnvironmentOptions("--disable-background-networking --disable-sync --no-first-run --disable-quic --dns-prefetch-disable --disable-component-update --disable-extensions --force-webrtc-ip-handling-policy=disable_non_proxied_udp --proxy-server=" + relay + " --host-resolver-rules=\"MAP * ~NOTFOUND, EXCLUDE 127.0.0.1\" --proxy-bypass-list=\"<-loopback>\"");
            options.EnableTrackingPrevention = true;
            environment = await CoreWebView2Environment.CreateAsync(null, sessionDirectory, options);
            if (closing) return;
            ready = true;
            ShowStatus(SessionNote);
        } catch {
            await DisposeSession();
            ShowStatus("Tor or privacy controls could not initialize. Browsing is locked.");
        } finally {
            SetBusy(false);
        }
    }

    private async Task<WebView2?> GetPage(uint id)
    {
        if (!ready || closing || relay == null || null_tor_status() <= 0 || environment == null) return null;
        if (pages.TryGetValue(id, out var cached)) { Touch(id); return cached; }
        while (pages.Count >= 2) { Evict(recentlyUsed[0]); }
        var env = environment;
        var privateOptions = env.CreateCoreWebView2ControllerOptions();
        privateOptions.IsInPrivateModeEnabled = true;
        var page = new WebView2();
        pages[id] = page;
        Touch(id);
        BrowserHost.Content = page;
        Welcome.Visibility = Visibility.Collapsed;
        try {
            await page.EnsureCoreWebView2Async(env, privateOptions);
            if (closing) { Evict(id); return null; }
            var core = page.CoreWebView2;
            core.Profile.PreferredTrackingPreventionLevel = CoreWebView2TrackingPreventionLevel.Strict;
            core.Settings.IsScriptEnabled = false;
            core.Settings.AreHostObjectsAllowed = false;
            core.Settings.IsWebMessageEnabled = false;
            core.Settings.AreDevToolsEnabled = false;
            core.Settings.AreDefaultContextMenusEnabled = false;
            core.Settings.IsGeneralAutofillEnabled = false;
            core.Settings.IsPasswordAutosaveEnabled = false;
            core.Settings.AreDefaultScriptDialogsEnabled = false;
            core.PermissionRequested += (_, e) => { e.State = CoreWebView2PermissionState.Deny; e.SavesInProfile = false; };
            core.DownloadStarting += (_, e) => { e.Cancel = true; e.Handled = true; };
            core.NewWindowRequested += (_, e) => { e.Handled = true; if (id == Active) ShowStatus("Popup blocked."); };
            core.NavigationStarting += (_, e) => {
                if (null_tor_status() <= 0 || !Allowed(e.Uri)) { e.Cancel = true; if (id == Active) ShowStatus("Navigation blocked by privacy policy."); }
                else if (id == Active) Progress.Visibility = Visibility.Visible;
            };
            core.FrameNavigationStarting += (_, e) => { if (null_tor_status() <= 0 || !Allowed(e.Uri)) e.Cancel = true; };
            core.AddWebResourceRequestedFilter("*", CoreWebView2WebResourceContext.All, CoreWebView2WebResourceRequestSourceKinds.All);
            core.WebResourceRequested += (_, e) => {
                if (null_tor_status() <= 0 || !Allowed(e.Request.Uri)) {
                    e.Response = env.CreateWebResourceResponse(null, 403, "Blocked by NULL", "Content-Type: text/plain");
                    blocked++;
                } else {
                    try { e.Request.Headers.SetHeader("DNT", "1"); e.Request.Headers.SetHeader("Sec-GPC", "1"); } catch {}
                }
            };
            core.SourceChanged += (_, _) => {
                if (closing || !pages.ContainsKey(id) || core.Source == "about:blank" || !Allowed(core.Source)) return;
                string title = Uri.TryCreate(core.Source, UriKind.Absolute, out var uri) ? uri.Host : "Website";
                null_tabs_set(deck, id, core.Source, title);
                if (id == Active && !Address.IsKeyboardFocusWithin) Address.Text = core.Source;
            };
            core.DocumentTitleChanged += (_, _) => {
                if (closing || !pages.ContainsKey(id) || core.Source == "about:blank" || !Allowed(core.Source)) return;
                null_tabs_set(deck, id, core.Source, core.DocumentTitle ?? "Website");
                RefreshChrome();
            };
            core.NavigationCompleted += (_, e) => {
                if (id == Active && !closing) {
                    Progress.Visibility = Visibility.Collapsed;
                    ShowStatus(e.IsSuccess ? SessionNote : "Page or Tor unavailable; no direct fallback.");
                    RefreshChrome();
                }
            };
            return page;
        } catch {
            Evict(id); Welcome.Visibility = Visibility.Visible;
            ShowStatus("Page could not initialize; browsing remains blocked.");
            return null;
        }
    }
    private async Task DisposeSession() {
        ready = false;
        foreach (var id in pages.Keys.ToArray()) Evict(id);
        BrowserHost.Content = null;
        environment = null;
        var folder = sessionDirectory; sessionDirectory = null;
        if (folder != null) {
            for (int attempt = 0; attempt < 8; attempt++) {
                try { if (Directory.Exists(folder)) Directory.Delete(folder, true); break; }
                catch { await Task.Delay(200); }
            }
        }
    }
    private async Task DisplayActive() {
        BrowserHost.Content = null;
        Address.Text = TabUrl(Active);
        Progress.Visibility = Visibility.Collapsed;
        ShowStatus(SessionNote);
        if (pages.TryGetValue(Active, out var page)) {
            Touch(Active); BrowserHost.Content = page; Welcome.Visibility = Visibility.Collapsed;
        } else if (!string.IsNullOrEmpty(Address.Text) && Allowed(Address.Text)) {
            string url = Address.Text;
            page = await GetPage(Active);
            page?.CoreWebView2?.Navigate(url);
        } else { Welcome.Visibility = Visibility.Visible; }
        RefreshChrome();
    }
    private async Task SelectTab(uint id) {
        if (!ready || busy || id == Active) return;
        SetBusy(true);
        try { if (null_tabs_select(deck, id) == 1) await DisplayActive(); }
        finally { SetBusy(false); }
    }
    private async Task NewTab() {
        if (!ready || busy) return;
        SetBusy(true);
        try {
            if (null_tabs_add(deck) == 0) { ShowStatus("24-tab limit. Close a tab first."); return; }
            await DisplayActive();
        } finally { SetBusy(false); }
        Address.Focus();
    }
    private async Task CloseTab(uint id) {
        if (!ready || busy) return;
        SetBusy(true);
        try {
            bool wasActive = id == Active;
            Evict(id);
            null_tabs_close(deck, id);
            if (wasActive) await DisplayActive();
        } finally { SetBusy(false); }
    }
    private async Task Go() {
        if (!ready || busy) return;
        string input = Address.Text;
        SetBusy(true);
        try {
            var uri = Take(null_omnibox(input));
            if (uri == null) { ShowStatus("Enter a valid website or search term."); return; }
            null_tabs_set(deck, Active, uri, Uri.TryCreate(uri, UriKind.Absolute, out var parsed) ? parsed.Host : "Website");
            var page = await GetPage(Active);
            if (page != null) {
                BrowserHost.Content = page; Welcome.Visibility = Visibility.Collapsed;
                Address.Text = uri; page.CoreWebView2.Navigate(uri);
            }
        } catch { ShowStatus("Privacy policy blocked the address."); }
        finally { SetBusy(false); }
    }
    private async void GoClick(object sender, RoutedEventArgs e) => await Go();
    private async void AddressKey(object sender, KeyEventArgs e) { if (e.Key == Key.Enter) { e.Handled = true; await Go(); } }
    private void BackClick(object sender, RoutedEventArgs e) { if (ready && !busy && Browser?.CanGoBack == true) Browser.GoBack(); }
    private void ForwardClick(object sender, RoutedEventArgs e) { if (ready && !busy && Browser?.CanGoForward == true) Browser.GoForward(); }
    private void ReloadClick(object sender, RoutedEventArgs e) { if (ready && !busy) Browser?.Reload(); }
    private async void HomeClick(object sender, RoutedEventArgs e) {
        if (!ready || busy) return;
        SetBusy(true);
        try { Evict(Active); null_tabs_set(deck, Active, "", "New tab"); await DisplayActive(); }
        finally { SetBusy(false); }
    }
    private async void NewTabClick(object sender, RoutedEventArgs e) => await NewTab();
    private async void FocusAddressClick(object sender, RoutedEventArgs e) {
        if (relay == null) await ConnectTor();
        else { Address.Focus(); Address.SelectAll(); }
    }
    private async Task ConnectTor() {
        if (busy || closing || connectingTor || relay != null) return;
        connectingTor = true;
        SetBusy(true);
        try {
            string root = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "NULL", "Tor");
            Directory.CreateDirectory(root);
            if (null_tor_start(root) != 1) { ShowStatus("Tor is stopping or could not start. Wait and retry."); return; }
            ShowStatus("Connecting to Tor. First connection can take a few minutes…");
            int port;
            while ((port = null_tor_status()) == 0 && !closing) await Task.Delay(500);
            if (closing || port <= 0 || port > 65535) {
                null_tor_stop();
                ShowStatus("Tor unavailable. Browsing locked. Try again.");
                return;
            }
            relay = $"socks5://127.0.0.1:{port}";
        } catch {
            null_tor_stop(); relay = null;
            ShowStatus("Tor could not initialize. Browsing locked.");
        } finally { connectingTor = false; SetBusy(false); }
        if (relay == null || closing) return;
        await StartSession();
        torMonitor?.Stop();
        torMonitor = new System.Windows.Threading.DispatcherTimer { Interval = TimeSpan.FromMilliseconds(500) };
        torMonitor.Tick += async (_,_) => {
            if (closing || busy || relay == null || null_tor_status() > 0) return;
            torMonitor?.Stop();
            relay = null;
            null_tor_stop();
            await StartSession();
            ShowStatus("Tor stopped. Browsing locked.");
        };
        torMonitor.Start();
    }
    private void PrivacyClick(object sender, RoutedEventArgs e) {
        var menu = new ContextMenu();
        menu.Items.Add(new MenuItem { Header = "Tor only · JavaScript off", IsEnabled = false });
        if (relay == null) {
            var connect = new MenuItem { Header = "Connect to Tor" };
            connect.Click += async (_, _) => await ConnectTor();
            menu.Items.Add(connect);
        } else {
            var clear = new MenuItem { Header = "Clear tabs and website data" };
            clear.Click += async (_, _) => {
                if (MessageBox.Show("Close all tabs and discard temporary website data?", "Clear session", MessageBoxButton.YesNo, MessageBoxImage.Question) == MessageBoxResult.Yes) await StartSession();
            };
            menu.Items.Add(clear);
            var disconnect = new MenuItem { Header = "Disconnect Tor and lock browsing" };
            disconnect.Click += async (_, _) => {
                torMonitor?.Stop();
                null_tor_stop(); relay = null; await StartSession();
            };
            menu.Items.Add(disconnect);
        }
        menu.PlacementTarget = PrivacyButton; menu.IsOpen = true;
    }
    private async void WindowKey(object sender, KeyEventArgs e) {
        if ((Keyboard.Modifiers & ModifierKeys.Control) == 0 || busy || !ready) return;
        if (e.Key == Key.L) { e.Handled = true; Address.Focus(); Address.SelectAll(); }
        else if (e.Key == Key.T) { e.Handled = true; await NewTab(); }
        else if (e.Key == Key.W) { e.Handled = true; await CloseTab(Active); }
        else if (e.Key == Key.R) { e.Handled = true; Browser?.Reload(); }
    }
    private async void OnClosing(object? sender, CancelEventArgs e) {
        if (closing) return;
        e.Cancel = true; closing = true; ready = false;
        torMonitor?.Stop(); null_tor_stop();
        while (busy) await Task.Delay(50);
        await DisposeSession();
        if (deck != IntPtr.Zero) { null_tabs_free(deck); deck = IntPtr.Zero; }
        Close();
    }
}
