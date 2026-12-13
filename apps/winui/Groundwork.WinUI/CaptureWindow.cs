using System.Text.Json.Nodes;
using Microsoft.UI;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using Microsoft.UI.Xaml.Shapes;
using Groundwork.Services;
using Windows.ApplicationModel.DataTransfer;
using Windows.Foundation;
using Windows.UI;

namespace Groundwork;

/// <summary>
/// Property Capture in its own window, so it keeps going while you design: find the address, pick the house on the
/// aerial (building outlines, house numbers, lot lines), choose what to collect, and watch it come in. The capture
/// itself runs in the shared Studio code (apps/winui/captureBridge.ts), so it writes exactly what the web, Mac and
/// Tauri builds write: an "&lt;address&gt;.groundwork" folder with context.md, metadata.json and the design.
/// </summary>
internal sealed class CaptureWindow : Window
{
    private readonly MainWindow _main;
    private readonly Func<HostBridge?> _bridge;
    private readonly Grid _root = new() { RequestedTheme = ElementTheme.Dark, Background = NativeThemes.Background };

    // Setup
    private readonly StackPanel _setup = new() { Spacing = 14 };
    private readonly AutoSuggestBox _address = new() { PlaceholderText = "Street address, city, state or ZIP (or lat, lon)", QueryIcon = new SymbolIcon(Symbol.Find) };
    private readonly TextBlock _searchError = new() { Foreground = NativeThemes.Danger, TextWrapping = TextWrapping.Wrap, Visibility = Visibility.Collapsed };
    private readonly ProgressBar _searching = new() { IsIndeterminate = true, Visibility = Visibility.Collapsed };
    private readonly ListView _matches = new() { SelectionMode = ListViewSelectionMode.Single, MaxHeight = 150, Visibility = Visibility.Collapsed };
    private readonly Grid _mapBox = new() { Width = 600, Height = 300, CornerRadius = new CornerRadius(8), Background = NativeThemes.Surface2, HorizontalAlignment = HorizontalAlignment.Left };
    private readonly Canvas _map = new() { Width = 600, Height = 300 };
    private readonly ProgressRing _mapLoading = new() { IsActive = false, Width = 28, Height = 28 };
    private readonly TextBlock _mapNote = new() { TextWrapping = TextWrapping.Wrap, Opacity = 0.85 };
    private readonly TextBlock _mapCredit = new() { FontSize = 10, Foreground = new SolidColorBrush(Colors.White), HorizontalAlignment = HorizontalAlignment.Right, VerticalAlignment = VerticalAlignment.Bottom, Margin = new Thickness(0, 0, 6, 3) };
    private readonly HyperlinkButton _resetPick = new() { Content = "Use the address point", Visibility = Visibility.Collapsed };
    private readonly StackPanel _mapSection = new() { Spacing = 6, Visibility = Visibility.Collapsed };
    private readonly RadioButtons _coverage = new() { MaxColumns = 3, Header = "Coverage" };
    private readonly CheckBox _siteInfo = Check("Site and records: USA Structures and OSM outline, county parcel, 3DEP 1 m slope", true);
    private readonly CheckBox _lidar = Check("USGS LiDAR (US): roof heights and planes, trees, .ply point cloud and 1 m .obj mesh (sets up Python once)", false);
    private readonly CheckBox _aerial = Check("Esri aerials: top-down, annotated (outlines, lot, scale), close-up", true);
    private readonly CheckBox _usgsAerial = Check("USGS aerial: public-domain US orthoimagery", true);
    private readonly CheckBox _osmMap = Check("Street map: 300 m OpenStreetMap context map", true);
    private readonly CheckBox _streetView = Check("Google Street View (uses your API key)", false);
    private readonly CheckBox _googleSatellite = Check("Google Static Satellite, zoom 19 (uses your API key)", false);
    private readonly CheckBox _google3d = Check("Google 3D views: Photorealistic 3D Tiles around the lot, landscape first (uses your API key)", false);
    private readonly PasswordBox _googleKey = new() { Header = "Google API key", PlaceholderText = "Street View Static, Maps Static and Map Tiles APIs" };
    private readonly TextBox _folder = new() { IsReadOnly = true, Header = "Save to" };
    private readonly Button _start = new() { Content = "Capture property" };

