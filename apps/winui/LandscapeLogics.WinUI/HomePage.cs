using System.Globalization;
using System.Text.Json.Nodes;
using Microsoft.UI;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using LandscapeLogics.Services;
using Windows.UI;

namespace LandscapeLogics;

/// <summary>
/// Landscape Logics' Home, in WinUI: the saved projects as cards (search, sort, open, rename, duplicate, save a copy,
/// delete to the Trash, and the Trash itself) and a browser for the folders that hold designs and Property Captures. Projects are stored by Studio in
/// the page, so the list and changes to it go through HostBridge.CallPageAsync (apps/winui/homeBridge.ts); folders
/// are read here directly.
/// </summary>
internal sealed class HomePage : Grid
{
    private readonly MainWindow _window;
    private readonly Func<HostBridge?> _bridge;
    private readonly NavigationView _nav;
    private readonly Grid _content = new();
    private readonly InfoBar _notice = new() { IsOpen = false, IsClosable = true, Margin = new Thickness(0, 0, 0, 12) };

    // Projects view
    private readonly Grid _projectsView = new();
    private readonly AutoSuggestBox _search = new() { PlaceholderText = "Search projects, clients and addresses", QueryIcon = new SymbolIcon(Symbol.Find), Width = 340 };
    private readonly ComboBox _sort = new() { Width = 170 };
    private readonly GridView _projectGrid = new() { SelectionMode = ListViewSelectionMode.None, IsItemClickEnabled = true, Padding = new Thickness(0, 4, 0, 24) };
    private readonly StackPanel _empty = new() { Spacing = 14, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center, MaxWidth = 460 };
    private readonly ProgressRing _projectsLoading = new() { IsActive = false, Width = 32, Height = 32, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };
    private readonly TextBlock _projectCount = new() { Opacity = 0.7, VerticalAlignment = VerticalAlignment.Center };
    private List<JsonObject> _projects = new();
    /// <summary>Designs whose AI options are fanned out (homeBridge.ts openStacks; the same memory as Studio's Projects page).</summary>
    private HashSet<string> _openStacks = new();

    // Folder view
    private readonly Grid _folderView = new();
    private readonly TextBlock _folderTitle = new();
    private readonly TextBlock _folderPath = new() { Opacity = 0.65, TextTrimming = TextTrimming.CharacterEllipsis };
    private readonly Button _backButton = new() { Content = new SymbolIcon(Symbol.Back) };
    private readonly Button _upButton = new() { Content = new SymbolIcon(Symbol.Up) };
    private readonly GridView _folderGrid = new() { SelectionMode = ListViewSelectionMode.None, IsItemClickEnabled = true, Padding = new Thickness(0, 4, 0, 24) };
    private readonly TextBlock _folderEmpty = new() { Text = "No designs, captures or pictures here.", Opacity = 0.6, Margin = new Thickness(0, 24, 0, 0), Visibility = Visibility.Collapsed };
    private readonly Stack<string> _folderHistory = new();
    private string? _folderPathCurrent;

    private bool _loadingProjects;
    private int _lastToastId = -1;
    private bool _captureMinimized;

    public HomePage(MainWindow window, Func<HostBridge?> bridge)
    {
        _window = window;
        _bridge = bridge;

        _nav = new NavigationView
        {
            PaneDisplayMode = NavigationViewPaneDisplayMode.Left,
            IsSettingsVisible = false,
            IsBackButtonVisible = NavigationViewBackButtonVisible.Collapsed,
            IsPaneToggleButtonVisible = false,
            OpenPaneLength = 232,
            Content = _content,
            Background = NativeThemes.Background,
        };
        BuildNav();
        _nav.ItemInvoked += OnNavInvoked;
        Children.Add(_nav);

        BuildProjectsView();
        BuildFolderView();
        _content.Padding = new Thickness(32, 20, 32, 0);
        _content.Background = NativeThemes.Background;
        _content.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        _content.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        _content.Children.Add(_notice);
        Grid.SetRow(_projectsView, 1);
        _content.Children.Add(_projectsView);
        Grid.SetRow(_folderView, 1);
        _content.Children.Add(_folderView);
        ShowProjects();
    }

    public void ApplyTheme(NativeTheme theme)
    {
        RequestedTheme = theme.RequestedTheme;
        UpdateCardCorners(_projectGrid.Items);
        UpdateCardCorners(_folderGrid.Items);
    }

    private static void UpdateCardCorners(ItemCollection items)
    {
        foreach (var item in items.OfType<FrameworkElement>().Select(i => i is Grid { Children.Count: > 0 } g && g.Children[^1] is Border top ? top : i).OfType<Border>())
        {
            item.CornerRadius = NativeThemes.CardCorners();
            if (item.Child is Grid { Children.Count: > 0 } layout && layout.Children[0] is Border image)
                image.CornerRadius = new CornerRadius(NativeThemes.Current.CardRadius, NativeThemes.Current.CardRadius, 0, 0);
        }
    }

    // ------------------------------------------------------------------ navigation

    private NavigationViewItem? _projectsItem;

