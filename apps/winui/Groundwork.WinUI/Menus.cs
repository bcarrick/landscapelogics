using System.Text.Json.Nodes;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;

namespace Groundwork;

/// <summary>
/// The menu bar. Each item's Tag is a command id that MainWindow runs itself (Exit, About, Open Recent) or passes to
/// the page (apps/winui/hostMenu.ts runHostCommand). The page sends its state back (MenuState), which turns items
/// on or off, ticks them, and hides the ones for features switched off in Settings → Features.
/// Shortcut text is shown only: the keys themselves are handled by Studio, which has the keyboard focus.
/// </summary>
internal sealed class Menus
{
    private readonly Action<string> _run;
    private readonly Dictionary<string, MenuFlyoutItemBase> _items = new();
    private MenuFlyoutSubItem? _recent;

    /// <summary>Items that need an open design.</summary>
    private static readonly string[] EditorOnly =
    {
        "file.save", "file.export", "file.versions", "file.loadLot",
        "edit.cut", "edit.copy", "edit.paste", "edit.duplicate", "edit.delete", "edit.selectAll", "edit.selectMatching",
        "edit.group", "edit.ungroup", "edit.rotateLeft", "edit.rotateRight", "edit.mirrorX", "edit.mirrorY", "edit.unhideAll",
        "view.2d", "view.3d", "view.split", "view.fit", "view.grid", "view.snapGrid", "view.leftPanel", "view.rightPanel", "view.nativeInspector",
        "view.walk", "view.fly", "view.fastEdit", "view.present", "view.media",
        "drawer.presentation", "drawer.construction", "drawer.data", "design.library", "design.autoPopulate", "design.proposal",
        "tools.aiProposals", "tools.aiEdit", "tools.aiHistory",
    };

    /// <summary>Items that need something selected.</summary>
    private static readonly string[] SelectionOnly =
    {
        "edit.cut", "edit.copy", "edit.duplicate", "edit.delete", "edit.selectMatching", "edit.group", "edit.ungroup",
        "edit.rotateLeft", "edit.rotateRight", "edit.mirrorX", "edit.mirrorY",
    };

    /// <summary>Items shown only while a feature is on (Settings → Features).</summary>
    private static readonly Dictionary<string, string> FeatureOf = new()
    {
        ["file.capture"] = "propertyCapture",
        ["view.walk"] = "camera",
        ["view.fly"] = "camera",
        ["view.present"] = "presentation",
        ["view.media"] = "presentation",
        ["drawer.presentation"] = "presentation",
        ["drawer.construction"] = "construction",
        ["drawer.data"] = "estimates",
        ["design.proposal"] = "estimates",
        ["tools.aiProposals"] = "assistants",
        ["tools.aiEdit"] = "assistants",
        ["tools.aiHistory"] = "assistants",
        ["tools.assistants"] = "assistants",
    };

    private static readonly (string Id, string Label)[] FeatureToggles =
    {
        ("propertyCapture", "Property capture"),
        ("presentation", "Presentation"),
        ("estimates", "Estimates & proposals"),
        ("construction", "Construction plans"),
        ("analysis", "Site analysis"),
        ("camera", "Advanced camera"),
        ("assistants", "AI assistants"),
        ("precision", "Precision drawing aids"),
        ("fieldVisits", "Field visits"),
    };

    public Menus(Action<string> run) => _run = run;

