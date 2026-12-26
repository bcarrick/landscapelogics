using System.Globalization;
using System.Text.Json.Nodes;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Shapes;
using Windows.UI;

namespace LandscapeLogics;

/// <summary>
/// Title-bar flyout for the 2D plan layers. The rows, counts and on/off state come from Studio
/// (apps/winui/hostMenu.ts planLayers), which is the same list as the plan's Layers popover.
/// Turning a switch sends a menu command; the page hides those object types in the 2D plan only.
/// The choice is not saved.
/// </summary>
internal sealed class PlanLayersButton
{
    public Button Root => _button;

    private readonly Button _button;
    private readonly Flyout _flyout;
    private readonly Action<string> _run;
    private readonly List<Row> _rows = new();
    private readonly Dictionary<string, ToggleSwitch> _switches = new();
    private readonly Dictionary<string, TextBlock> _counts = new();
    private readonly Dictionary<string, Button> _solos = new();
    private Button? _showAll;
    private string _builtIds = "";
    private bool _open;
    private bool _anyHidden;
    private int _hiddenGroups;
    private bool _applying;

    private sealed class Row
    {
        public string Id = "";
        public string Label = "";
        public string Color = "#888888";
        public int Count;
        public bool Hidden;
        public bool Solo;
    }

    public PlanLayersButton(Action<string> run)
    {
        _run = run;
        _button = new Button
        {
            Content = "Layers",
            VerticalAlignment = VerticalAlignment.Center,
            Margin = new Thickness(4, 0, 0, 0),
            Padding = new Thickness(10, 4, 10, 4),
            Visibility = Visibility.Collapsed,
        };
        AutomationProperties.SetName(_button, "2D Plan Layers");
        ToolTipService.SetToolTip(_button, "Show, hide, or solo layers in the 2D plan. The 3D view stays as it is.");
        _flyout = new Flyout { Placement = FlyoutPlacementMode.BottomEdgeAlignedLeft };
        _flyout.Opening += (_, _) =>
        {
            _open = true;
            Rebuild();
        };
        _flyout.Closed += (_, _) => _open = false;
        _button.Flyout = _flyout;
    }

    public void Apply(JsonObject state)
    {
        var layers = state["planLayers"] as JsonObject;
        var enabled = layers != null && Flag(layers, "enabled");
        _hiddenGroups = layers == null ? 0 : Int(layers, "hiddenGroupCount");
        _anyHidden = layers != null && Flag(layers, "anyHidden");
        _rows.Clear();
        if (layers?["groups"] is JsonArray groups)
        {
            foreach (var node in groups)
            {
                if (node is not JsonObject g) continue;
                var id = Str(g, "id");
                if (id.Length == 0) continue;
                _rows.Add(new Row
                {
                    Id = id,
                    Label = Str(g, "label"),
                    Color = Str(g, "color") is { Length: > 0 } color ? color : "#888888",
                    Count = Int(g, "count"),
                    Hidden = Flag(g, "hidden"),
                    Solo = Flag(g, "solo"),
                });
            }
        }

        _button.Visibility = enabled ? Visibility.Visible : Visibility.Collapsed;
        _button.Content = _hiddenGroups > 0 ? $"Layers ({_hiddenGroups} off)" : "Layers";
        _button.Foreground = _hiddenGroups > 0 ? NativeThemes.AccentBright : NativeThemes.Foreground;
        if (!enabled)
        {
            if (_open) _flyout.Hide();
            return;
        }
        if (!_open) return;
        var ids = string.Join(",", _rows.ConvertAll(r => r.Id));
        if (ids != _builtIds) Rebuild();
        else Sync();
    }