    private void BuildNav()
    {
        _projectsItem = new NavigationViewItem { Content = "Projects", Icon = new SymbolIcon(Symbol.Home), Tag = "projects" };
        _nav.MenuItems.Add(_projectsItem);
        _nav.MenuItems.Add(new NavigationViewItemHeader { Content = "Folders" });
        foreach (var f in FileService.QuickFolders())
        {
            var glyph = f.Id switch { "captures" => "", "desktop" => "", "downloads" => "", _ => "" };
            _nav.MenuItems.Add(new NavigationViewItem { Content = f.Name, Icon = new FontIcon { Glyph = glyph }, Tag = "folder:" + f.Path });
        }
        _nav.FooterMenuItems.Add(new NavigationViewItem
        {
            Content = "Clients, leads and field visits",
            Icon = new FontIcon { Glyph = "" },
            Tag = "studio-home",
        });
        _nav.SelectedItem = _projectsItem;
    }

    private void OnNavInvoked(NavigationView sender, NavigationViewItemInvokedEventArgs args)
    {
        var tag = args.InvokedItemContainer?.Tag as string;
        if (tag == null) return;
        if (tag == "projects") ShowProjects();
        else if (tag == "studio-home")
        {
            // The pipeline, client directory, Leads and Field visits inboxes are still Studio's: show its Home for them.
            _nav.SelectedItem = _projectsItem;
            _window.ShowStudioHome();
        }
        else if (tag.StartsWith("folder:", StringComparison.Ordinal))
        {
            _folderHistory.Clear();
            ShowFolder(tag["folder:".Length..]);
        }
    }

    public void ShowProjects()
    {
        _projectsView.Visibility = Visibility.Visible;
        _folderView.Visibility = Visibility.Collapsed;
        _nav.SelectedItem = _projectsItem;
    }

    // ------------------------------------------------------------------ projects