    public MenuBar Build()
    {
        var bar = new MenuBar();
        bar.Resources["MenuFlyoutPresenterBackground"] = NativeThemes.Surface;
        bar.Resources["MenuFlyoutPresenterBorderBrush"] = NativeThemes.Border;
        bar.Resources["MenuFlyoutSeparatorThemeBrush"] = NativeThemes.Border;

        var file = Menu("File");
        Add(file, Item("file.new", "New design…", "", "Ctrl+N"));
        Add(file, Item("file.open", "Open design file…", "", "Ctrl+O"));
        _recent = new MenuFlyoutSubItem { Text = "Open recent", Icon = new FontIcon { Glyph = "" } };
        file.Items.Add(_recent);
        RefreshRecent();
        Add(file, Item("file.home", "All projects", ""));
        file.Items.Add(new MenuFlyoutSeparator());
        Add(file, Item("file.save", "Save", "", "Ctrl+S"));
        Add(file, Item("file.export", "Save a copy as .gwnative…", ""));
        Add(file, Item("file.versions", "Version history…", ""));
        file.Items.Add(new MenuFlyoutSeparator());
        Add(file, Item("file.capture", "Capture property from address…", ""));
        Add(file, Item("file.loadLot", "Load lot from address…", ""));
        file.Items.Add(new MenuFlyoutSeparator());
        Add(file, Item("file.exit", "Exit", null, "Alt+F4"));
        bar.Items.Add(file);

        var edit = Menu("Edit");
        Add(edit, Item("edit.undo", "Undo", "", "Ctrl+Z"));
        Add(edit, Item("edit.redo", "Redo", "", "Ctrl+Y"));
        edit.Items.Add(new MenuFlyoutSeparator());
        Add(edit, Item("edit.cut", "Cut", "", "Ctrl+X"));
        Add(edit, Item("edit.copy", "Copy", "", "Ctrl+C"));
        Add(edit, Item("edit.paste", "Paste", "", "Ctrl+V"));
        Add(edit, Item("edit.duplicate", "Duplicate", "", "Ctrl+D"));
        Add(edit, Item("edit.delete", "Delete", "", "Del"));
        edit.Items.Add(new MenuFlyoutSeparator());
        Add(edit, Item("edit.selectAll", "Select all", "", "Ctrl+A"));
        Add(edit, Item("edit.selectMatching", "Select matching"));
        edit.Items.Add(new MenuFlyoutSeparator());
        Add(edit, Item("edit.group", "Group", null, "Ctrl+G"));
        Add(edit, Item("edit.ungroup", "Ungroup", null, "Ctrl+Shift+G"));
        var transform = new MenuFlyoutSubItem { Text = "Rotate and mirror", Icon = new FontIcon { Glyph = "" } };
        Add(transform, Item("edit.rotateLeft", "Rotate left 15°", null, "Shift+R"));
        Add(transform, Item("edit.rotateRight", "Rotate right 15°", null, "R"));
        Add(transform, Item("edit.mirrorX", "Mirror left to right"));
        Add(transform, Item("edit.mirrorY", "Mirror top to bottom"));
        edit.Items.Add(transform);
        Add(edit, Item("edit.unhideAll", "Show hidden objects"));
        bar.Items.Add(edit);

        var view = Menu("View");
        Add(view, Radio("view.2d", "Plan (2D)", "views", "Tab"));
        Add(view, Radio("view.3d", "3D", "views", "Tab"));
        Add(view, Radio("view.split", "Side by side", "views"));
        view.Items.Add(new MenuFlyoutSeparator());
        Add(view, Item("view.fit", "Fit design to view", "", "F"));
        Add(view, Toggle("view.grid", "Grid"));
        Add(view, Toggle("view.snapGrid", "Snap to grid", "G"));
        view.Items.Add(new MenuFlyoutSeparator());
        Add(view, Toggle("view.leftPanel", "Library sidebar"));
        Add(view, Toggle("view.rightPanel", "Inspector sidebar"));
        Add(view, Toggle("view.nativeInspector", "Windows inspector"));
        view.Items.Add(new MenuFlyoutSeparator());
        Add(view, Toggle("view.walk", "Walk", "Ctrl+W"));
        Add(view, Toggle("view.fly", "Fly", "Ctrl+F"));
        Add(view, Toggle("view.fastEdit", "Fast edit (no shadows)"));
        Add(view, Item("view.present", "Client walkthrough (full screen)", ""));
        Add(view, Item("view.media", "Media viewer", ""));
        view.Items.Add(new MenuFlyoutSeparator());
        var appearance = new MenuFlyoutSubItem { Text = "Appearance", Icon = new FontIcon { Glyph = "" } };
        Add(appearance, Radio("view.theme.dark", "Landscape Logics", "appearance"));
        Add(appearance, Radio("view.theme.light", "Daylight", "appearance"));
        Add(appearance, Radio("view.theme.blueprint", "Blueprint", "appearance"));
        Add(appearance, Radio("view.theme.terracotta", "Terracotta", "appearance"));
        Add(appearance, Radio("view.theme.dusk", "Dusk", "appearance"));
        Add(appearance, Radio("view.theme.signal", "Signal", "appearance"));
        view.Items.Add(appearance);
        bar.Items.Add(view);

        var design = Menu("Design");
        Add(design, Toggle("drawer.presentation", "Present: renders, panoramas, video"));
        Add(design, Toggle("drawer.construction", "Plans: markup, pages, PDF and DXF"));
        Add(design, Toggle("drawer.data", "Data: quantities and costs"));
        design.Items.Add(new MenuFlyoutSeparator());
        Add(design, Item("design.library", "Design Library…", ""));
        Add(design, Item("design.autoPopulate", "Auto-populate plantings…", ""));
        Add(design, Item("design.proposal", "Proposal PDF…", ""));
        bar.Items.Add(design);

        var tools = Menu("Tools");
        Add(tools, Item("tools.aiProposals", "AI design options…", ""));
        Add(tools, Item("tools.aiEdit", "Edit with AI…"));
        Add(tools, Item("tools.aiHistory", "Saved AI options and edits…"));
        Add(tools, Item("tools.assistants", "Connect ChatGPT, Claude or Codex…", ""));
        Add(tools, Item("tools.claudeDesktop", "Add Landscape Logics to Claude Desktop"));
        tools.Items.Add(new MenuFlyoutSeparator());
        var features = new MenuFlyoutSubItem { Text = "Features", Icon = new FontIcon { Glyph = "" } };
        foreach (var (id, label) in FeatureToggles) Add(features, Toggle("feature." + id, label));
        tools.Items.Add(features);
        Add(tools, Item("tools.settings", "Settings…", "", "F7"));
        bar.Items.Add(tools);

        var help = Menu("Help");
        Add(help, Item("help.shortcuts", "Keyboard shortcuts", ""));
        Add(help, Item("help.reload", "Reload design view", ""));
        Add(help, Item("help.log", "Show log file", ""));
        // For an admin to register under App Check → Manage debug tokens (MainWindow.CopyAppCheckTokenAsync). A secret.
        Add(help, Item("help.appCheckToken", "Copy App Check token for this PC", "\uE8D7"));
        help.Items.Add(new MenuFlyoutSeparator());
        Add(help, Item("help.about", "About Landscape Logics", ""));
        bar.Items.Add(help);

        // Until the page reports its state, only what works without a design is on.
        foreach (var id in EditorOnly) SetEnabled(id, false);
        SetEnabled("edit.undo", false);
        SetEnabled("edit.redo", false);
        return bar;
    }

