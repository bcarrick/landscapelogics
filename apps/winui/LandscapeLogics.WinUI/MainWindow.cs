using System.Text.Json.Nodes;
using Microsoft.UI;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.Web.WebView2.Core;
using Windows.ApplicationModel.DataTransfer;
using Windows.UI;

namespace LandscapeLogics;

/// <summary>
/// Landscape Logics' window: a Mica title bar with the app's menus (File, Edit, View, Design, Tools, Help), the native
/// dialogs, and the 3D design surface (the shared Studio page) in WebView2 below it.
/// </summary>
public sealed class MainWindow : Window
{
    /// <summary>Studio's pages are served from this host, the address the Tauri build used, so the projects and
    /// settings it kept in its WebView2 profile (IndexedDB, localStorage) open here too.</summary>
    internal const string AppHost = "tauri.localhost";

    private readonly Grid _root;
    private readonly Grid _titleBar;
    private readonly Border _dragRegion;
    private readonly TextBlock _titleText;
    private readonly ColumnDefinition _captionColumn;
    private readonly MenuBar _menuBar;
    private readonly PlanLayersButton _planLayers;
    private readonly WebView2 _webView;
    private readonly Grid _editorArea;
    internal InspectorPane Inspector { get; }
    private readonly Grid _loading;
    private readonly TextBlock _loadingText;
    private readonly InfoBar _infoBar;
    private readonly Menus _menus;
    private readonly HomePage _home;
    private HostBridge? _bridge;
    /// <summary>The person asked for Studio's own Home (clients, field visits) instead of the native one.</summary>
    private bool _studioHome;
    private bool _homeShown;
    private bool _allowClose;
    private bool _pageReady;
    private string _projectTitle = "Landscape Logics";
    private string? _pendingOpenPath;
    private DispatcherQueueTimerHandle? _closeWatchdog;