    private void BuildProjectsView()
    {
        _projectsView.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        _projectsView.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        _projectsView.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });

        var header = new Grid { Margin = new Thickness(0, 0, 0, 12) };
        header.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        header.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        var title = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 12 };
        title.Children.Add(new TextBlock { Text = "Projects", Style = Res("TitleTextBlockStyle") });
        title.Children.Add(_projectCount);
        header.Children.Add(title);

        var actions = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 };
        actions.Children.Add(ActionButton("New design", "", () => _window.RunCommand("file.new"), accent: true));
        actions.Children.Add(ActionButton("Capture property", "", () => _window.RunCommand("file.capture")));
        actions.Children.Add(ActionButton("Open file", "", () => _window.RunCommand("file.open")));
        actions.Children.Add(ActionButton("Trash", "", () => _ = ShowTrashAsync()));
        Grid.SetColumn(actions, 1);
        header.Children.Add(actions);
        _projectsView.Children.Add(header);

        var filters = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 10, Margin = new Thickness(0, 0, 0, 12) };
        _search.TextChanged += (_, _) => RenderProjects();
        filters.Children.Add(_search);
        foreach (var label in new[] { "Last changed", "Name", "Status", "Client" }) _sort.Items.Add(label);
        _sort.SelectedIndex = 0;
        _sort.SelectionChanged += (_, _) => RenderProjects();
        filters.Children.Add(_sort);
        Grid.SetRow(filters, 1);
        _projectsView.Children.Add(filters);

        _projectGrid.ItemClick += (_, e) =>
        {
            if (e.ClickedItem is FrameworkElement { Tag: string id }) _ = OpenProjectAsync(id);
        };
        Grid.SetRow(_projectGrid, 2);
        _projectsView.Children.Add(_projectGrid);

        BuildEmptyState();
        Grid.SetRow(_empty, 2);
        _projectsView.Children.Add(_empty);
        Grid.SetRow(_projectsLoading, 2);
        _projectsView.Children.Add(_projectsLoading);
    }

    private void BuildEmptyState()
    {
        _empty.Visibility = Visibility.Collapsed;
        _empty.Children.Add(new FontIcon { Glyph = "", FontSize = 40, Opacity = 0.7 });
        _empty.Children.Add(new TextBlock { Text = "Design your first outdoor space", Style = Res("SubtitleTextBlockStyle"), HorizontalAlignment = HorizontalAlignment.Center });
        _empty.Children.Add(new TextBlock
        {
            Text = "Start from a blank lot, pull in a real property from its address, or explore a finished sample. Everything saves automatically.",
            TextWrapping = TextWrapping.Wrap,
            TextAlignment = TextAlignment.Center,
            Opacity = 0.75,
        });
        var buttons = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8, HorizontalAlignment = HorizontalAlignment.Center };
        buttons.Children.Add(ActionButton("New design", "", () => _window.RunCommand("file.new"), accent: true));
        buttons.Children.Add(ActionButton("Capture property", "", () => _window.RunCommand("file.capture")));
        buttons.Children.Add(ActionButton("Explore a sample", "", () => _ = CallAsync("openSample")));
        _empty.Children.Add(buttons);
    }

    /// <summary>Reloads the project list from the page.</summary>
    public async Task RefreshProjectsAsync()
    {
        if (_loadingProjects || _bridge() == null) return;
        _loadingProjects = true;
        _projectsLoading.IsActive = _projects.Count == 0;
        try
        {
            var value = await _bridge()!.CallPageAsync("listProjects");
            _projects = (value as JsonArray)?.OfType<JsonObject>().ToList() ?? new List<JsonObject>();
            try
            {
                var open = await _bridge()!.CallPageAsync("openStacks");
                _openStacks = (open as JsonArray)?.Select(n => n is JsonValue v && v.TryGetValue<string>(out var sid) ? sid : null).OfType<string>().ToHashSet() ?? new HashSet<string>();
            }
            catch
            {
                // An older page without stacks: none are fanned out.
            }
            RenderProjects();
        }
        catch (Exception e)
        {
            ShowNotice(InfoBarSeverity.Error, "Couldn't list your projects", e.Message);
        }
        finally
        {
            _loadingProjects = false;
            _projectsLoading.IsActive = false;
        }
    }

    private void RenderProjects()
    {
        var q = (_search.Text ?? "").Trim();
        IEnumerable<JsonObject> list = _projects;
        if (q.Length > 0)
        {
            list = list.Where(p => new[] { Str(p, "name"), Str(p, "client"), Str(p, "address"), Str(p, "status") }
                .Any(s => s != null && s.Contains(q, StringComparison.CurrentCultureIgnoreCase)));
        }
        list = _sort.SelectedIndex switch
        {
            1 => list.OrderBy(p => Str(p, "name"), StringComparer.CurrentCultureIgnoreCase),
            2 => list.OrderBy(p => Str(p, "status") ?? "~").ThenByDescending(p => Num(p, "modified")),
            3 => list.OrderBy(p => Str(p, "client") ?? "~", StringComparer.CurrentCultureIgnoreCase).ThenByDescending(p => Num(p, "modified")),
            _ => list.OrderByDescending(p => Num(p, "modified")),
        };
        var shown = list.ToList();
        _projectGrid.Items.Clear();
        foreach (var (p, stack, inStack) in Stacked(shown))
            _projectGrid.Items.Add(ProjectCard(p, stack, inStack));
        _projectCount.Text = _projects.Count == 0 ? "" : shown.Count == _projects.Count ? $"{_projects.Count}" : $"{shown.Count} of {_projects.Count}";
        _empty.Visibility = _projects.Count == 0 && !_loadingProjects ? Visibility.Visible : Visibility.Collapsed;
        _projectGrid.Visibility = _projects.Count == 0 ? Visibility.Collapsed : Visibility.Visible;
    }

    /// <summary>
    /// The cards in order: a design with AI options built from it (stackOf on each option) shows as one stacked card
    /// where its first member falls, and its options follow it, Good, Better, Best, when the stack is fanned out. An
    /// option whose design isn't shown stands alone. The same rules as Studio's Projects page (crm/projectStacks.ts).
    /// </summary>
    private IEnumerable<(JsonObject Project, List<JsonObject>? Stack, bool InStack)> Stacked(List<JsonObject> shown)
    {
        var byId = new Dictionary<string, JsonObject>();
        foreach (var p in shown) byId.TryAdd(Str(p, "id") ?? "", p);
        string RootOf(JsonObject p)
        {
            var self = Str(p, "id") ?? "";
            var seen = new HashSet<string> { self };
            var at = p;
            while (true)
            {
                var up = Str(at, "stackOf");
                if (up == null || !byId.TryGetValue(up, out var parent)) return Str(at, "id") ?? self;
                if (!seen.Add(up)) return self; // two designs naming each other: leave them single
                at = parent;
            }
        }
        var roots = new Dictionary<JsonObject, string>(ReferenceEqualityComparer.Instance);
        foreach (var p in shown) roots[p] = RootOf(p);
        var options = new Dictionary<string, List<JsonObject>>();
        foreach (var p in shown)
        {
            var r = roots[p];
            if (r == (Str(p, "id") ?? "")) continue;
            if (!options.TryGetValue(r, out var l)) options[r] = l = new List<JsonObject>();
            l.Add(p);
        }
        static int Tier(JsonObject o) => Str(o, "optionTier") switch { "good" => 0, "better" => 1, "best" => 2, _ => 3 };
        var placed = new HashSet<string>();
        foreach (var p in shown)
        {
            var r = roots[p];
            if (!options.TryGetValue(r, out var opts))
            {
                yield return (p, null, false);
                continue;
            }
            if (!placed.Add(r)) continue;
            var sorted = opts.OrderBy(Tier).ThenBy(o => Str(o, "name") ?? "", StringComparer.CurrentCultureIgnoreCase).ToList();
            yield return (byId[r], sorted, false);
            if (_openStacks.Contains(r))
                foreach (var o in sorted) yield return (o, null, true);
        }
    }

    private async Task SetStackOpenAsync(string id, bool open)
    {
        if (open) _openStacks.Add(id);
        else _openStacks.Remove(id);
        RenderProjects();
        await CallAsync("setStackOpen", new JsonObject { ["id"] = id, ["open"] = open });
    }

    private FrameworkElement ProjectCard(JsonObject p, List<JsonObject>? stack = null, bool inStack = false)
    {
        var id = Str(p, "id") ?? "";
        var name = Str(p, "name") ?? "Untitled";
        var stackOpen = stack != null && _openStacks.Contains(id);
        var layout = new Grid { Width = 248 };
        layout.RowDefinitions.Add(new RowDefinition { Height = new GridLength(140) });
        layout.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        var card = new Border
        {
            Width = 250,
            Tag = id,
            CornerRadius = NativeThemes.CardCorners(),
            Background = NativeThemes.Surface,
            BorderBrush = inStack || stackOpen ? NativeThemes.Accent : NativeThemes.Border,
            BorderThickness = new Thickness(1),
        };

        var thumbBox = new Border
        {
            CornerRadius = new CornerRadius(NativeThemes.Current.CardRadius, NativeThemes.Current.CardRadius, 0, 0),
            Background = NativeThemes.Surface2,
            Child = new FontIcon { Glyph = "", FontSize = 30, Opacity = 0.5 },
        };
        var thumb = Str(p, "thumb");
        if (thumb != null) _ = Images.SetFromDataUrlAsync(thumbBox, thumb, 496);
        layout.Children.Add(thumbBox);
        if (p["unread"] is JsonValue unreadValue && unreadValue.TryGetValue<bool>(out var unread) && unread)
        {
            // Just arrived from Field and not opened yet on any device (the web app's card-unread-badge).
            var dot = new Microsoft.UI.Xaml.Shapes.Ellipse { Width = 8, Height = 8, Fill = new SolidColorBrush(Color.FromArgb(0xFF, 0x2F, 0x7C, 0xF6)), VerticalAlignment = VerticalAlignment.Center };
            var badgeContent = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 5 };
            badgeContent.Children.Add(dot);
            badgeContent.Children.Add(new TextBlock { Text = "New", Style = Res("CaptionTextBlockStyle"), FontWeight = Microsoft.UI.Text.FontWeights.SemiBold, Foreground = new SolidColorBrush(Microsoft.UI.Colors.White) });
            var badge = new Border
            {
                Child = badgeContent,
                Padding = new Thickness(7, 2, 9, 3),
                CornerRadius = new CornerRadius(10),
                Background = new SolidColorBrush(Color.FromArgb(0xE0, 0x12, 0x14, 0x18)),
                BorderBrush = new SolidColorBrush(Color.FromArgb(0x99, 0x2F, 0x7C, 0xF6)),
                BorderThickness = new Thickness(1),
                HorizontalAlignment = HorizontalAlignment.Right,
                VerticalAlignment = VerticalAlignment.Top,
                Margin = new Thickness(0, 8, 8, 0),
            };
            ToolTipService.SetToolTip(badge, "New from Field. Opening it clears the dot.");
            layout.Children.Add(badge);
        }
        if (stack != null)
        {
            // "3 AI options" fans the stack out; "Stack" puts it back. A button, so it doesn't open the design.
            var label = stackOpen ? "Stack" : $"{stack.Count} AI option{(stack.Count == 1 ? "" : "s")}";
            var content = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6 };
            content.Children.Add(new FontIcon { Glyph = stackOpen ? "\uE73F" : "\uE8FD", FontSize = 12 });
            content.Children.Add(new TextBlock { Text = label, Style = Res("CaptionTextBlockStyle") });
            var toggle = new Button
            {
                Content = content,
                Padding = new Thickness(8, 3, 8, 4),
                CornerRadius = new CornerRadius(12),
                HorizontalAlignment = HorizontalAlignment.Right,
                VerticalAlignment = VerticalAlignment.Bottom,
                Margin = new Thickness(0, 0, 8, 8),
            };
            ToolTipService.SetToolTip(toggle, stackOpen ? "Stack the AI options under this design again" : $"Fan out the {label} built from this design");
            toggle.Click += (_, _) => _ = SetStackOpenAsync(id, !stackOpen);
            layout.Children.Add(toggle);
        }

        var text = new StackPanel { Padding = new Thickness(12, 10, 12, 12), Spacing = 2 };
        text.Children.Add(new TextBlock { Text = name, Style = Res("BodyStrongTextBlockStyle"), TextTrimming = TextTrimming.CharacterEllipsis });
        var address = Str(p, "address");
        if (!string.IsNullOrWhiteSpace(address) && string.Equals(address.Trim(), name.Trim(), StringComparison.OrdinalIgnoreCase)) address = null;
        var who = string.Join(" · ", new[] { Str(p, "client"), address }.Where(s => !string.IsNullOrWhiteSpace(s)));
        text.Children.Add(new TextBlock { Text = who.Length > 0 ? who : " ", Style = Res("CaptionTextBlockStyle"), Opacity = 0.7, TextTrimming = TextTrimming.CharacterEllipsis });
        var meta = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8, Margin = new Thickness(0, 6, 0, 0) };
        var status = Str(p, "status");
        if (status != null)
        {
            var customColor = ParseColor(Str(p, "statusColor"));
            meta.Children.Add(new Border
            {
                CornerRadius = new CornerRadius(10),
                Padding = new Thickness(8, 1, 8, 2),
                Background = customColor is { } color
                    ? new SolidColorBrush(Color.FromArgb(0x30, color.R, color.G, color.B))
                    : NativeThemes.SuccessSoft,
                Child = new TextBlock
                {
                    Text = status,
                    Style = Res("CaptionTextBlockStyle"),
                    Foreground = customColor is { } foreground ? new SolidColorBrush(foreground) : NativeThemes.Success,
                },
            });
        }
        var total = Num(p, "estimateTotal");
        if (total > 0) meta.Children.Add(new TextBlock { Text = total.ToString("C0", CultureInfo.CurrentCulture), Style = Res("CaptionTextBlockStyle"), Opacity = 0.8, VerticalAlignment = VerticalAlignment.Center });
        meta.Children.Add(new TextBlock { Text = FormatDate(Num(p, "modified")), Style = Res("CaptionTextBlockStyle"), Opacity = 0.6, VerticalAlignment = VerticalAlignment.Center });
        text.Children.Add(meta);
        Grid.SetRow(text, 1);
        layout.Children.Add(text);

        var menu = new MenuFlyout();
        menu.Items.Add(MenuItem("Open", "", () => _ = OpenProjectAsync(id)));
        menu.Items.Add(MenuItem("Rename…", "", () => _ = RenameAsync(id, name)));
        menu.Items.Add(MenuItem("Duplicate", "", () => _ = MutateAsync("duplicateProject", id, "Duplicated")));
        menu.Items.Add(MenuItem("Save a copy as .landscapelogics…", "", () => _ = CallAsync("exportProject", new JsonObject { ["id"] = id })));
        menu.Items.Add(new MenuFlyoutSeparator());
        if (stack is { Count: > 0 })
        {
            var options = stack.Select(o => Str(o, "id") ?? "").Where(o => o.Length > 0).ToList();
            menu.Items.Add(MenuItem($"Delete with its {stack.Count} AI option{(stack.Count == 1 ? "" : "s")}…", "", () => _ = DeleteStackAsync(id, name, options)));
            menu.Items.Add(MenuItem("Delete only this design…", "", () => _ = DeleteAsync(id, name)));
        }
        else
        {
            menu.Items.Add(MenuItem("Delete…", "", () => _ = DeleteAsync(id, name)));
        }
        card.ContextFlyout = menu;
        ToolTipService.SetToolTip(card, inStack ? $"{name} (AI option)" : name);
        card.Child = layout;
        if (stack == null || stackOpen) return card;

        // Folded: two card edges behind this one, so it reads as a stack of designs.
        card.Margin = new Thickness(0, 0, 10, 10);
        var stacked = new Grid { Tag = id };
        foreach (var offset in new[] { 10, 5 })
        {
            stacked.Children.Add(new Border
            {
                Margin = new Thickness(offset, offset, 10 - offset, 10 - offset),
                CornerRadius = NativeThemes.CardCorners(),
                Background = NativeThemes.Surface2,
                BorderBrush = NativeThemes.BorderStrong,
                BorderThickness = new Thickness(1),
            });
        }
        stacked.Children.Add(card);
        return stacked;
    }

    private async Task DeleteStackAsync(string id, string name, List<string> options)
    {
        var count = options.Count;
        var dialog = Dialog($"Delete \"{name}\" and its {count} AI option{(count == 1 ? "" : "s")}?",
            new TextBlock { Text = "They all move to the Trash on every device signed in to your account. You can restore each from Trash for 30 days, then they're deleted for good.", TextWrapping = TextWrapping.Wrap },
            "Move to Trash");
        if (await dialog.ShowAsync() != ContentDialogResult.Primary) return;
        var ids = new JsonArray { id };
        foreach (var o in options) ids.Add(o);
        if (await CallAsync("deleteProjects", new JsonObject { ["ids"] = ids }))
        {
            ShowNotice(InfoBarSeverity.Success, $"Moved \"{name}\" and its AI options to the Trash", "");
            await RefreshProjectsAsync();
        }
    }

    private async Task OpenProjectAsync(string id) => await CallAsync("openProject", new JsonObject { ["id"] = id });

    private async Task RenameAsync(string id, string current)
    {
        var box = new TextBox { Text = current, SelectionStart = 0, SelectionLength = current.Length };
        var dialog = Dialog("Rename project", box, "Rename");
        if (await dialog.ShowAsync() != ContentDialogResult.Primary) return;
        var name = box.Text.Trim();
        if (name.Length == 0 || name == current) return;
        if (await CallAsync("renameProject", new JsonObject { ["id"] = id, ["name"] = name })) await RefreshProjectsAsync();
    }

    private async Task DeleteAsync(string id, string name)
    {
        var dialog = Dialog($"Delete \"{name}\"?",
            new TextBlock { Text = "It moves to the Trash on every device signed in to your account. You can restore it from Trash for 30 days, then it's deleted for good.", TextWrapping = TextWrapping.Wrap },
            "Move to Trash");
        if (await dialog.ShowAsync() != ContentDialogResult.Primary) return;
        await MutateAsync("deleteProject", id, $"Moved \"{name}\" to the Trash");
    }

    // ------------------------------------------------------------------ trash

    /// <summary>Projects and clients deleted in the last 30 days (homeBridge.ts listTrash), with Restore and Delete forever.</summary>
    private async Task ShowTrashAsync()
    {
        var bridge = _bridge();
        if (bridge == null) return;
        List<JsonObject> rows;
        try
        {
            rows = ((await bridge.CallPageAsync("listTrash")) as JsonArray)?.OfType<JsonObject>().ToList() ?? new List<JsonObject>();
        }
        catch (Exception e)
        {
            ShowNotice(InfoBarSeverity.Error, "Couldn't open the Trash", e.Message);
            return;
        }

        var list = new StackPanel { Spacing = 6, MinWidth = 520 };
        var dialog = new ContentDialog
        {
            XamlRoot = XamlRoot,
            Title = "Trash",
            Content = new ScrollViewer { Content = list, MaxHeight = 460 },
            CloseButtonText = "Close",
            RequestedTheme = ActualTheme,
        };
        var restoredAny = false;

        void Render()
        {
            list.Children.Clear();
            dialog.SecondaryButtonText = rows.Count > 0 ? "Empty Trash" : "";
            if (rows.Count == 0)
            {
                list.Children.Add(new TextBlock
                {
                    Text = "The Trash is empty. Deleted projects and clients stay here for 30 days, then they're deleted for good.",
                    TextWrapping = TextWrapping.Wrap,
                    Opacity = 0.75,
                });
                return;
            }
            foreach (var row in rows.ToList()) list.Children.Add(TrashRow(row));
        }

        FrameworkElement TrashRow(JsonObject row)
        {
            var key = Str(row, "key") ?? "";
            var name = Str(row, "name") ?? "Untitled";
            var kind = Str(row, "kind") == "client" ? "Client" : "Project";
            var days = (int)Num(row, "daysLeft");
            var grid = new Grid { ColumnSpacing = 8, Padding = new Thickness(0, 4, 0, 4) };
            grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            var text = new StackPanel { Spacing = 2 };
            text.Children.Add(new TextBlock { Text = name, Style = Res("BodyStrongTextBlockStyle"), TextTrimming = TextTrimming.CharacterEllipsis });
            var detail = Str(row, "detail");
            var left = days <= 1 ? "deleted for good within a day" : $"{days} days left";
            text.Children.Add(new TextBlock
            {
                Text = $"{kind}{(string.IsNullOrWhiteSpace(detail) ? "" : " · " + detail)} · Deleted {FormatDate(Num(row, "trashedAt"))} · {left}",
                Style = Res("CaptionTextBlockStyle"),
                Opacity = 0.7,
                TextTrimming = TextTrimming.CharacterEllipsis,
            });
            grid.Children.Add(text);

            var restore = new Button { Content = "Restore", VerticalAlignment = VerticalAlignment.Center };
            restore.Click += async (_, _) =>
            {
                restore.IsEnabled = false;
                if (await CallAsync("restoreTrashItem", new JsonObject { ["key"] = key }))
                {
                    restoredAny = true;
                    rows.Remove(row);
                    Render();
                }
                else restore.IsEnabled = true;
            };
            Grid.SetColumn(restore, 1);
            grid.Children.Add(restore);

            var forever = new Button { Content = "Delete forever", VerticalAlignment = VerticalAlignment.Center };
            var confirm = new Button { Content = "Delete forever", Style = Res("AccentButtonStyle") };
            var flyoutBody = new StackPanel { Spacing = 10, MaxWidth = 280 };
            flyoutBody.Children.Add(new TextBlock { Text = $"\"{name}\" can't be restored after this.", TextWrapping = TextWrapping.Wrap });
            flyoutBody.Children.Add(confirm);
            var flyout = new Flyout { Content = flyoutBody };
            forever.Flyout = flyout;
            confirm.Click += async (_, _) =>
            {
                flyout.Hide();
                forever.IsEnabled = false;
                if (await CallAsync("deleteTrashItemForever", new JsonObject { ["key"] = key }))
                {
                    rows.Remove(row);
                    Render();
                }
                else forever.IsEnabled = true;
            };
            Grid.SetColumn(forever, 2);
            grid.Children.Add(forever);
            return grid;
        }

        Render();
        var result = await dialog.ShowAsync();
        if (restoredAny) await RefreshProjectsAsync();
        if (result != ContentDialogResult.Secondary || rows.Count == 0) return;
        var sure = Dialog("Empty the Trash?",
            new TextBlock { Text = $"All {rows.Count} item{(rows.Count == 1 ? "" : "s")} in the Trash will be deleted for good. This can't be undone.", TextWrapping = TextWrapping.Wrap },
            "Empty Trash");
        if (await sure.ShowAsync() != ContentDialogResult.Primary) return;
        if (await CallAsync("emptyTrash")) ShowNotice(InfoBarSeverity.Success, "Emptied the Trash", "");
    }

    private async Task MutateAsync(string method, string id, string done)
    {
        if (await CallAsync(method, new JsonObject { ["id"] = id }))
        {
            ShowNotice(InfoBarSeverity.Success, done, "");
            await RefreshProjectsAsync();
        }
    }

    private async Task<bool> CallAsync(string method, JsonObject? args = null)
    {
        var bridge = _bridge();
        if (bridge == null) return false;
        try
        {
            await bridge.CallPageAsync(method, args);
            return true;
        }
        catch (Exception e)
        {
            ShowNotice(InfoBarSeverity.Error, "That didn't work", e.Message);
            return false;
        }
    }

    // ------------------------------------------------------------------ folders

    private void BuildFolderView()
    {
        _folderView.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        _folderView.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });

        var header = new Grid { Margin = new Thickness(0, 0, 0, 12), ColumnSpacing = 8 };
        header.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        header.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        header.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        header.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        ToolTipService.SetToolTip(_backButton, "Back");
        ToolTipService.SetToolTip(_upButton, "Up one folder");
        _backButton.Click += (_, _) =>
        {
            if (_folderHistory.Count > 0) ShowFolder(_folderHistory.Pop(), remember: false);
        };
        _upButton.Click += (_, _) =>
        {
            var parent = _folderPathCurrent == null ? null : Path.GetDirectoryName(_folderPathCurrent.TrimEnd('\\', '/'));
            if (parent != null) ShowFolder(parent);
        };
        header.Children.Add(_backButton);
        Grid.SetColumn(_upButton, 1);
        header.Children.Add(_upButton);
        var titles = new StackPanel { VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(6, 0, 0, 0) };
        _folderTitle.Style = Res("TitleTextBlockStyle");
        titles.Children.Add(_folderTitle);
        titles.Children.Add(_folderPath);
        Grid.SetColumn(titles, 2);
        header.Children.Add(titles);
        var explorer = ActionButton("Open in File Explorer", "", () =>
        {
            if (_folderPathCurrent == null) return;
            Directory.CreateDirectory(_folderPathCurrent);
            Shell.OpenInExplorer(_folderPathCurrent);
        });
        Grid.SetColumn(explorer, 3);
        header.Children.Add(explorer);
        _folderView.Children.Add(header);

        _folderGrid.ItemClick += (_, e) =>
        {
            if (e.ClickedItem is FrameworkElement { Tag: DirEntryInfo entry }) OpenEntry(entry);
        };
        Grid.SetRow(_folderGrid, 1);
        _folderView.Children.Add(_folderGrid);
        Grid.SetRow(_folderEmpty, 1);
        _folderView.Children.Add(_folderEmpty);
    }

    private void ShowFolder(string path, bool remember = true)
    {
        if (remember && _folderPathCurrent != null && _folderView.Visibility == Visibility.Visible) _folderHistory.Push(_folderPathCurrent);
        _folderPathCurrent = path;
        _projectsView.Visibility = Visibility.Collapsed;
        _folderView.Visibility = Visibility.Visible;
        _folderTitle.Text = Path.GetFileName(path.TrimEnd('\\', '/')) is { Length: > 0 } n ? n : path;
        _folderPath.Text = path;
        _backButton.IsEnabled = _folderHistory.Count > 0;
        _upButton.IsEnabled = Path.GetDirectoryName(path.TrimEnd('\\', '/')) != null;
        _ = LoadFolderAsync(path);
    }

    private async Task LoadFolderAsync(string path)
    {
        List<DirEntryInfo> entries;
        try { entries = await Task.Run(() => FileService.ListDirectory(path)); }
        catch (Exception e)
        {
            entries = new List<DirEntryInfo>();
            ShowNotice(InfoBarSeverity.Error, "Couldn't open that folder", e.Message);
        }
        if (_folderPathCurrent != path) return;
        _folderGrid.Items.Clear();
        foreach (var e in entries) _folderGrid.Items.Add(EntryCard(e));
        _folderEmpty.Visibility = entries.Count == 0 ? Visibility.Visible : Visibility.Collapsed;
    }

    private FrameworkElement EntryCard(DirEntryInfo e)
    {
        var layout = new Grid { Width = 200 };
        layout.RowDefinitions.Add(new RowDefinition { Height = new GridLength(116) });
        layout.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        var card = new Border
        {
            Width = 202,
            Tag = e,
            CornerRadius = NativeThemes.CardCorners(),
            Background = NativeThemes.Surface,
            BorderBrush = NativeThemes.Border,
            BorderThickness = new Thickness(1),
        };
        var glyph = e.IsProject ? "" : e.IsCapture ? "" : e.IsDir ? "" : "";
        var box = new Border
        {
            CornerRadius = new CornerRadius(NativeThemes.Current.CardRadius, NativeThemes.Current.CardRadius, 0, 0),
            Background = e.IsProject ? NativeThemes.Surface2 : NativeThemes.Surface3,
            Child = new FontIcon { Glyph = glyph, FontSize = 30, Opacity = 0.6 },
        };
        var image = e.IsImage ? e.Path : e.Preview;
        if (image != null) _ = Images.SetFromFileAsync(box, image, 400);
        layout.Children.Add(box);
        var text = new StackPanel { Padding = new Thickness(10, 8, 10, 10), Spacing = 2 };
        text.Children.Add(new TextBlock { Text = e.Name, Style = Res("BodyStrongTextBlockStyle"), TextTrimming = TextTrimming.CharacterEllipsis });
        var kind = e.IsProject ? "Landscape Logics design" : e.IsCapture ? "Property capture" : e.IsDir ? "Folder" : "Picture";
        text.Children.Add(new TextBlock { Text = $"{kind} · {FormatDate(e.ModifiedMs)}", Style = Res("CaptionTextBlockStyle"), Opacity = 0.65, TextTrimming = TextTrimming.CharacterEllipsis });
        Grid.SetRow(text, 1);
        layout.Children.Add(text);

        var menu = new MenuFlyout();
        menu.Items.Add(MenuItem(e.IsProject ? "Open in Landscape Logics" : "Open", "", () => OpenEntry(e)));
        if (e.IsCapture)
        {
            var design = FindCaptureDesign(e.Path);
            if (design != null) menu.Items.Add(MenuItem("Open the capture's design", "", () => _window.OpenFile(design)));
        }
        menu.Items.Add(MenuItem("Show in File Explorer", "", () => Shell.OpenInExplorer(e.Path)));
        card.ContextFlyout = menu;
        ToolTipService.SetToolTip(card, e.Path);
        card.Child = layout;
        return card;
    }

    private void OpenEntry(DirEntryInfo e)
    {
        try
        {
            if (e.IsDir) ShowFolder(e.Path);
            else if (e.IsProject) _window.OpenFile(e.Path);
            else Shell.OpenPath(e.Path);
        }
        catch (Exception ex)
        {
            ShowNotice(InfoBarSeverity.Error, "Couldn't open that", ex.Message);
        }
    }

    /// <summary>The design Property Capture wrote into its folder ("&lt;address&gt;.landscapelogics").</summary>
    private static string? FindCaptureDesign(string folder)
    {
        try
        {
            // .gwnative: captures from before December 2026.
            return Directory.EnumerateFiles(folder, "*.landscapelogics").FirstOrDefault()
                ?? Directory.EnumerateFiles(folder, "*.gwnative").FirstOrDefault();
        }
        catch { return null; }
    }

    // ------------------------------------------------------------------ Studio's state

    /// <summary>Shows Studio's newest message and a running Property Capture while the page is hidden.</summary>
    public void ApplyState(JsonObject s, bool visible)
    {
        _captureMinimized = s["captureMinimized"] is JsonValue c && c.TryGetValue<bool>(out var cm) && cm;
        if (s["toast"] is JsonObject toast && toast["id"] is JsonValue tid && tid.TryGetValue<int>(out var id) && id != _lastToastId)
        {
            _lastToastId = id;
            if (visible)
            {
                var kind = Str(toast, "kind");
                ShowNotice(kind == "error" ? InfoBarSeverity.Error : kind == "success" ? InfoBarSeverity.Success : InfoBarSeverity.Informational,
                    Str(toast, "text") ?? "", "");
            }
        }
        if (_captureMinimized && visible && !_notice.IsOpen)
        {
            ShowNotice(InfoBarSeverity.Informational, "Property capture is running", "It keeps going while you work.",
                "Show", () => _window.RunCommand("file.capture.show"));
        }
    }

    private void ShowNotice(InfoBarSeverity severity, string title, string message, string? action = null, Action? run = null)
    {
        _notice.Severity = severity;
        _notice.Title = title;
        _notice.Message = message;
        if (action != null && run != null)
        {
            var b = new Button { Content = action };
            b.Click += (_, _) =>
            {
                _notice.IsOpen = false;
                run();
            };
            _notice.ActionButton = b;
        }
        else _notice.ActionButton = null;
        _notice.IsOpen = true;
    }

    // ------------------------------------------------------------------ helpers

    private ContentDialog Dialog(string title, UIElement content, string primary) => new()
    {
        XamlRoot = XamlRoot,
        Title = title,
        Content = content,
        PrimaryButtonText = primary,
        CloseButtonText = "Cancel",
        DefaultButton = ContentDialogButton.Primary,
        RequestedTheme = ActualTheme,
    };

    private static Button ActionButton(string text, string glyph, Action click, bool accent = false)
    {
        var content = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 };
        content.Children.Add(new FontIcon { Glyph = glyph, FontSize = 14 });
        content.Children.Add(new TextBlock { Text = text });
        var b = new Button { Content = content };
        if (accent) b.Style = Res("AccentButtonStyle");
        b.Click += (_, _) => click();
        return b;
    }

    private static MenuFlyoutItem MenuItem(string text, string glyph, Action click)
    {
        var item = new MenuFlyoutItem { Text = text, Icon = new FontIcon { Glyph = glyph } };
        item.Click += (_, _) => click();
        return item;
    }

    private static Style Res(string key) => (Style)Application.Current.Resources[key];

    private static string? Str(JsonObject o, string key) => o[key] is JsonValue v && v.TryGetValue<string>(out var s) ? s : null;

    private static double Num(JsonObject o, string key) => o[key] is JsonValue v && v.TryGetValue<double>(out var d) ? d : 0;

    private static string FormatDate(double ms)
    {
        if (ms <= 0) return "";
        var t = DateTimeOffset.FromUnixTimeMilliseconds((long)ms).LocalDateTime;
        var today = DateTime.Today;
        if (t.Date == today) return "Today " + t.ToString("t", CultureInfo.CurrentCulture);
        if (t.Date == today.AddDays(-1)) return "Yesterday";
        return t.ToString(t.Year == today.Year ? "MMM d" : "MMM d, yyyy", CultureInfo.CurrentCulture);
    }

    private static Color? ParseColor(string? hex)
    {
        if (hex == null || !hex.StartsWith('#') || hex.Length != 7) return null;
        try
        {
            return Color.FromArgb(255, Convert.ToByte(hex[1..3], 16), Convert.ToByte(hex[3..5], 16), Convert.ToByte(hex[5..7], 16));
        }
        catch { return null; }
    }
}