    public void RefreshRecent()
    {
        if (_recent == null) return;
        _recent.Items.Clear();
        var files = Services.RecentFiles.List();
        foreach (var path in files)
        {
            var item = new MenuFlyoutItem { Text = Path.GetFileName(path), Tag = "file.recent:" + path };
            ToolTipService.SetToolTip(item, path);
            item.Click += (s, _) => _run((string)((MenuFlyoutItem)s).Tag);
            _recent.Items.Add(item);
        }
        if (files.Count == 0) _recent.Items.Add(new MenuFlyoutItem { Text = "No recent files", IsEnabled = false });
        else
        {
            _recent.Items.Add(new MenuFlyoutSeparator());
            var clear = new MenuFlyoutItem { Text = "Clear recent files", Tag = "file.recent.clear" };
            clear.Click += (_, _) => _run("file.recent.clear");
            _recent.Items.Add(clear);
        }
    }

    /// <summary>Shows Studio's state (apps/winui/hostMenu.ts HostMenuState) in the menus.</summary>
    public void Apply(JsonObject s)
    {
        bool B(string key) => s[key] is JsonValue v && v.TryGetValue<bool>(out var b) && b;
        string? S(string key) => s[key] is JsonValue v && v.TryGetValue<string>(out var str) ? str : null;
        var editor = S("screen") == "editor";
        var selection = s["selectionCount"] is JsonValue sc && sc.TryGetValue<int>(out var n) ? n : 0;
        var features = s["features"] as JsonObject;
        bool Feature(string id) => features?[id] is JsonValue fv && fv.TryGetValue<bool>(out var on) && on;

        foreach (var id in EditorOnly) SetEnabled(id, editor);
        foreach (var id in SelectionOnly) SetEnabled(id, editor && selection > 0);
        SetEnabled("edit.undo", editor && B("canUndo"));
        SetEnabled("edit.redo", editor && B("canRedo"));
        SetEnabled("edit.paste", editor);

        var view = S("view");
        SetChecked("view.2d", view == "2d");
        SetChecked("view.3d", view == "3d");
        SetChecked("view.split", view == "split");
        SetChecked("view.grid", B("showGrid"));
        SetChecked("view.snapGrid", B("snapToGrid"));
        SetChecked("view.leftPanel", B("leftPanel"));
        SetChecked("view.rightPanel", B("rightPanel"));
        SetChecked("view.nativeInspector", B("nativeInspector"));
        SetChecked("view.walk", S("walk") == "walk");
        SetChecked("view.fly", S("walk") == "fly");
        SetChecked("view.fastEdit", B("fastEdit"));
        var theme = NativeThemes.Resolve(S("webTheme"), S("theme"));
        SetChecked("view.theme.dark", theme == "dark");
        SetChecked("view.theme.light", theme == "light");
        SetChecked("view.theme.blueprint", theme == "blueprint");
        SetChecked("view.theme.terracotta", theme == "terracotta");
        SetChecked("view.theme.dusk", theme == "dusk");
        SetChecked("view.theme.signal", theme == "signal");
        var drawer = B("rightPanel") ? S("drawer") : null;
        SetChecked("drawer.presentation", drawer == "presentation");
        SetChecked("drawer.construction", drawer == "construction");
        SetChecked("drawer.data", drawer == "data");

        foreach (var (id, feature) in FeatureOf) SetVisible(id, Feature(feature));
        foreach (var (id, _) in FeatureToggles) SetChecked("feature." + id, Feature(id));
    }