    // Running and finished
    private readonly StackPanel _progress = new() { Spacing = 12, Visibility = Visibility.Collapsed };
    private readonly TextBlock _progressTitle = new();
    private readonly ProgressBar _bar = new() { Minimum = 0, Maximum = 100 };
    private readonly TextBlock _status = new() { TextWrapping = TextWrapping.Wrap, Opacity = 0.85 };
    private readonly TextBlock _background = new() { TextWrapping = TextWrapping.Wrap, Opacity = 0.7, Visibility = Visibility.Collapsed };
    private readonly InfoBar _result = new() { IsClosable = false, IsOpen = false };
    private readonly InfoBar _health = new() { IsClosable = false, IsOpen = false };
    private readonly GridView _thumbs = new() { SelectionMode = ListViewSelectionMode.None, MaxHeight = 360 };
    private readonly StackPanel _runningButtons = new() { Orientation = Orientation.Horizontal, Spacing = 8 };
    private readonly StackPanel _finishedButtons = new() { Orientation = Orientation.Horizontal, Spacing = 8 };
    private readonly StackPanel _finishedButtons2 = new() { Orientation = Orientation.Horizontal, Spacing = 8 };
    private readonly Button _openDesign = new() { Content = "Open the design" };

    private bool _builtInKey;
    private bool _running;
    private bool _closing;
    private string? _outputFolder;
    private JsonObject? _selectedMatch;
    private JsonObject? _pick;
    private string? _pendingKey;
    private CancellationTokenSource? _suggestDelay;
    private int _mapVersion;
    private JsonObject? _lastMapModel;

    public bool Running => _running;

    public CaptureWindow(MainWindow main, Func<HostBridge?> bridge)
    {
        _main = main;
        _bridge = bridge;
        Title = "Capture Property from Address";
        SystemBackdrop = new MicaBackdrop();
        var icon = System.IO.Path.Combine(AppPaths.ExeDir, "Assets", "icon.ico");
        if (File.Exists(icon)) AppWindow.SetIcon(icon);
        AppWindow.Resize(new Windows.Graphics.SizeInt32(780, 900));
        if (AppWindow.Presenter is OverlappedPresenter p)
        {
            p.PreferredMinimumWidth = 700;
            p.PreferredMinimumHeight = 560;
        }

        BuildSetup();
        BuildProgress();
        var stack = new StackPanel { Padding = new Thickness(28, 20, 28, 28), Spacing = 16 };
        stack.Children.Add(new TextBlock { Text = "Capture Property from Address", Style = Res("TitleTextBlockStyle") });
        stack.Children.Add(new TextBlock
        {
            Text = "Collects public aerials, building outlines, the county parcel, terrain and (with a key) Street View and Google 3D into a folder, with a Landscape Logics design to start from.",
            TextWrapping = TextWrapping.Wrap,
            Opacity = 0.75,
        });
        stack.Children.Add(_setup);
        stack.Children.Add(_progress);
        _root.Children.Add(new ScrollViewer { Content = stack });
        Content = _root;
        ApplyTheme(_main.CurrentTheme);

        AppWindow.Closing += OnClosing;
        _ = LoadDefaultsAsync();
    }

    // ------------------------------------------------------------------ setup

    private void BuildSetup()
    {
        var search = new Grid { ColumnSpacing = 8 };
        search.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        search.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        _address.Header = "Property address";
        _address.TextChanged += OnAddressTextChanged;
        _address.SuggestionChosen += (_, e) =>
        {
            if (e.SelectedItem is Suggestion s) _pendingKey = s.Key;
        };
        _address.QuerySubmitted += (box, e) =>
        {
            var key = e.ChosenSuggestion is Suggestion s ? s.Key : _pendingKey;
            var text = e.ChosenSuggestion is Suggestion s2 ? s2.Label : e.QueryText;
            _address.Text = text;
            _ = SearchAsync(text, key);
        };
        search.Children.Add(_address);
        var go = new Button { Content = "Search", VerticalAlignment = VerticalAlignment.Bottom, Style = Res("AccentButtonStyle") };
        go.Click += (_, _) => _ = SearchAsync(_address.Text, null);
        Grid.SetColumn(go, 1);
        search.Children.Add(go);
        _setup.Children.Add(search);
        _setup.Children.Add(_searching);
        _setup.Children.Add(_searchError);

        _matches.SelectionChanged += (_, _) =>
        {
            if (_matches.SelectedItem is ListViewItem { Tag: JsonObject m } && !ReferenceEquals(m, _selectedMatch))
            {
                _selectedMatch = m;
                _pick = null;
                _ = LoadMapAsync();
            }
            _start.IsEnabled = _selectedMatch != null;
        };
        _setup.Children.Add(_matches);

        _map.Tapped += (sender, e) => _ = PickAsync(e.GetPosition(_map));
        _mapBox.Children.Add(_map);
        _mapBox.Children.Add(_mapCredit);
        _mapBox.Children.Add(_mapLoading);
        _mapSection.Children.Add(new TextBlock { Text = "Click the house to capture", Style = Res("BodyStrongTextBlockStyle") });
        _mapSection.Children.Add(_mapBox);
        var noteRow = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 };
        _mapNote.MaxWidth = 470;
        noteRow.Children.Add(_mapNote);
        _resetPick.Click += (_, _) =>
        {
            _pick = null;
            _ = LoadMapAsync();
        };
        noteRow.Children.Add(_resetPick);
        _mapSection.Children.Add(noteRow);
        _setup.Children.Add(_mapSection);