    public MainWindow()
    {
        Title = "Landscape Logics";
        SystemBackdrop = new MicaBackdrop();
        ExtendsContentIntoTitleBar = true;
        AppWindow.TitleBar.PreferredHeightOption = TitleBarHeightOption.Tall;
        var icon = Path.Combine(AppPaths.ExeDir, "Assets", "icon.ico");
        if (File.Exists(icon)) AppWindow.SetIcon(icon);
        RestoreWindowSize();

        _root = new Grid { RequestedTheme = ElementTheme.Dark, Background = NativeThemes.Background };
        _root.RowDefinitions.Add(new RowDefinition { Height = new GridLength(48) });
        _root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        _root.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });

        // Title bar: app icon, menus, then the draggable title; the caption buttons sit over the right-hand column.
        _titleBar = new Grid { Height = 48, Background = NativeThemes.Bar };
        _titleBar.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        _titleBar.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        _titleBar.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        _titleBar.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        _captionColumn = new ColumnDefinition { Width = new GridLength(138) };
        _titleBar.ColumnDefinitions.Add(_captionColumn);

        var appIcon = new Image
        {
            Width = 18,
            Height = 18,
            Margin = new Thickness(14, 0, 6, 0),
            VerticalAlignment = VerticalAlignment.Center,
            Source = File.Exists(icon) ? new Microsoft.UI.Xaml.Media.Imaging.BitmapImage(new Uri(icon)) : null,
        };
        Grid.SetColumn(appIcon, 0);
        _titleBar.Children.Add(appIcon);

        _menus = new Menus(RunMenuCommand);
        _menuBar = _menus.Build();
        _menuBar.VerticalAlignment = VerticalAlignment.Center;
        Grid.SetColumn(_menuBar, 1);
        _titleBar.Children.Add(_menuBar);

        _planLayers = new PlanLayersButton(RunMenuCommand);
        Grid.SetColumn(_planLayers.Root, 2);
        _titleBar.Children.Add(_planLayers.Root);

        _titleText = new TextBlock
        {
            Text = "Landscape Logics",
            VerticalAlignment = VerticalAlignment.Center,
            Margin = new Thickness(16, 0, 0, 0),
            TextTrimming = TextTrimming.CharacterEllipsis,
            Style = (Style)Application.Current.Resources["CaptionTextBlockStyle"],
            Opacity = 0.85,
        };
        _dragRegion = new Border { Background = new SolidColorBrush(Colors.Transparent), Child = _titleText };
        Grid.SetColumn(_dragRegion, 3);
        _titleBar.Children.Add(_dragRegion);
        Grid.SetRow(_titleBar, 0);
        _root.Children.Add(_titleBar);
        SetTitleBar(_dragRegion);

        _infoBar = new InfoBar { IsOpen = false, IsClosable = true, Margin = new Thickness(8, 0, 8, 4) };
        Grid.SetRow(_infoBar, 1);
        _root.Children.Add(_infoBar);

        // The design view, with the native inspector (InspectorPane.cs) beside it while a design is open.
        _editorArea = new Grid();
        _editorArea.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        _editorArea.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        _webView = new WebView2 { DefaultBackgroundColor = NativeThemes.Current.Background };
        _editorArea.Children.Add(_webView);
        Inspector = new InspectorPane(() => _bridge);
        Grid.SetColumn(Inspector, 1);
        _editorArea.Children.Add(Inspector);
        Grid.SetRow(_editorArea, 2);
        _root.Children.Add(_editorArea);

        _home = new HomePage(this, () => _bridge) { Visibility = Visibility.Collapsed };
        Grid.SetRow(_home, 2);
        _root.Children.Add(_home);

        _loadingText = new TextBlock { Text = "Starting Landscape Logics…", HorizontalAlignment = HorizontalAlignment.Center, Opacity = 0.8 };
        _loading = new Grid { Background = NativeThemes.Background };
        var loadingStack = new StackPanel { Spacing = 14, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };
        loadingStack.Children.Add(new ProgressRing { IsActive = true, Width = 36, Height = 36 });
        loadingStack.Children.Add(_loadingText);
        _loading.Children.Add(loadingStack);
        Grid.SetRow(_loading, 2);
        _root.Children.Add(_loading);

        Content = _root;
        ApplyTheme("dark", "dark");

        AppWindow.Closing += OnClosing;
        Closed += (_, _) => Capture?.Shutdown();
        AppWindow.Changed += (_, e) =>
        {
            if (e.DidSizeChange) UpdateCaptionInset();
        };
        _root.Loaded += (_, _) => UpdateCaptionInset();
        _ = InitializeWebViewAsync();
    }

    // ------------------------------------------------------------------ WebView2

    private async Task InitializeWebViewAsync()
    {
        try
        {
            if (!WebViewRuntimeInstalled())
            {
                ShowWebViewMissing();
                return;
            }

            if (Services.ProfileMigration.NeedsMigration())
            {
                _loadingText.Text = "Bringing over your projects from the previous Landscape Logics…";
                await Task.Run(Services.ProfileMigration.CopyTauriProfile);
            }

            var options = new CoreWebView2EnvironmentOptions
            {
                AdditionalBrowserArguments = "--enable-features=SharedArrayBuffer --ignore-gpu-blocklist",
            };
            var env = await CoreWebView2Environment.CreateWithOptionsAsync(null, AppPaths.WebViewDataDir, options);
            await _webView.EnsureCoreWebView2Async(env);
            var core = _webView.CoreWebView2;

            var devUrl = Environment.GetEnvironmentVariable("LANDSCAPELOGICS_DEV_URL");
            core.Settings.AreDevToolsEnabled = devUrl != null || Environment.GetEnvironmentVariable("LANDSCAPELOGICS_DEVTOOLS") == "1";
            core.Settings.IsStatusBarEnabled = false;
            core.Settings.IsZoomControlEnabled = false;
            core.Settings.AreBrowserAcceleratorKeysEnabled = devUrl != null;
            core.Settings.IsPasswordAutosaveEnabled = false;
            core.Settings.IsGeneralAutofillEnabled = false;

            core.SetVirtualHostNameToFolderMapping(AppHost, AppPaths.WebDir, CoreWebView2HostResourceAccessKind.Allow);
            _bridge = new HostBridge(this, core);
            core.WebMessageReceived += (_, e) => _bridge.OnMessage(e.WebMessageAsJson);
            core.NewWindowRequested += (_, e) =>
            {
                // Links that open a new window (help pages, a homeowner's proposal link) go to the default browser.
                e.Handled = true;
                Services.Shell.OpenUrl(e.Uri);
            };
            core.NavigationStarting += (_, e) =>
            {
                if (!IsAppUrl(e.Uri, devUrl))
                {
                    e.Cancel = true;
                    Services.Shell.OpenUrl(e.Uri);
                }
            };
            core.ContextMenuRequested += (_, e) =>
            {
                // Studio draws its own context menus; keep Windows' menu (cut, copy, paste) for text fields only.
                if (!e.ContextMenuTarget.IsEditable && devUrl == null) e.Handled = true;
            };
            core.ProcessFailed += (_, e) =>
            {
                Log.Error($"WebView2 process failed: {e.ProcessFailedKind} {e.Reason}");
                if (e.ProcessFailedKind is CoreWebView2ProcessFailedKind.BrowserProcessExited
                    or CoreWebView2ProcessFailedKind.RenderProcessExited
                    or CoreWebView2ProcessFailedKind.RenderProcessUnresponsive)
                {
                    _pageReady = false;
                    _bridge?.FailPendingPageCalls();
                    SetHomeVisible(false);
                    ShowInfo(InfoBarSeverity.Error, "The design view stopped",
                        "Your work is saved as you go. Reload to carry on.", "Reload", () => core.Reload());
                }
            };
            core.NavigationCompleted += (_, e) =>
            {
                if (!e.IsSuccess) Log.Error($"Navigation failed: {e.WebErrorStatus}");
                _loading.Visibility = Visibility.Collapsed;
            };

            if (devUrl == null && !File.Exists(Path.Combine(AppPaths.WebDir, "index.html")))
            {
                _loading.Visibility = Visibility.Collapsed;
                ShowInfo(InfoBarSeverity.Error, "Landscape Logics' design files are missing",
                    "Reinstall Landscape Logics, or build the page with `npm run build -w @landscapelogics/winui` before building the app.", null, null);
                return;
            }
            core.Navigate(devUrl ?? $"http://{AppHost}/index.html");
        }
        catch (Exception ex)
        {
            Log.Error("WebView2 startup failed", ex);
            _loading.Visibility = Visibility.Collapsed;
            ShowInfo(InfoBarSeverity.Error, "Landscape Logics couldn't start its design view", ex.Message, null, null);
        }
    }

    private static bool WebViewRuntimeInstalled()
    {
        try { return !string.IsNullOrEmpty(CoreWebView2Environment.GetAvailableBrowserVersionString()); }
        catch { return false; }
    }

    private static bool IsAppUrl(string uri, string? devUrl)
    {
        if (uri.StartsWith("about:", StringComparison.OrdinalIgnoreCase)
            || uri.StartsWith("data:", StringComparison.OrdinalIgnoreCase)
            || uri.StartsWith("blob:", StringComparison.OrdinalIgnoreCase)) return true;
        if (devUrl != null && uri.StartsWith(devUrl, StringComparison.OrdinalIgnoreCase)) return true;
        return Uri.TryCreate(uri, UriKind.Absolute, out var u) && string.Equals(u.Host, AppHost, StringComparison.OrdinalIgnoreCase);
    }

    private void ShowWebViewMissing()
    {
        _loading.Visibility = Visibility.Collapsed;
        ShowInfo(InfoBarSeverity.Error, "Microsoft Edge WebView2 is needed",
            "Landscape Logics' 3D design view runs on WebView2, which comes with Windows 11. Install it, then reopen Landscape Logics.",
            "Get WebView2", () => Services.Shell.OpenUrl("https://developer.microsoft.com/microsoft-edge/webview2/"));
    }

    internal void ShowInfo(InfoBarSeverity severity, string title, string message, string? actionLabel, Action? action)
    {
        _infoBar.Severity = severity;
        _infoBar.Title = title;
        _infoBar.Message = message;
        if (actionLabel != null && action != null)
        {
            var b = new Button { Content = actionLabel };
            b.Click += (_, _) =>
            {
                _infoBar.IsOpen = false;
                action();
            };
            _infoBar.ActionButton = b;
        }
        else _infoBar.ActionButton = null;
        _infoBar.IsOpen = true;
    }

    // ------------------------------------------------------------------ messages from the page

    /// <summary>The page finished starting: hand it any file that was opened before it was ready.</summary>
    internal void OnPageReady()
    {
        _pageReady = true;
        _loading.Visibility = Visibility.Collapsed;
        if (_lastState != null) OnMenuState(_lastState);
        if (_pendingOpenPath != null)
        {
            var p = _pendingOpenPath;
            _pendingOpenPath = null;
            OpenFileInPage(p);
        }
    }

    private JsonObject? _lastState;

    internal void OnMenuState(JsonObject state)
    {
        _lastState = state;
        _menus.Apply(state);
        _planLayers.Apply(state);
        var webTheme = state["webTheme"]?.GetValue<string>();
        var legacyTheme = state["theme"]?.GetValue<string>();
        if (webTheme != null || legacyTheme != null) ApplyTheme(webTheme, legacyTheme);

        // The native Home shows while Studio is on its Home screen, unless the sign-in screen, a Studio dialog,
        // Property Capture or the walkthrough needs the page, or the person picked Studio's own Home.
        bool B(string key) => state[key] is JsonValue v && v.TryGetValue<bool>(out var b) && b;
        var onHome = state["screen"]?.GetValue<string>() == "home";
        if (!onHome) _studioHome = false;
        var showHome = _pageReady && onHome && !_studioHome && !B("accountGate") && !B("overlay");
        SetHomeVisible(showHome);
        _home.ApplyState(state, showHome);
    }

    /// <summary>A Field visit arrived or was opened: reload Home's cards (their blue "New" dots) if Home is showing.</summary>
    internal void OnHomeRefresh()
    {
        if (_homeShown) _ = _home.RefreshProjectsAsync();
    }

    private void SetHomeVisible(bool show)
    {
        if (show == _homeShown) return;
        _homeShown = show;
        _home.Visibility = show ? Visibility.Visible : Visibility.Collapsed;
        _editorArea.Visibility = show ? Visibility.Collapsed : Visibility.Visible;
        if (show) _ = _home.RefreshProjectsAsync();
        else _webView.Focus(FocusState.Programmatic);
    }

    /// <summary>Studio's own Home, for the client pipeline, Leads and Field visits, which aren't native yet.</summary>
    internal void ShowStudioHome()
    {
        _studioHome = true;
        SetHomeVisible(false);
    }

    // ------------------------------------------------------------------ Property Capture window

    internal CaptureWindow? Capture { get; private set; }

    /// <summary>Opens (or brings back) the Property Capture window.</summary>
    internal void OpenCaptureWindow()
    {
        if (!_pageReady)
        {
            ShowInfo(InfoBarSeverity.Informational, "Landscape Logics is still starting", "Try that again in a moment.", null, null);
            return;
        }
        if (Capture == null)
        {
            Capture = new CaptureWindow(this, () => _bridge);
            Capture.Closed += (_, _) => Capture = null;
        }
        Capture.Present(null);
    }

    internal void OnCaptureDone(JsonObject done)
    {
        if (Capture != null) Capture.OnDone(done);
    }

    /// <summary>A capture finished while Landscape Logics' main window was minimized or behind.</summary>
    internal void NotifyCaptureFinished(string address) =>
        ShowInfo(InfoBarSeverity.Success, "Property capture finished", address, "Show", OpenCaptureWindow);

    /// <summary>Runs a menu command (also used by the native Home's buttons).</summary>
    internal void RunCommand(string id) => RunMenuCommand(id);

    /// <summary>Opens a design file from disk in Studio.</summary>
    internal void OpenFile(string path) => OpenFileInPage(path);

    internal void SetProjectTitle(string title)
    {
        _projectTitle = string.IsNullOrWhiteSpace(title) ? "Landscape Logics" : title;
        Title = _projectTitle;
        _titleText.Text = _projectTitle;
    }

    internal void CloseNow()
    {
        _allowClose = true;
        _closeWatchdog?.Stop();
        SaveWindowSize();
        DispatcherQueue.TryEnqueue(Close);
    }

    /// <summary>Studio showed its "Save changes?" dialog, so the window stays open: stop waiting for an answer.</summary>
    internal void CloseWasBlocked() => _closeWatchdog?.Stop();

    internal void PostEvent(string name, JsonNode? payload) => _bridge?.PostEvent(name, payload);

    // ------------------------------------------------------------------ closing

    // The close button and Alt+F4 raise AppWindow.Closing; File → Exit comes through RequestClose. Either way Studio
    // is asked first, so it can save, or show its Save / Don't Save dialog if saving failed.
    private void OnClosing(AppWindow sender, AppWindowClosingEventArgs args)
    {
        if (_allowClose || !_pageReady || _bridge == null)
        {
            SaveWindowSize();
            return;
        }
        args.Cancel = true;
        AskPageToClose();
    }

    private void RequestClose()
    {
        if (_allowClose || !_pageReady || _bridge == null) CloseNow();
        else AskPageToClose();
    }

    private void AskPageToClose()
    {
        _bridge?.PostEvent("close-requested", null);
        _closeWatchdog?.Stop();
        _closeWatchdog = new DispatcherQueueTimerHandle(DispatcherQueue, TimeSpan.FromSeconds(6), () => _ = AskCloseUnresponsiveAsync());
    }

    private async Task AskCloseUnresponsiveAsync()
    {
        var dialog = new ContentDialog
        {
            XamlRoot = _root.XamlRoot,
            Title = "Landscape Logics isn't responding",
            Content = "The design view didn't answer. Close Landscape Logics anyway? Changes from the last few seconds may not be saved.",
            PrimaryButtonText = "Close anyway",
            CloseButtonText = "Keep waiting",
            DefaultButton = ContentDialogButton.Close,
        };
        if (await dialog.ShowAsync() == ContentDialogResult.Primary) CloseNow();
    }

    // ------------------------------------------------------------------ menus

    private void RunMenuCommand(string id)
    {
        switch (id)
        {
            case "file.exit":
                RequestClose();
                return;
            case "help.about":
                _ = ShowAboutAsync();
                return;
            case "help.log":
                Services.Shell.OpenInExplorer(Path.Combine(AppPaths.DataDir, "landscapelogics.log"));
                return;
            case "help.appCheckToken":
                if (_pageReady) _ = CopyAppCheckTokenAsync();
                else ShowInfo(InfoBarSeverity.Warning, "Design view still loading",
                    "The App Check token lives in the design view. Try Help → Copy App Check token again once it has loaded.", null, null);
                return;
            case "help.reload":
                _pageReady = false;
                _bridge?.FailPendingPageCalls();
                SetHomeVisible(false);
                _webView.CoreWebView2?.Reload();
                return;
            case "file.home" when _studioHome && _pageReady:
                _studioHome = false;
                SetHomeVisible(true);
                _home.ShowProjects();
                return;
            case "file.capture":
            case "file.capture.show":
                OpenCaptureWindow();
                return;
            case "file.recent.clear":
                Services.RecentFiles.Clear();
                _menus.RefreshRecent();
                return;
        }
        if (id.StartsWith("file.recent:", StringComparison.Ordinal))
        {
            OpenFileInPage(id["file.recent:".Length..]);
            return;
        }
        if (!_pageReady)
        {
            ShowInfo(InfoBarSeverity.Informational, "Landscape Logics is still starting", "Try that again in a moment.", null, null);
            return;
        }
        _bridge?.PostEvent("command", new JsonObject { ["id"] = id });
    }

    /// <summary>
    /// Help → Copy App Check token for this PC. Studio makes this install's App Check debug token on first use and keeps
    /// it in the WebView's storage (packages/studio/src/cloud/appCheckToken.ts); an admin registers it in the Firebase
    /// console so the Cloud Functions accept this PC once App Check is enforced. The token is a secret: it goes to the
    /// clipboard only (kept out of clipboard history and the cloud clipboard), never to the log or the screen.
    /// </summary>
    private async Task CopyAppCheckTokenAsync()
    {
        try
        {
            var token = (await _bridge!.CallPageAsync("appCheckDebugToken"))?.GetValue<string>();
            if (string.IsNullOrWhiteSpace(token)) throw new UserFacingException("This install has no App Check token yet. Reload the design view and try again.");
            var data = new DataPackage();
            data.SetText(token);
            Clipboard.SetContentWithOptions(data, new ClipboardContentOptions { IsAllowedInHistory = false, IsRoamable = false });
            ShowInfo(InfoBarSeverity.Success, "App Check token copied",
                "In the Firebase console (landscape-logics), open App Check → Apps → the web app → Manage debug tokens and add it. Treat it like a password.",
                null, null);
        }
        catch (Exception e)
        {
            // Neither message contains the token.
            ShowInfo(InfoBarSeverity.Error, "Couldn't copy the App Check token",
                e is UserFacingException ? e.Message : "Reload the design view and try again.", null, null);
        }
    }

    /// <summary>Tools → Add Landscape Logics to Claude Desktop: writes the connector into Claude's config file.</summary>
    internal Services.ClaudeDesktop.Outcome AddToClaudeDesktop()
    {
        var outcome = Services.ClaudeDesktop.AddConnector();
        ShowInfo(outcome.Ok ? InfoBarSeverity.Success : InfoBarSeverity.Error,
            outcome.Ok ? "Added to Claude Desktop" : "Couldn't add Landscape Logics to Claude Desktop",
            outcome.Message,
            outcome.Files.Count > 0 ? "Show config file" : null,
            outcome.Files.Count > 0 ? () => Services.Shell.OpenInExplorer(outcome.Files[0]) : null);
        return outcome;
    }

    private async Task ShowAboutAsync()
    {
        string webView;
        try { webView = CoreWebView2Environment.GetAvailableBrowserVersionString(); }
        catch { webView = "not installed"; }
        var text = new StackPanel { Spacing = 6 };
        text.Children.Add(new TextBlock { Text = $"Landscape Logics for Windows {AppPaths.Version}", Style = (Style)Application.Current.Resources["BodyStrongTextBlockStyle"] });
        text.Children.Add(new TextBlock { Text = "3D landscape and outdoor living design.", TextWrapping = TextWrapping.Wrap });
        text.Children.Add(new TextBlock
        {
            Text = $"Native WinUI 3 app (Windows App SDK, .NET {Environment.Version.ToString(2)}). The 3D design surface is Landscape Logics Studio running in Microsoft Edge WebView2 {webView}.",
            TextWrapping = TextWrapping.Wrap,
            Opacity = 0.75,
        });
        text.Children.Add(new TextBlock { Text = "Designs open in Landscape Logics on the web, Mac and Windows.", TextWrapping = TextWrapping.Wrap, Opacity = 0.75 });
        var dialog = new ContentDialog
        {
            XamlRoot = _root.XamlRoot,
            Title = "About Landscape Logics",
            Content = text,
            CloseButtonText = "OK",
            DefaultButton = ContentDialogButton.Close,
        };
        await dialog.ShowAsync();
    }

    // ------------------------------------------------------------------ opening files

    /// <summary>A file opened from Explorer while Landscape Logics was already running, or from File → Open Recent.</summary>
    internal void BringToFrontAndOpen(string? path)
    {
        if (AppWindow.Presenter is OverlappedPresenter p && p.State == OverlappedPresenterState.Minimized) p.Restore();
        Activate();
        if (path != null) OpenFileInPage(path);
    }

    private void OpenFileInPage(string path)
    {
        if (!_pageReady)
        {
            _pendingOpenPath = path;
            return;
        }
        try
        {
            var text = File.ReadAllText(path);
            Services.RecentFiles.Add(path);
            _menus.RefreshRecent();
            _bridge?.PostEvent("open-file", new JsonObject { ["path"] = path, ["text"] = text });
        }
        catch (Exception ex)
        {
            Services.RecentFiles.Remove(path);
            _menus.RefreshRecent();
            ShowInfo(InfoBarSeverity.Error, "Couldn't open that design", ex.Message, null, null);
        }
    }

    internal void OnRecentFilesChanged() => _menus.RefreshRecent();

    // ------------------------------------------------------------------ look

    private string _theme = "";
    internal NativeTheme CurrentTheme => NativeThemes.Current;

    private void ApplyTheme(string? webTheme, string? legacyTheme)
    {
        var id = NativeThemes.Resolve(webTheme, legacyTheme);
        if (id == _theme) return;
        try
        {
            ApplyThemeCore(id);
        }
        catch (Exception e)
        {
            // A theme must never stop Landscape Logics from starting: log it and fall back to the default theme.
            Log.Error($"Applying the {id} theme failed", e);
            if (id == "dark") return;
            try { ApplyThemeCore("dark"); }
            catch (Exception fallback) { Log.Error("Applying the default theme failed", fallback); }
        }
    }

    private void ApplyThemeCore(string id)
    {
        _theme = id;
        var theme = NativeThemes.Apply(id);
        _root.RequestedTheme = theme.RequestedTheme;
        _titleText.Foreground = NativeThemes.Foreground;
        _editorArea.Background = NativeThemes.Background;
        var tb = AppWindow.TitleBar;
        var fg = theme.Foreground;
        tb.ButtonBackgroundColor = Colors.Transparent;
        tb.ButtonInactiveBackgroundColor = Colors.Transparent;
        tb.ButtonForegroundColor = fg;
        tb.ButtonHoverForegroundColor = fg;
        tb.ButtonHoverBackgroundColor = NativeThemes.Alpha(fg, 0x18);
        tb.ButtonPressedBackgroundColor = NativeThemes.Alpha(fg, 0x30);
        tb.ButtonInactiveForegroundColor = NativeThemes.Alpha(fg, 0x88);
        _webView.DefaultBackgroundColor = theme.Background;
        _home.ApplyTheme(theme);
        Capture?.ApplyTheme(theme);
    }

    private void UpdateCaptionInset()
    {
        var scale = _root.XamlRoot?.RasterizationScale ?? 1.0;
        var inset = AppWindow.TitleBar.RightInset / scale;
        if (inset > 0) _captionColumn.Width = new GridLength(inset);
    }

    private void RestoreWindowSize()
    {
        var s = Services.Settings.Load();
        var width = s.WindowWidth is > 600 ? s.WindowWidth.Value : 1440;
        var height = s.WindowHeight is > 400 ? s.WindowHeight.Value : 900;
        var area = DisplayArea.GetFromWindowId(AppWindow.Id, DisplayAreaFallback.Primary).WorkArea;
        width = Math.Min(width, area.Width);
        height = Math.Min(height, area.Height);
        AppWindow.Resize(new Windows.Graphics.SizeInt32(width, height));
        AppWindow.Move(new Windows.Graphics.PointInt32(area.X + (area.Width - width) / 2, area.Y + (area.Height - height) / 2));
        if (AppWindow.Presenter is OverlappedPresenter p)
        {
            p.PreferredMinimumWidth = 960;
            p.PreferredMinimumHeight = 640;
            if (s.Maximized) p.Maximize();
        }
    }

    private void SaveWindowSize()
    {
        try
        {
            var s = Services.Settings.Load();
            var maximized = AppWindow.Presenter is OverlappedPresenter { State: OverlappedPresenterState.Maximized };
            s.Maximized = maximized;
            if (!maximized)
            {
                s.WindowWidth = AppWindow.Size.Width;
                s.WindowHeight = AppWindow.Size.Height;
            }
            Services.Settings.Save(s);
        }
        catch (Exception ex)
        {
            Log.Error("Saving the window size failed", ex);
        }
    }
}

/// <summary>A one-shot timer on the UI thread.</summary>
internal sealed class DispatcherQueueTimerHandle
{
    private readonly Microsoft.UI.Dispatching.DispatcherQueueTimer _timer;

    public DispatcherQueueTimerHandle(Microsoft.UI.Dispatching.DispatcherQueue queue, TimeSpan after, Action action)
    {
        _timer = queue.CreateTimer();
        _timer.Interval = after;
        _timer.IsRepeating = false;
        _timer.Tick += (_, _) =>
        {
            _timer.Stop();
            action();
        };
        _timer.Start();
    }

    public void Stop() => _timer.Stop();
}