    private void SetEnabled(string id, bool on)
    {
        if (_items.TryGetValue(id, out var item) && item is MenuFlyoutItem mi) mi.IsEnabled = on;
    }

    private void SetVisible(string id, bool on)
    {
        if (_items.TryGetValue(id, out var item)) item.Visibility = on ? Visibility.Visible : Visibility.Collapsed;
    }

    private void SetChecked(string id, bool on)
    {
        if (!_items.TryGetValue(id, out var item)) return;
        if (item is ToggleMenuFlyoutItem t) t.IsChecked = on;
        else if (item is RadioMenuFlyoutItem r) r.IsChecked = on;
    }

    private static MenuBarItem Menu(string title) => new() { Title = title };

    private void Add(MenuBarItem menu, MenuFlyoutItemBase item) => menu.Items.Add(item);

    private void Add(MenuFlyoutSubItem menu, MenuFlyoutItemBase item) => menu.Items.Add(item);

    private MenuFlyoutItem Item(string id, string text, string? glyph = null, string? keys = null)
    {
        var item = new MenuFlyoutItem { Text = text, Tag = id };
        if (glyph != null) item.Icon = new FontIcon { Glyph = glyph };
        if (keys != null) item.KeyboardAcceleratorTextOverride = keys;
        item.Click += (_, _) => _run(id);
        _items[id] = item;
        return item;
    }

    private ToggleMenuFlyoutItem Toggle(string id, string text, string? keys = null)
    {
        var item = new ToggleMenuFlyoutItem { Text = text, Tag = id };
        if (keys != null) item.KeyboardAcceleratorTextOverride = keys;
        // The page owns the state: undo the click's own tick and let the next MenuState set it.
        item.Click += (_, _) =>
        {
            item.IsChecked = !item.IsChecked;
            _run(id);
        };
        _items[id] = item;
        return item;
    }

    private RadioMenuFlyoutItem Radio(string id, string text, string group, string? keys = null)
    {
        var item = new RadioMenuFlyoutItem { Text = text, Tag = id, GroupName = group };
        if (keys != null) item.KeyboardAcceleratorTextOverride = keys;
        item.Click += (_, _) => _run(id);
        _items[id] = item;
        return item;
    }
}