/// <summary>Thumbnails: decoded small, off the page's data, without blocking the UI.</summary>
internal static class Images
{
    public static async Task SetFromDataUrlAsync(Border target, string dataUrl, int decodeWidth)
    {
        try
        {
            var comma = dataUrl.IndexOf(',');
            if (comma < 0 || !dataUrl[..comma].Contains(";base64")) return;
            var bytes = await Task.Run(() => Convert.FromBase64String(dataUrl[(comma + 1)..]));
            await SetFromBytesAsync(target, bytes, decodeWidth);
        }
        catch (Exception e)
        {
            Log.Error("Loading a project thumbnail failed", e);
        }
    }

    public static async Task SetFromFileAsync(Border target, string path, int decodeWidth)
    {
        try
        {
            var info = new FileInfo(path);
            if (!info.Exists || info.Length > 40L * 1024 * 1024) return;
            var bytes = await File.ReadAllBytesAsync(path);
            await SetFromBytesAsync(target, bytes, decodeWidth);
        }
        catch (Exception e)
        {
            Log.Error($"Loading the preview {path} failed", e);
        }
    }

    private static async Task SetFromBytesAsync(Border target, byte[] bytes, int decodeWidth)
    {
        using var stream = new Windows.Storage.Streams.InMemoryRandomAccessStream();
        using (var writer = new Windows.Storage.Streams.DataWriter(stream.GetOutputStreamAt(0)))
        {
            writer.WriteBytes(bytes);
            await writer.StoreAsync();
            await writer.FlushAsync();
            writer.DetachStream();
        }
        stream.Seek(0);
        var bitmap = new BitmapImage { DecodePixelWidth = decodeWidth, DecodePixelType = DecodePixelType.Logical };
        await bitmap.SetSourceAsync(stream);
        target.Child = new Image { Source = bitmap, Stretch = Stretch.UniformToFill, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };
    }
}