        foreach (var c in new[] { "Quick", "Standard", "Detailed" }) _coverage.Items.Add(c);
        _coverage.SelectedIndex = 1;
        _setup.Children.Add(_coverage);
        var options = new StackPanel { Spacing = 2 };
        options.Children.Add(new TextBlock { Text = "Collect", Style = Res("BodyStrongTextBlockStyle"), Margin = new Thickness(0, 0, 0, 4) });
        foreach (var c in new[] { _siteInfo, _lidar, _aerial, _usgsAerial, _osmMap, _streetView, _googleSatellite, _google3d })
        {
            c.Checked += (_, _) => UpdateKeyVisibility();
            c.Unchecked += (_, _) => UpdateKeyVisibility();
            options.Children.Add(c);
        }
        _setup.Children.Add(options);
        _setup.Children.Add(_googleKey);

        var folderRow = new Grid { ColumnSpacing = 8 };
        folderRow.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        folderRow.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        folderRow.Children.Add(_folder);
        var choose = new Button { Content = "Choose…", VerticalAlignment = VerticalAlignment.Bottom };
        choose.Click += async (_, _) =>
        {
            var picked = await Dialogs.PickFolderAsync(this);
            if (picked != null) _folder.Text = picked;
        };
        Grid.SetColumn(choose, 1);
        folderRow.Children.Add(choose);
        _setup.Children.Add(folderRow);