    private void Rebuild()
    {
        _switches.Clear();
        _counts.Clear();
        _solos.Clear();
        _builtIds = string.Join(",", _rows.ConvertAll(r => r.Id));

        var stack = new StackPanel { Spacing = 8, Width = 340 };
        var head = new Grid();
        head.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        head.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        var title = new TextBlock { Text = "2D Plan Layers", FontWeight = FontWeights.SemiBold, VerticalAlignment = VerticalAlignment.Center };
        _showAll = new Button { Content = "Show all", Padding = new Thickness(8, 2, 8, 2) };
        _showAll.Click += (_, _) => _run("view.planLayers.showAll");
        Grid.SetColumn(_showAll, 1);
        head.Children.Add(title);
        head.Children.Add(_showAll);
        stack.Children.Add(head);
        stack.Children.Add(new TextBlock
        {
            Text = "Hide overlapping layers in 2D while keeping them visible in 3D.",
            TextWrapping = TextWrapping.Wrap,
            Opacity = 0.75,
            FontSize = 12,
        });

        foreach (var row in _rows)
        {
            var line = new Grid { ColumnSpacing = 8 };
            line.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            line.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            line.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            line.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            line.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

            var sw = new ToggleSwitch
            {
                IsOn = !row.Hidden,
                MinWidth = 0,
                OffContent = "",
                OnContent = "",
                VerticalAlignment = VerticalAlignment.Center,
            };
            AutomationProperties.SetName(sw, row.Hidden ? "Show " + row.Label : "Hide " + row.Label);
            var id = row.Id;
            sw.Toggled += (_, _) =>
            {
                if (_applying) return;
                _run("view.planLayers.toggle." + id);
            };
            _switches[id] = sw;

            var dot = new Ellipse
            {
                Width = 8,
                Height = 8,
                Fill = new SolidColorBrush(ParseHex(row.Color)),
                VerticalAlignment = VerticalAlignment.Center,
            };
            var name = new TextBlock { Text = row.Label, VerticalAlignment = VerticalAlignment.Center, TextTrimming = TextTrimming.CharacterEllipsis };
            var count = new TextBlock
            {
                Text = row.Count.ToString(),
                VerticalAlignment = VerticalAlignment.Center,
                Opacity = 0.7,
                FontSize = 12,
                MinWidth = 16,
                TextAlignment = TextAlignment.Right,
            };
            _counts[id] = count;
            var solo = new Button { Content = "Solo", Padding = new Thickness(8, 2, 8, 2), VerticalAlignment = VerticalAlignment.Center };
            solo.Click += (_, _) => _run("view.planLayers.solo." + id);
            _solos[id] = solo;

            Grid.SetColumn(dot, 1);
            Grid.SetColumn(name, 2);
            Grid.SetColumn(count, 3);
            Grid.SetColumn(solo, 4);
            line.Children.Add(sw);
            line.Children.Add(dot);
            line.Children.Add(name);
            line.Children.Add(count);
            line.Children.Add(solo);
            stack.Children.Add(line);
        }

        _flyout.Content = stack;
        Sync();
    }

    private void Sync()
    {
        _applying = true;
        try
        {
            foreach (var row in _rows)
            {
                if (_switches.TryGetValue(row.Id, out var sw))
                {
                    sw.IsOn = !row.Hidden;
                    AutomationProperties.SetName(sw, row.Hidden ? "Show " + row.Label : "Hide " + row.Label);
                }
                if (_counts.TryGetValue(row.Id, out var count)) count.Text = row.Count.ToString();
                if (_solos.TryGetValue(row.Id, out var solo))
                {
                    solo.Foreground = row.Solo ? NativeThemes.AccentBright : NativeThemes.Foreground2;
                    ToolTipService.SetToolTip(solo, row.Solo ? "Exit solo" : "Solo this layer in 2D");
                }
            }
            if (_showAll != null) _showAll.Visibility = _anyHidden ? Visibility.Visible : Visibility.Collapsed;
        }
        finally
        {
            _applying = false;
        }
    }

    private static bool Flag(JsonObject o, string key) => o[key] is JsonValue v && v.TryGetValue<bool>(out var b) && b;
    private static int Int(JsonObject o, string key) => o[key] is JsonValue v && v.TryGetValue<int>(out var n) ? n : 0;
    private static string Str(JsonObject o, string key)
    {
        if (o[key] is JsonValue v && v.TryGetValue<string>(out string? s) && !string.IsNullOrEmpty(s)) return s;
        return "";
    }

    private static Color ParseHex(string hex)
    {
        var s = hex.Trim().TrimStart('#');
        if (s.Length != 6 || !uint.TryParse(s, NumberStyles.HexNumber, CultureInfo.InvariantCulture, out var v))
            return Color.FromArgb(255, 136, 136, 136);
        return Color.FromArgb(255, (byte)(v >> 16), (byte)(v >> 8), (byte)v);
    }
}
