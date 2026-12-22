using System.ComponentModel;
using System.IO;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Input;
using Microsoft.Web.WebView2.Core;
using Microsoft.Web.WebView2.Wpf;

namespace NullBrowser;
public partial class MainWindow : Window
{
    private WebView2? browser;
    private CoreWebView2Environment? environment;
    private string? sessionDirectory;
    private bool ready, resetting, closing;
    private int blocked;

    [DllImport("null_privacy.dll", CallingConvention = CallingConvention.Cdecl)]
    private static extern IntPtr null_prepare([MarshalAs(UnmanagedType.LPUTF8Str)] string input);
    [DllImport("null_privacy.dll", CallingConvention = CallingConvention.Cdecl)]
    private static extern byte null_allowed([MarshalAs(UnmanagedType.LPUTF8Str)] string input);
    [DllImport("null_privacy.dll", CallingConvention = CallingConvention.Cdecl)]
    private static extern void null_free(IntPtr ptr);

    public MainWindow() => InitializeComponent();
    private async void OnLoaded(object sender, RoutedEventArgs e) => await StartSession();
    private void ShowStatus(string message) => Status.Text = message;
    private bool Allowed(string input) {
        try { return null_allowed(input) == 1; } catch { return false; }
    }
    private string? Prepare(string input) {
        var p = null_prepare(input);
        try { return p == IntPtr.Zero ? null : Marshal.PtrToStringUTF8(p); }
        finally { if (p != IntPtr.Zero) null_free(p); }
    }

    private async Task StartSession()
    {
        if (resetting || closing) return;
        resetting = true; ready = false; blocked = 0;
        Address.IsEnabled = Scripts.IsEnabled = false;
        Welcome.Visibility = Visibility.Visible;
        ShowStatus("Preparing an isolated session…");
        try
        {
            await DisposeSession();
            Address.Clear();
            // WebView2 may write runtime files even for InPrivate mode.
            sessionDirectory = Path.Combine(Path.GetTempPath(), "NULL-session-" + Guid.NewGuid().ToString("N"));
            var options = new CoreWebView2EnvironmentOptions("--disable-background-networking --disable-sync --no-first-run");
            options.EnableTrackingPrevention = true;
            environment = await CoreWebView2Environment.CreateAsync(null, sessionDirectory, options);
            var privateOptions = environment.CreateCoreWebView2ControllerOptions();
            privateOptions.IsInPrivateModeEnabled = true;
            browser = new WebView2();
            BrowserHost.Content = browser;
            await browser.EnsureCoreWebView2Async(environment, privateOptions);
            var core = browser.CoreWebView2;
            core.Profile.PreferredTrackingPreventionLevel = CoreWebView2TrackingPreventionLevel.Strict;
            core.Settings.IsScriptEnabled = Scripts.IsChecked == true;
            core.Settings.AreHostObjectsAllowed = false;
            core.Settings.IsWebMessageEnabled = false;
            core.Settings.AreDevToolsEnabled = false;
            core.Settings.AreDefaultContextMenusEnabled = false;
            core.Settings.IsGeneralAutofillEnabled = false;
            core.Settings.IsPasswordAutosaveEnabled = false;
            core.Settings.AreDefaultScriptDialogsEnabled = false;
            core.PermissionRequested += (_, e) => { e.State = CoreWebView2PermissionState.Deny; e.SavesInProfile = false; };
            core.DownloadStarting += (_, e) => { e.Cancel = true; e.Handled = true; };
            core.NewWindowRequested += (_, e) => { e.Handled = true; ShowStatus("Popup blocked."); };
            core.NavigationStarting += (_, e) => {
                if (!Allowed(e.Uri)) { e.Cancel = true; ShowStatus("Navigation blocked by privacy policy."); }
            };
            core.FrameNavigationStarting += (_, e) => { if (!Allowed(e.Uri)) e.Cancel = true; };
            core.AddWebResourceRequestedFilter("*", CoreWebView2WebResourceContext.All, CoreWebView2WebResourceRequestSourceKinds.All);
            core.WebResourceRequested += (_, e) => {
                if (!Allowed(e.Request.Uri)) {
                    e.Response = environment!.CreateWebResourceResponse(null, 403, "Blocked by NULL", "Content-Type: text/plain");
                    blocked++;
                } else {
                    // Respect destination TLS and Chromium's certificate validation.
                    try {
                        e.Request.Headers.SetHeader("DNT", "1");
                        e.Request.Headers.SetHeader("Sec-GPC", "1");
                    } catch { /* Privacy signals are advisory. */ }
                }
            };
            core.SourceChanged += (_, _) => {
                if (core.Source != "about:blank") Address.Text = core.Source;
            };
            core.NavigationCompleted += (_, e) => ShowStatus(e.IsSuccess
                ? $"Private session · {blocked} filtered requests · IP visible"
                : "Navigation failed or was blocked.");
            // Smoke-test the shared policy before allowing an address.
            if (!Allowed("https://example.org/") || Allowed("http://example.org/") || Allowed("https://doubleclick.net/"))
                throw new InvalidOperationException("Privacy policy unavailable.");
            if (closing) { await DisposeSession(); return; }
            ready = true; Address.IsEnabled = true;
            ShowStatus(Scripts.IsChecked == true
                ? "Private session · JavaScript allowed · IP visible"
                : "Private session · JavaScript off · IP visible");
            Address.Focus();
        }
        catch {
            await DisposeSession();
            ShowStatus("Privacy controls could not initialize; browsing disabled. Check WebView2 Runtime and restart.");
        }
        finally { resetting = false; Scripts.IsEnabled = true; }
    }

    private async Task DisposeSession()
    {
        ready = false;
        var old = browser; browser = null;
        BrowserHost.Content = null;
        if (old != null) {
            try { old.CoreWebView2?.Stop(); } catch {}
            try { old.Dispose(); } catch {}
        }
        environment = null;
        var folder = sessionDirectory; sessionDirectory = null;
        if (folder != null) {
            for (int attempt = 0; attempt < 8; attempt++) {
                try { if (Directory.Exists(folder)) Directory.Delete(folder, true); break; }
                catch { await Task.Delay(200); }
            }
        }
    }
    private void Go() {
        if (!ready || browser?.CoreWebView2 == null) return;
        try {
            var uri = Prepare(Address.Text);
            if (uri == null) { ShowStatus("Enter an HTTPS address or ? followed by a search query."); return; }
            Welcome.Visibility = Visibility.Collapsed;
            browser.CoreWebView2.Navigate(uri);
        } catch { ShowStatus("Privacy policy blocked the address."); }
    }
    private void GoClick(object sender, RoutedEventArgs e) => Go();
    private void AddressKey(object sender, KeyEventArgs e) { if (e.Key == Key.Enter) { Go(); e.Handled = true; } }
    private void BackClick(object sender, RoutedEventArgs e) { if (ready && browser?.CanGoBack == true) browser.GoBack(); }
    private void ForwardClick(object sender, RoutedEventArgs e) { if (ready && browser?.CanGoForward == true) browser.GoForward(); }
    private void ReloadClick(object sender, RoutedEventArgs e) { if (ready) browser?.Reload(); }
    private async void ResetClick(object sender, RoutedEventArgs e) => await StartSession();
    private async void ScriptsClick(object sender, RoutedEventArgs e) => await StartSession();
    private async void OnClosing(object? sender, CancelEventArgs e) {
        if (closing) return;
        e.Cancel = true;
        closing = true; ready = false;
        // Let any in-progress controller initialization finish before disposing it.
        while (resetting) await Task.Delay(50);
        await DisposeSession();
        Close();
    }
}