        var buttons = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8, HorizontalAlignment = HorizontalAlignment.Right };
        var close = new Button { Content = "Close" };
        close.Click += (_, _) => Close();
        _start.Style = Res("AccentButtonStyle");
        _start.IsEnabled = false;
        _start.Click += (_, _) => _ = StartAsync();
        buttons.Children.Add(close);
        buttons.Children.Add(_start);
        _setup.Children.Add(buttons);
    }

    private async Task LoadDefaultsAsync()
    {
        try
        {
            var d = await Call("captureDefaults") as JsonObject;
            if (d == null) return;
            _builtInKey = B(d, "builtInKey");
            _googleKey.Password = S(d, "googleKey") ?? "";
            var hasKey = _builtInKey || _googleKey.Password.Length > 0;
            _streetView.IsChecked = hasKey;
            _google3d.IsChecked = hasKey;
            // On whenever there is a key: it was only on for a built-in key, so typed-key captures had no Google aerial.
            _googleSatellite.IsChecked = hasKey;
            _folder.Text = S(d, "folder") ?? AppPaths.CapturesDir;
            var address = S(d, "address");
            if (!string.IsNullOrWhiteSpace(address) && string.IsNullOrEmpty(_address.Text)) _address.Text = address;
            UpdateKeyVisibility();
        }
        catch (Exception e)
        {
            Log.Error("Loading capture defaults failed", e);
        }
    }

    private void UpdateKeyVisibility()
    {
        var needsKey = _streetView.IsChecked == true || _googleSatellite.IsChecked == true || _google3d.IsChecked == true;
        _googleKey.Visibility = !_builtInKey && needsKey ? Visibility.Visible : Visibility.Collapsed;
    }

    private void OnAddressTextChanged(AutoSuggestBox sender, AutoSuggestBoxTextChangedEventArgs args)
    {
        if (args.Reason != AutoSuggestionBoxTextChangeReason.UserInput) return;
        _pendingKey = null;
        _searchError.Visibility = Visibility.Collapsed;
        _suggestDelay?.Cancel();
        var cts = _suggestDelay = new CancellationTokenSource();
        var text = sender.Text;
        _ = Task.Run(async () =>
        {
            try { await Task.Delay(350, cts.Token); }
            catch (OperationCanceledException) { return; }
            DispatcherQueue.TryEnqueue(async () =>
            {
                if (cts.IsCancellationRequested) return;
                try
                {
                    var list = await Call("captureSuggest", new JsonObject { ["text"] = text }) as JsonArray;
                    if (cts.IsCancellationRequested) return;
                    sender.ItemsSource = list?.OfType<JsonObject>().Select(s => new Suggestion(S(s, "label") ?? "", S(s, "detail"), S(s, "key"))).ToList();
                }
                catch (Exception e)
                {
                    Log.Error("Address suggestions failed", e);
                }
            });
        });
    }

    private async Task SearchAsync(string text, string? key)
    {
        if (string.IsNullOrWhiteSpace(text)) return;
        _suggestDelay?.Cancel();
        _searching.Visibility = Visibility.Visible;
        _searchError.Visibility = Visibility.Collapsed;
        _matches.Items.Clear();
        _matches.Visibility = Visibility.Collapsed;
        _mapSection.Visibility = Visibility.Collapsed;
        _selectedMatch = null;
        _pick = null;
        _start.IsEnabled = false;
        try
        {
            var r = await Call("captureSearch", new JsonObject { ["text"] = text.Trim(), ["key"] = key }) as JsonObject;
            var matches = (r?["matches"] as JsonArray)?.OfType<JsonObject>().ToList() ?? new List<JsonObject>();
            var suggestions = (r?["suggestions"] as JsonArray)?.OfType<JsonObject>().ToList() ?? new List<JsonObject>();
            var error = r == null ? null : S(r, "error");
            if (matches.Count > 0)
            {
                foreach (var m in matches)
                {
                    var item = new ListViewItem
                    {
                        Tag = m,
                        Content = $"{S(m, "label")}   ({N(m, "lat"):0.0000}, {N(m, "lon"):0.0000})",
                    };
                    _matches.Items.Add(item);
                }
                _matches.Visibility = Visibility.Visible;
                _matches.SelectedIndex = 0;
            }
            else if (suggestions.Count > 0)
            {
                _address.ItemsSource = suggestions.Select(s => new Suggestion(S(s, "label") ?? "", null, S(s, "key"))).ToList();
                _address.Focus(FocusState.Programmatic);
                _address.IsSuggestionListOpen = true;
                ShowSearchError("Did you mean one of these?");
            }
            else if (error != null) ShowSearchError(error);
        }
        catch (Exception e)
        {
            ShowSearchError(e.Message);
        }
        finally
        {
            _searching.Visibility = Visibility.Collapsed;
        }
    }

    private void ShowSearchError(string text)
    {
        _searchError.Text = text;
        _searchError.Visibility = Visibility.Visible;
    }

    // ------------------------------------------------------------------ map

    private async Task LoadMapAsync()
    {
        if (_selectedMatch == null) return;
        var version = ++_mapVersion;
        _mapSection.Visibility = Visibility.Visible;
        _mapLoading.IsActive = true;
        _mapNote.Text = "Loading building outlines…";
        try
        {
            var model = await Call("captureMap", new JsonObject
            {
                ["lat"] = N(_selectedMatch, "lat"),
                ["lon"] = N(_selectedMatch, "lon"),
                ["address"] = AddressText(),
                ["pick"] = _pick?.DeepClone(),
            }, 60) as JsonObject;
            if (version == _mapVersion && model != null) DrawMap(model);
        }
        catch (Exception e)
        {
            if (version == _mapVersion) _mapNote.Text = "Couldn't load the map: " + e.Message;
        }
        finally
        {
            if (version == _mapVersion) _mapLoading.IsActive = false;
        }
    }

    private async Task PickAsync(Point at)
    {
        if (_selectedMatch == null || _running) return;
        var version = ++_mapVersion;
        try
        {
            var r = await Call("capturePick", new JsonObject
            {
                ["lat"] = N(_selectedMatch, "lat"),
                ["lon"] = N(_selectedMatch, "lon"),
                ["address"] = AddressText(),
                ["x"] = at.X,
                ["y"] = at.Y,
            }, 60) as JsonObject;
            if (version != _mapVersion || r == null) return;
            _pick = r["pick"]?.DeepClone() as JsonObject;
            if (r["map"] is JsonObject model) DrawMap(model);
        }
        catch (Exception e)
        {
            _mapNote.Text = "Couldn't pick that spot: " + e.Message;
        }
    }

    private void DrawMap(JsonObject m)
    {
        _lastMapModel = m;
        _map.Children.Clear();
        foreach (var t in (m["tiles"] as JsonArray)?.OfType<JsonObject>() ?? Enumerable.Empty<JsonObject>())
        {
            var url = S(t, "url");
            if (url == null) continue;
            var img = new Image { Width = 256, Height = 256, Source = new BitmapImage(new Uri(url)), IsHitTestVisible = false };
            Canvas.SetLeft(img, N(t, "left"));
            Canvas.SetTop(img, N(t, "top"));
            _map.Children.Add(img);
        }
        if (m["lot"] is JsonArray lot)
        {
            _map.Children.Add(new Polygon
            {
                Points = Points(lot),
                Stroke = new SolidColorBrush(NativeThemes.Alpha(NativeThemes.AccentBrightColor, 0xf2)),
                StrokeThickness = 2,
                StrokeDashArray = new DoubleCollection { 3.5, 2.5 },
                IsHitTestVisible = false,
            });
        }
        var buildings = (m["buildings"] as JsonArray)?.OfType<JsonObject>().ToList() ?? new List<JsonObject>();
        foreach (var b in buildings)
        {
            if (b["points"] is not JsonArray pts) continue;
            var on = B(b, "chosen");
            _map.Children.Add(new Polygon
            {
                Points = Points(pts),
                Fill = new SolidColorBrush(on ? NativeThemes.Alpha(NativeThemes.AccentColor, 0x73) : Color.FromArgb(0x1f, 0xff, 0xff, 0xff)),
                Stroke = new SolidColorBrush(on ? NativeThemes.AccentColor : Color.FromArgb(0xd9, 0xff, 0xff, 0xff)),
                StrokeThickness = on ? 2.5 : 1,
                IsHitTestVisible = false,
            });
        }
        foreach (var b in buildings)
        {
            var n = S(b, "number");
            if (n == null || b["center"] is not JsonArray c || c.Count < 2) continue;
            var badge = new Border
            {
                CornerRadius = new CornerRadius(8),
                Padding = new Thickness(5, 0, 5, 1),
                Background = NativeThemes.Overlay,
                Child = new TextBlock { Text = n, FontSize = 11, FontWeight = Microsoft.UI.Text.FontWeights.Bold, Foreground = new SolidColorBrush(Colors.White) },
                IsHitTestVisible = false,
            };
            var w = 7 * n.Length + 8;
            Canvas.SetLeft(badge, c[0]!.GetValue<double>() - w / 2.0);
            Canvas.SetTop(badge, c[1]!.GetValue<double>() - 8);
            _map.Children.Add(badge);
        }
        var picked = B(m, "picked");
        if (m["addressPoint"] is JsonArray ap && ap.Count >= 2)
            _map.Children.Add(Dot(ap, 4.5, picked ? Color.FromArgb(0x66, 0xff, 0xff, 0xff) : NativeThemes.DangerColor, Colors.White, 1.5));
        if (m["pickPoint"] is JsonArray pp && pp.Count >= 2)
            _map.Children.Add(Dot(pp, 6, NativeThemes.Alpha(NativeThemes.DangerColor, 0x80), NativeThemes.DangerColor, 2));
        _map.Background = new SolidColorBrush(Colors.Transparent); // so empty areas take clicks
        _mapNote.Text = S(m, "note") ?? "";
        _mapCredit.Text = S(m, "credit") ?? "";
        _resetPick.Visibility = picked ? Visibility.Visible : Visibility.Collapsed;
    }

    private static PointCollection Points(JsonArray pts)
    {
        var pc = new PointCollection();
        foreach (var p in pts.OfType<JsonArray>())
            if (p.Count >= 2) pc.Add(new Point(p[0]!.GetValue<double>(), p[1]!.GetValue<double>()));
        return pc;
    }

    private static Ellipse Dot(JsonArray at, double r, Color fill, Color stroke, double strokeWidth)
    {
        var e = new Ellipse { Width = r * 2, Height = r * 2, Fill = new SolidColorBrush(fill), Stroke = new SolidColorBrush(stroke), StrokeThickness = strokeWidth, IsHitTestVisible = false };
        Canvas.SetLeft(e, at[0]!.GetValue<double>() - r);
        Canvas.SetTop(e, at[1]!.GetValue<double>() - r);
        return e;
    }

    // ------------------------------------------------------------------ running

    private void BuildProgress()
    {
        _progressTitle.Style = Res("SubtitleTextBlockStyle");
        _progress.Children.Add(_progressTitle);
        _progress.Children.Add(_bar);
        _progress.Children.Add(_status);
        _progress.Children.Add(_background);
        _progress.Children.Add(_result);
        _progress.Children.Add(_health);

        var cancel = new Button { Content = "Cancel capture" };
        cancel.Click += (_, _) => _ = Call("captureCancel");
        var keepWorking = new Button { Content = "Keep working (minimize)" };
        keepWorking.Click += (_, _) =>
        {
            if (AppWindow.Presenter is OverlappedPresenter p) p.Minimize();
        };
        _runningButtons.Children.Add(cancel);
        _runningButtons.Children.Add(keepWorking);
        _progress.Children.Add(_runningButtons);

        _openDesign.Style = Res("AccentButtonStyle");
        _openDesign.Click += async (_, _) =>
        {
            if (await Try(() => Call("captureOpenDesign")))
            {
                _main.BringToFrontAndOpen(null);
                Close();
            }
        };
        _finishedButtons.Children.Add(_openDesign);
        _finishedButtons.Children.Add(ButtonFor("Load lot into the open design", async () =>
        {
            if (await Try(() => Call("captureLoadLot", null, 120))) _main.BringToFrontAndOpen(null);
        }));
        _finishedButtons.Children.Add(ButtonFor("Show folder", () =>
        {
            if (_outputFolder != null) Shell.OpenInExplorer(System.IO.Path.Combine(_outputFolder, "context.md"));
            return Task.CompletedTask;
        }));
        _finishedButtons2.Children.Add(ButtonFor("Copy survey prompt", () => CopyPromptAsync("survey")));
        _finishedButtons2.Children.Add(ButtonFor("Copy build prompt", () => CopyPromptAsync("build")));
        _finishedButtons2.Children.Add(ButtonFor("Open context.md", () =>
        {
            if (_outputFolder != null) Shell.OpenPath(System.IO.Path.Combine(_outputFolder, "context.md"));
            return Task.CompletedTask;
        }));
        _finishedButtons2.Children.Add(ButtonFor("Open capture log", () =>
        {
            if (_outputFolder != null) Shell.OpenPath(System.IO.Path.Combine(_outputFolder, "capture-log.md"));
            return Task.CompletedTask;
        }));
        _finishedButtons2.Children.Add(ButtonFor("New capture", () =>
        {
            ShowSetup();
            return Task.CompletedTask;
        }));
        _progress.Children.Add(_finishedButtons);
        _progress.Children.Add(_finishedButtons2);
        _progress.Children.Add(new TextBlock { Text = "Collected", Style = Res("BodyStrongTextBlockStyle") });
        _progress.Children.Add(_thumbs);
    }

    private async Task StartAsync()
    {
        if (_selectedMatch == null || _running) return;
        var options = new JsonObject
        {
            ["siteInfo"] = _siteInfo.IsChecked == true,
            ["lidar"] = _lidar.IsChecked == true,
            ["aerial"] = _aerial.IsChecked == true,
            ["usgsAerial"] = _usgsAerial.IsChecked == true,
            ["osmMap"] = _osmMap.IsChecked == true,
            ["streetView"] = _streetView.IsChecked == true,
            ["googleSatellite"] = _googleSatellite.IsChecked == true,
            ["google3d"] = _google3d.IsChecked == true,
            ["coverage"] = _coverage.SelectedIndex switch { 0 => "quick", 2 => "detailed", _ => "standard" },
        };
        _running = true;
        _outputFolder = null;
        _thumbs.Items.Clear();
        _setup.Visibility = Visibility.Collapsed;
        _progress.Visibility = Visibility.Visible;
        _progressTitle.Text = $"Capturing {AddressText()}";
        _bar.Value = 0;
        _bar.ShowError = false;
        _status.Text = "Starting…";
        _background.Visibility = Visibility.Collapsed;
        _result.IsOpen = false;
        _health.IsOpen = false;
        _runningButtons.Visibility = Visibility.Visible;
        _finishedButtons.Visibility = Visibility.Collapsed;
        _finishedButtons2.Visibility = Visibility.Collapsed;
        try
        {
            await Call("captureStart", new JsonObject
            {
                ["match"] = _selectedMatch.DeepClone(),
                ["address"] = AddressText(),
                ["options"] = options,
                ["googleKey"] = _googleKey.Password,
                ["folder"] = _folder.Text,
                ["pick"] = _pick?.DeepClone(),
            });
        }
        catch (Exception e)
        {
            OnDone(new JsonObject { ["outcome"] = "failed", ["error"] = e.Message });
        }
    }

    /// <summary>Progress from the page (CaptureEvent in propertyCapture.ts).</summary>
    public void OnEvent(JsonObject ev)
    {
        if (S(ev, "folder") is { } folder) _outputFolder = folder;
        if (ev["total"] != null)
        {
            var total = Math.Max(1, N(ev, "total"));
            var pct = Math.Min(100, Math.Round(N(ev, "done") / total * 100));
            _bar.Value = pct;
            _progressTitle.Text = $"Capturing {AddressText()} · {pct}%";
            Title = $"Capturing… {pct}%";
        }
        if (S(ev, "message") is { } msg) _status.Text = msg;
        if (S(ev, "background") is { } bg)
        {
            _background.Text = bg;
            _background.Visibility = Visibility.Visible;
        }
        if (S(ev, "previewDataUrl") is { } preview)
        {
            var box = new Border { Width = 132, Height = 88, CornerRadius = new CornerRadius(Math.Min(6, NativeThemes.Current.CardRadius)), Background = NativeThemes.Surface3 };
            ToolTipService.SetToolTip(box, S(ev, "file") ?? "");
            _ = Images.SetFromDataUrlAsync(box, preview, 264);
            _thumbs.Items.Insert(0, box);
            while (_thumbs.Items.Count > 48) _thumbs.Items.RemoveAt(_thumbs.Items.Count - 1);
        }
    }

    public void OnDone(JsonObject done)
    {
        _running = false;
        Title = "Capture Property from Address";
        _runningButtons.Visibility = Visibility.Collapsed;
        if (S(done, "folder") is { } folder) _outputFolder = folder;
        var outcome = S(done, "outcome");
        _finishedButtons2.Visibility = Visibility.Visible;
        if (outcome == "finished")
        {
            _bar.Value = 100;
            _progressTitle.Text = $"{AddressText()} is captured";
            var images = (int)N(done, "images");
            _status.Text = $"{images} images and the site data are in {_outputFolder}.";
            _finishedButtons.Visibility = Visibility.Visible;
            _openDesign.Visibility = B(done, "hasDesign") ? Visibility.Visible : Visibility.Collapsed;
            if (done["check"] is JsonObject check)
            {
                var verdict = S(check, "verdict");
                _result.Severity = verdict == "confirmed" ? InfoBarSeverity.Success : verdict == "mismatch" ? InfoBarSeverity.Warning : InfoBarSeverity.Informational;
                _result.Title = verdict == "confirmed" ? "Address confirmed" : verdict == "mismatch" ? "Check the address" : "Address not verified";
                _result.Message = S(check, "summary") ?? "";
                _result.IsOpen = true;
            }
            ShowHealth(done["health"] as JsonObject);
            if (!_main.Visible) _main.NotifyCaptureFinished(AddressText());
        }
        else
        {
            _bar.ShowError = outcome == "failed";
            _progressTitle.Text = outcome == "cancelled" ? "Capture cancelled" : "Capture failed";
            _status.Text = outcome == "cancelled"
                ? "What was collected before you cancelled is in the folder."
                : S(done, "error") ?? "Something went wrong.";
            _finishedButtons.Visibility = _outputFolder != null ? Visibility.Visible : Visibility.Collapsed;
            _openDesign.Visibility = Visibility.Collapsed;
        }
        if (_closing) Close();
    }

    private void ShowSetup()
    {
        _progress.Visibility = Visibility.Collapsed;
        _setup.Visibility = Visibility.Visible;
        _result.IsOpen = false;
        _health.IsOpen = false;
    }

    /// <summary>Capture health from capture-log.json (captureLog.ts healthHeadline): score and what was missed.</summary>
    private void ShowHealth(JsonObject? health)
    {
        if (health == null) return;
        var severity = S(health, "severity");
        _health.Severity = severity == "success" ? InfoBarSeverity.Success : severity == "warning" ? InfoBarSeverity.Warning : InfoBarSeverity.Error;
        _health.Title = S(health, "title") ?? "Capture health";
        var lines = (health["lines"] as JsonArray)?.Select(l => "• " + (l?.GetValue<string>() ?? "")).ToList() ?? new List<string>();
        lines.Add("Open capture log has every source, the full errors and how to fix them.");
        _health.Message = string.Join("\n", lines);
        _health.IsOpen = true;
    }

    private async Task CopyPromptAsync(string which)
    {
        try
        {
            var text = (await Call("capturePrompt", new JsonObject { ["which"] = which }))?.GetValue<string>() ?? "";
            var data = new DataPackage();
            data.SetText(text);
            Clipboard.SetContent(data);
            _result.Severity = InfoBarSeverity.Success;
            _result.Title = which == "build" ? "Build prompt copied" : "Survey prompt copied";
            _result.Message = "Paste it into Claude or ChatGPT connected to Landscape Logics.";
            _result.IsOpen = true;
        }
        catch (Exception e)
        {
            Fail(e.Message);
        }
    }

    // ------------------------------------------------------------------ window

    public void Present(string? address)
    {
        ApplyTheme(_main.CurrentTheme);
        if (!string.IsNullOrWhiteSpace(address) && !_running && string.IsNullOrEmpty(_address.Text)) _address.Text = address;
        if (AppWindow.Presenter is OverlappedPresenter p && p.State == OverlappedPresenterState.Minimized) p.Restore();
        Activate();
    }

    private async void OnClosing(AppWindow sender, AppWindowClosingEventArgs args)
    {
        if (!_running || _closing) return;
        args.Cancel = true;
        var dialog = new ContentDialog
        {
            XamlRoot = _root.XamlRoot,
            Title = "Stop the capture?",
            Content = "The capture is still running. What's collected so far stays in its folder.",
            PrimaryButtonText = "Stop and close",
            SecondaryButtonText = "Keep capturing",
            CloseButtonText = "Cancel",
            DefaultButton = ContentDialogButton.Secondary,
        };
        var r = await dialog.ShowAsync();
        if (r == ContentDialogResult.Primary)
        {
            _closing = true;
            await Try(() => Call("captureCancel"));
        }
        else if (r == ContentDialogResult.Secondary && AppWindow.Presenter is OverlappedPresenter p) p.Minimize();
    }

    /// <summary>Main window is closing: stop any capture and go.</summary>
    public void Shutdown()
    {
        _closing = true;
        if (_running) _ = Call("captureCancel");
        Close();
    }

    internal void ApplyTheme(NativeTheme theme)
    {
        _root.RequestedTheme = theme.RequestedTheme;
        _mapBox.CornerRadius = new CornerRadius(theme.CardRadius);
        var titleBar = AppWindow.TitleBar;
        titleBar.BackgroundColor = theme.Bar;
        titleBar.InactiveBackgroundColor = theme.Bar;
        titleBar.ForegroundColor = theme.Foreground;
        titleBar.InactiveForegroundColor = NativeThemes.Alpha(theme.Foreground, 0x88);
        titleBar.ButtonBackgroundColor = Colors.Transparent;
        titleBar.ButtonInactiveBackgroundColor = Colors.Transparent;
        titleBar.ButtonForegroundColor = theme.Foreground;
        titleBar.ButtonHoverForegroundColor = theme.Foreground;
        titleBar.ButtonHoverBackgroundColor = NativeThemes.Alpha(theme.Foreground, 0x18);
        titleBar.ButtonPressedBackgroundColor = NativeThemes.Alpha(theme.Foreground, 0x30);
        titleBar.ButtonInactiveForegroundColor = NativeThemes.Alpha(theme.Foreground, 0x88);
        if (_lastMapModel != null) DrawMap(_lastMapModel);
    }

    // ------------------------------------------------------------------ helpers

    private string AddressText() =>
        string.IsNullOrWhiteSpace(_address.Text) ? (_selectedMatch == null ? "" : S(_selectedMatch, "label") ?? "") : _address.Text.Trim();

    private async Task<JsonNode?> Call(string method, JsonObject? args = null, int timeoutSecs = 30)
    {
        var bridge = _bridge() ?? throw new UserFacingException("Landscape Logics is still starting. Try again in a moment.");
        return await bridge.CallPageAsync(method, args, timeoutSecs);
    }

    private async Task<bool> Try(Func<Task> action)
    {
        try
        {
            await action();
            return true;
        }
        catch (Exception e)
        {
            Fail(e.Message);
            return false;
        }
    }

    private void Fail(string message)
    {
        _result.Severity = InfoBarSeverity.Error;
        _result.Title = "That didn't work";
        _result.Message = message;
        _result.IsOpen = true;
    }

    private Button ButtonFor(string text, Func<Task> click)
    {
        var b = new Button { Content = text };
        b.Click += async (_, _) => await Try(click);
        return b;
    }

    private static CheckBox Check(string text, bool on) => new()
    {
        Content = new TextBlock { Text = text, TextWrapping = TextWrapping.Wrap },
        IsChecked = on,
    };

    private static Style Res(string key) => (Style)Application.Current.Resources[key];

    private static string? S(JsonObject o, string key) => o[key] is JsonValue v && v.TryGetValue<string>(out var s) ? s : null;

    private static double N(JsonObject o, string key) => o[key] is JsonValue v && v.TryGetValue<double>(out var d) ? d : 0;

    private static bool B(JsonObject o, string key) => o[key] is JsonValue v && v.TryGetValue<bool>(out var b) && b;

    /// <summary>An address suggestion; AutoSuggestBox shows ToString().</summary>
    private sealed record Suggestion(string Label, string? Detail, string? Key)
    {
        public override string ToString() => Detail == null ? Label : $"{Label}  ·  {Detail}";
    }
}
