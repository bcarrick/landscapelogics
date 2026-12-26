using System.Globalization;
using System.Text;
using System.Text.Json.Nodes;
using Microsoft.UI;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Windows.System;
using Windows.UI;

namespace LandscapeLogics;

/// <summary>
/// The native inspector at the right of the design view. The page (apps/winui/inspectorBridge.ts) renders Studio's
/// own inspector off screen and sends it here as sections, rows and controls; this pane draws them with WinUI
/// controls and sends each edit back (inspectorSet) to the handler Studio's control was given. When only values
/// changed, the controls are updated in place, so typing and dragging aren't interrupted; when the layout changed
/// (another object selected, a section opened), the pane is rebuilt.
/// </summary>
internal sealed class InspectorPane : Grid
{
    private readonly Func<HostBridge?> _bridge;
    private readonly TextBlock _title;
    private readonly Button _back;
    private readonly ScrollViewer _scroll;
    private readonly StackPanel _content;

    private string _layout = "";
    // One updater per control, in the order they were built: a values-only change calls them with the new fields.
    private readonly List<Action<JsonObject>> _updaters = new();
    private int _updateIndex;
    // True while the pane sets a control's value itself, so its change event isn't sent back to the page.
    private bool _applying;

    private static readonly Dictionary<string, JsonArray> MaterialCache = new();

    public InspectorPane(Func<HostBridge?> bridge)
    {
        _bridge = bridge;
        Width = 320;
        Visibility = Visibility.Collapsed;
        BorderThickness = new Thickness(1, 0, 0, 0);
        BorderBrush = NativeThemes.Border;
        Background = NativeThemes.Surface;
        RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });

        var head = new Grid { Padding = new Thickness(8, 8, 12, 8), ColumnSpacing = 6 };
        head.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        head.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        _back = new Button
        {
            Content = new FontIcon { Glyph = "", FontSize = 14 },
            Padding = new Thickness(8, 6, 8, 6),
            Visibility = Visibility.Collapsed,
        };
        ToolTipService.SetToolTip(_back, "Back to project settings");
        _back.Click += (_, _) => _ = Send("inspectorBack", new JsonObject());
        head.Children.Add(_back);
        _title = new TextBlock { Style = Res("SubtitleTextBlockStyle"), FontSize = 16, VerticalAlignment = VerticalAlignment.Center, TextTrimming = TextTrimming.CharacterEllipsis };
        Grid.SetColumn(_title, 1);
        head.Children.Add(_title);
        Children.Add(head);

        _content = new StackPanel { Spacing = 4, Padding = new Thickness(10, 0, 14, 16) };
        _scroll = new ScrollViewer { Content = _content, HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled };
        Grid.SetRow(_scroll, 1);
        Children.Add(_scroll);
    }

    /// <summary>The page's 'inspector' message.</summary>
    public void Apply(JsonObject payload)
    {
        if (!Bool(payload, "visible"))
        {
            Visibility = Visibility.Collapsed;
            return;
        }
        Visibility = Visibility.Visible;
        _title.Text = Str(payload, "title") ?? "Inspector";
        _back.Visibility = Bool(payload, "back") ? Visibility.Visible : Visibility.Collapsed;
        var items = payload["items"] as JsonArray ?? new JsonArray();

        var layout = Layout(items);
        if (layout == _layout && _updaters.Count > 0)
        {
            _applying = true;
            try
            {
                _updateIndex = 0;
                Walk(items, f =>
                {
                    if (_updateIndex < _updaters.Count) _updaters[_updateIndex++](f);
                });
            }
            finally { _applying = false; }
            return;
        }

        _layout = layout;
        _updaters.Clear();
        var offset = _scroll.VerticalOffset;
        _content.Children.Clear();
        _applying = true;
        try
        {
            foreach (var n in items.OfType<JsonObject>())
            {
                var el = BuildNode(n);
                if (el != null) _content.Children.Add(el);
            }
        }
        finally { _applying = false; }
        _scroll.UpdateLayout();
        _scroll.ChangeView(null, offset, null, true);
    }

    // ------------------------------------------------------------------ layout signature and traversal

    /// <summary>Everything about the pane except values: if this is unchanged, controls are updated in place.</summary>
    private static string Layout(JsonArray items)
    {
        var sb = new StringBuilder();
        void Go(JsonArray arr)
        {
            foreach (var n in arr.OfType<JsonObject>())
            {
                var t = Str(n, "t");
                sb.Append(t).Append('|');
                switch (t)
                {
                    case "section":
                        sb.Append(Str(n, "title")).Append(Bool(n, "open")).Append(Str(n, "summary")).Append('{');
                        if (n["actions"] is JsonArray a) Go(a);
                        if (n["items"] is JsonArray i) Go(i);
                        sb.Append('}');
                        break;
                    case "row":
                        sb.Append(Str(n, "label")).Append('{');
                        if (n["items"] is JsonArray r) Go(r);
                        sb.Append('}');
                        break;
                    case "note":
                        sb.Append(Str(n, "text"));
                        break;
                    case "field":
                        sb.Append(Str(n, "k"));
                        // Choices and labels are part of the layout; values aren't.
                        foreach (var key in new[] { "options", "label", "multiline", "categories", "adjust", "variant", "min", "max", "suffix", "items" })
                            if (n[key] is JsonNode v)
                                sb.Append(key).Append('=').Append(Str(n, "k") == "info" && key == "items" ? Labels(v) : v.ToJsonString());
                        break;
                }
                sb.Append(';');
            }
        }
        Go(items);
        return sb.ToString();
    }

    private static string Labels(JsonNode infoItems) =>
        string.Join(",", (infoItems as JsonArray ?? new JsonArray()).OfType<JsonObject>().Select(i => Str(i, "label")));

    /// <summary>Visits fields in the order BuildNode builds them.</summary>
    private static void Walk(JsonArray items, Action<JsonObject> visit)
    {
        foreach (var n in items.OfType<JsonObject>())
        {
            switch (Str(n, "t"))
            {
                case "section":
                    visit(n);
                    if (n["actions"] is JsonArray a) Walk(a, visit);
                    if (Bool(n, "open") && n["items"] is JsonArray i) Walk(i, visit);
                    break;
                case "row":
                    if (n["items"] is JsonArray r) Walk(r, visit);
                    break;
                case "field":
                    visit(n);
                    break;
            }
        }
    }

    // ------------------------------------------------------------------ building

    private FrameworkElement? BuildNode(JsonObject n) => Str(n, "t") switch
    {
        "section" => BuildSection(n),
        "row" => BuildRow(n),
        "note" => Note(Str(n, "text") ?? ""),
        "field" => BuildField(n),
        _ => null,
    };

    private FrameworkElement BuildSection(JsonObject n)
    {
        var field = new FieldRef(n);
        var more = Bool(n, "more");
        var header = new Grid { ColumnSpacing = 4 };
        header.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        header.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        var titleStack = new StackPanel { VerticalAlignment = VerticalAlignment.Center };
        titleStack.Children.Add(new TextBlock
        {
            Text = Str(n, "title") ?? "",
            FontWeight = more ? FontWeights.Normal : FontWeights.SemiBold,
            TextTrimming = TextTrimming.CharacterEllipsis,
        });
        var summary = Str(n, "summary");
        if (!string.IsNullOrEmpty(summary) && !Bool(n, "open"))
            titleStack.Children.Add(new TextBlock { Text = summary, Style = Res("CaptionTextBlockStyle"), Opacity = 0.7, TextTrimming = TextTrimming.CharacterEllipsis });
        header.Children.Add(titleStack);

        var expander = new Expander
        {
            HorizontalAlignment = HorizontalAlignment.Stretch,
            HorizontalContentAlignment = HorizontalAlignment.Stretch,
            IsExpanded = Bool(n, "open"),
            Header = header,
            Margin = new Thickness(0, more ? 2 : 6, 0, 0),
        };
        _updaters.Add(f => field.F = f);

        var actions = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 0, VerticalAlignment = VerticalAlignment.Center };
        if (n["actions"] is JsonArray acts)
            foreach (var a in acts.OfType<JsonObject>())
                if (BuildField(a) is { } el) actions.Children.Add(el);
        Grid.SetColumn(actions, 1);
        header.Children.Add(actions);

        var body = new StackPanel { Spacing = 6 };
        if (Bool(n, "open") && n["items"] is JsonArray items)
            foreach (var c in items.OfType<JsonObject>())
                if (BuildNode(c) is { } el) body.Children.Add(el);
        expander.Content = body;

        // Studio decides what a section holds once it's open, so opening asks the page and the pane is rebuilt.
        expander.Expanding += (_, _) => { if (!_applying && !Bool(field.F, "open")) _ = Set(field.F, true); };
        expander.Collapsed += (_, _) => { if (!_applying && Bool(field.F, "open")) _ = Set(field.F, false); };
        return expander;
    }

    private FrameworkElement BuildRow(JsonObject n)
    {
        var grid = new Grid { ColumnSpacing = 8, MinHeight = 32 };
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(108) });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        var label = new TextBlock
        {
            Text = Str(n, "label") ?? "",
            VerticalAlignment = VerticalAlignment.Center,
            TextWrapping = TextWrapping.WrapWholeWords,
            Opacity = 0.85,
        };
        var hint = Str(n, "hint");
        if (!string.IsNullOrEmpty(hint)) ToolTipService.SetToolTip(label, hint);
        grid.Children.Add(label);

        var controls = new StackPanel { Spacing = 4, VerticalAlignment = VerticalAlignment.Center };
        if (n["items"] is JsonArray items)
            foreach (var c in items.OfType<JsonObject>())
                if (BuildNode(c) is { } el) controls.Children.Add(el);
        Grid.SetColumn(controls, 1);
        grid.Children.Add(controls);
        return grid;
    }

    private FrameworkElement? BuildField(JsonObject n)
    {
        var field = new FieldRef(n);
        switch (Str(n, "k"))
        {
            case "length": return Length(field);
            case "number": return Number(field);
            case "slider": return SliderField(field);
            case "toggle": return ToggleField(field);
            case "select": return SelectField(field);
            case "segmented": return Segmented(field);
            case "color": return ColorField(field);
            case "text": return TextField(field);
            case "material": return Material(field);
            case "button": return ButtonField(field);
            case "icon": return IconField(field);
            case "info": return Info(field);
            default:
                _updaters.Add(f => field.F = f);
                return null;
        }
    }

    /// <summary>A field's latest description, so handlers built once always use the newest handler id.</summary>
    private sealed class FieldRef(JsonObject f)
    {
        public JsonObject F = f;
    }

    private FrameworkElement Length(FieldRef field)
    {
        var box = new TextBox { Text = Str(field.F, "v") ?? "", IsEnabled = !Bool(field.F, "disabled") };
        ToolTipService.SetToolTip(box, "Type a length like 12' 6\" or 3.5 m");
        void Commit()
        {
            if (box.Text != (Str(field.F, "v") ?? "")) _ = Set(field.F, box.Text);
        }
        box.LostFocus += (_, _) => Commit();
        box.KeyDown += (sender, e) =>
        {
            if (e.Key == VirtualKey.Enter) { Commit(); e.Handled = true; }
            if (e.Key == VirtualKey.Escape) { box.Text = Str(field.F, "v") ?? ""; e.Handled = true; }
        };
        _updaters.Add(f =>
        {
            field.F = f;
            if (box.FocusState == FocusState.Unfocused) box.Text = Str(f, "v") ?? "";
        });
        return box;
    }

    private FrameworkElement Number(FieldRef field)
    {
        var box = new NumberBox
        {
            Value = Num(field.F, "v") ?? 0,
            SpinButtonPlacementMode = NumberBoxSpinButtonPlacementMode.Compact,
            SmallChange = Num(field.F, "step") ?? 1,
            LargeChange = (Num(field.F, "step") ?? 1) * 10,
            Minimum = Num(field.F, "min") ?? double.MinValue,
            Maximum = Num(field.F, "max") ?? double.MaxValue,
            IsEnabled = !Bool(field.F, "disabled"),
            NumberFormatter = new Windows.Globalization.NumberFormatting.DecimalFormatter
            {
                FractionDigits = 0,
                IntegerDigits = 1,
                NumberRounder = new Windows.Globalization.NumberFormatting.IncrementNumberRounder { Increment = 0.001 },
            },
        };
        box.ValueChanged += (sender, e) =>
        {
            if (_applying || double.IsNaN(e.NewValue)) return;
            if (Math.Abs(e.NewValue - (Num(field.F, "v") ?? double.NaN)) > 1e-9) _ = Set(field.F, e.NewValue);
        };
        _updaters.Add(f =>
        {
            field.F = f;
            if (box.FocusState == FocusState.Unfocused && Num(f, "v") is { } v) box.Value = v;
        });
        var suffix = Str(field.F, "suffix");
        if (string.IsNullOrEmpty(suffix)) return box;
        var g = new Grid { ColumnSpacing = 6 };
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        g.Children.Add(box);
        var s = new TextBlock { Text = suffix, VerticalAlignment = VerticalAlignment.Center, Opacity = 0.7 };
        Grid.SetColumn(s, 1);
        g.Children.Add(s);
        return g;
    }

    private FrameworkElement SliderField(FieldRef field)
    {
        var g = new Grid { ColumnSpacing = 8 };
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(52) });
        var min = Num(field.F, "min") ?? 0;
        var max = Num(field.F, "max") ?? 1;
        var step = Num(field.F, "step") ?? 0.01;
        var slider = new Slider
        {
            Minimum = min,
            Maximum = max,
            StepFrequency = step,
            SmallChange = step,
            Value = Num(field.F, "v") ?? min,
            IsThumbToolTipEnabled = false,
            VerticalAlignment = VerticalAlignment.Center,
        };
        var shown = new TextBlock { Text = Str(field.F, "shown") ?? "", VerticalAlignment = VerticalAlignment.Center, TextAlignment = TextAlignment.Right, Opacity = 0.8 };
        slider.ValueChanged += (sender, e) =>
        {
            if (_applying) return;
            if (Math.Abs(e.NewValue - (Num(field.F, "v") ?? double.NaN)) > 1e-9) _ = Set(field.F, e.NewValue);
        };
        _updaters.Add(f =>
        {
            field.F = f;
            if (Num(f, "v") is { } v && Math.Abs(slider.Value - v) > 1e-9) slider.Value = v;
            shown.Text = Str(f, "shown") ?? "";
        });
        g.Children.Add(slider);
        Grid.SetColumn(shown, 1);
        g.Children.Add(shown);
        return g;
    }

    private FrameworkElement ToggleField(FieldRef field)
    {
        var t = new ToggleSwitch
        {
            IsOn = Bool(field.F, "v"),
            OnContent = Str(field.F, "label") ?? "",
            OffContent = Str(field.F, "label") ?? "",
            MinWidth = 0,
        };
        t.Toggled += (_, _) =>
        {
            if (!_applying && t.IsOn != Bool(field.F, "v")) _ = Set(field.F, t.IsOn);
        };
        _updaters.Add(f =>
        {
            field.F = f;
            t.IsOn = Bool(f, "v");
        });
        return t;
    }

    private FrameworkElement SelectField(FieldRef field)
    {
        var options = (field.F["options"] as JsonArray ?? new JsonArray()).OfType<JsonObject>().ToList();
        var values = options.Select(o => Str(o, "value") ?? "").ToList();
        var combo = new ComboBox { HorizontalAlignment = HorizontalAlignment.Stretch };
        foreach (var o in options) combo.Items.Add(Str(o, "label") ?? Str(o, "value") ?? "");
        combo.SelectedIndex = values.IndexOf(Str(field.F, "v") ?? "");
        combo.SelectionChanged += (_, _) =>
        {
            if (_applying || combo.SelectedIndex < 0) return;
            var v = values[combo.SelectedIndex];
            if (v != Str(field.F, "v")) _ = Set(field.F, v);
        };
        _updaters.Add(f =>
        {
            field.F = f;
            combo.SelectedIndex = values.IndexOf(Str(f, "v") ?? "");
        });
        return combo;
    }

    private FrameworkElement Segmented(FieldRef field)
    {
        var options = (field.F["options"] as JsonArray ?? new JsonArray()).OfType<JsonObject>().ToList();
        var grid = new Grid { ColumnSpacing = 2 };
        var buttons = new List<(ToggleButton b, string v)>();
        for (var i = 0; i < options.Count; i++)
        {
            var o = options[i];
            var v = Str(o, "value") ?? "";
            grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            var b = new ToggleButton
            {
                Content = new TextBlock { Text = Str(o, "label") ?? v, TextTrimming = TextTrimming.CharacterEllipsis },
                HorizontalAlignment = HorizontalAlignment.Stretch,
                Padding = new Thickness(6, 4, 6, 5),
                IsChecked = v == Str(field.F, "v"),
            };
            var tip = Str(o, "title");
            if (!string.IsNullOrEmpty(tip)) ToolTipService.SetToolTip(b, tip);
            b.Click += (_, _) =>
            {
                b.IsChecked = true;
                if (v != Str(field.F, "v")) _ = Set(field.F, v);
            };
            Grid.SetColumn(b, i);
            grid.Children.Add(b);
            buttons.Add((b, v));
        }
        _updaters.Add(f =>
        {
            field.F = f;
            foreach (var (b, v) in buttons) b.IsChecked = v == Str(f, "v");
        });
        return grid;
    }

    private FrameworkElement ColorField(FieldRef field)
    {
        var swatch = new Border { Width = 22, Height = 22, CornerRadius = new CornerRadius(4), BorderThickness = new Thickness(1), BorderBrush = NativeThemes.Border };
        var text = new TextBlock { VerticalAlignment = VerticalAlignment.Center };
        var content = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 };
        content.Children.Add(swatch);
        content.Children.Add(text);
        var button = new Button { Content = content, HorizontalAlignment = HorizontalAlignment.Stretch, HorizontalContentAlignment = HorizontalAlignment.Left };
        void Show(string? hex)
        {
            text.Text = hex ?? "";
            swatch.Background = new SolidColorBrush(ParseColor(hex) ?? Colors.Transparent);
        }
        Show(Str(field.F, "v"));
        var picker = new ColorPicker { IsAlphaEnabled = false, IsMoreButtonVisible = false, IsColorChannelTextInputVisible = true };
        var flyout = new Flyout { Content = picker };
        flyout.Opening += (_, _) =>
        {
            if (ParseColor(Str(field.F, "v")) is { } c) picker.Color = c;
        };
        // Sent when the picker closes, not on every drag step, so a colour change is one undo step.
        flyout.Closed += (_, _) =>
        {
            var hex = Hex(picker.Color);
            if (!string.Equals(hex, Str(field.F, "v"), StringComparison.OrdinalIgnoreCase)) _ = Set(field.F, hex);
        };
        button.Flyout = flyout;
        _updaters.Add(f =>
        {
            field.F = f;
            Show(Str(f, "v"));
        });
        return button;
    }

    private FrameworkElement TextField(FieldRef field)
    {
        var multiline = Bool(field.F, "multiline");
        var box = new TextBox
        {
            Text = Str(field.F, "v") ?? "",
            PlaceholderText = Str(field.F, "placeholder") ?? "",
            AcceptsReturn = multiline,
            TextWrapping = multiline ? TextWrapping.Wrap : TextWrapping.NoWrap,
            MinHeight = multiline ? 72 : 0,
        };
        box.TextChanged += (_, _) =>
        {
            if (!_applying && box.Text != (Str(field.F, "v") ?? "")) _ = Set(field.F, box.Text);
        };
        box.KeyDown += (sender, e) =>
        {
            if (e.Key == VirtualKey.Enter && !multiline && field.F["enter"] is JsonValue enter && enter.TryGetValue<long>(out var h))
            {
                _ = Send("inspectorSet", new JsonObject { ["h"] = h });
                e.Handled = true;
            }
        };
        _updaters.Add(f =>
        {
            field.F = f;
            if (box.FocusState == FocusState.Unfocused && box.Text != (Str(f, "v") ?? "")) box.Text = Str(f, "v") ?? "";
        });
        return box;
    }

    private FrameworkElement Material(FieldRef field)
    {
        var swatch = new Border { Width = 26, Height = 26, CornerRadius = new CornerRadius(4), BorderThickness = new Thickness(1), BorderBrush = NativeThemes.Border };
        var name = new TextBlock { VerticalAlignment = VerticalAlignment.Center, TextTrimming = TextTrimming.CharacterEllipsis };
        var content = new Grid { ColumnSpacing = 8 };
        content.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        content.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        content.Children.Add(swatch);
        Grid.SetColumn(name, 1);
        content.Children.Add(name);
        var button = new Button { Content = content, HorizontalAlignment = HorizontalAlignment.Stretch, HorizontalContentAlignment = HorizontalAlignment.Stretch };
        JsonArray? list = null;
        void Show(JsonObject f)
        {
            name.Text = Str(f, "name") ?? Str(f, "v") ?? "";
            ToolTipService.SetToolTip(button, name.Text);
            var id = Str(f, "v");
            var color = ParseColor(Str(f, "tint")) ?? ParseColor(list?.OfType<JsonObject>().FirstOrDefault(m => Str(m, "id") == id) is { } m ? Str(m, "color") : null);
            swatch.Background = new SolidColorBrush(color ?? NativeThemes.Current.Surface3);
        }

        // The picker: search box over a list grouped by category, from Studio's material catalog.
        var search = new AutoSuggestBox { PlaceholderText = "Search materials", QueryIcon = new SymbolIcon(Symbol.Find) };
        var results = new ListView { Height = 340, SelectionMode = ListViewSelectionMode.None, IsItemClickEnabled = true };
        var flyoutBody = new StackPanel { Width = 300, Spacing = 8 };
        flyoutBody.Children.Add(search);
        flyoutBody.Children.Add(results);
        var flyout = new Flyout { Content = flyoutBody };
        void Fill()
        {
            results.Items.Clear();
            if (list == null) return;
            var q = search.Text.Trim();
            string? group = null;
            foreach (var m in list.OfType<JsonObject>())
            {
                var mName = Str(m, "name") ?? "";
                var cat = Str(m, "category") ?? "";
                if (q.Length > 0 && !mName.Contains(q, StringComparison.OrdinalIgnoreCase) && !cat.Contains(q, StringComparison.OrdinalIgnoreCase)) continue;
                if (cat != group)
                {
                    group = cat;
                    results.Items.Add(new ListViewItem
                    {
                        Content = new TextBlock { Text = cat, Style = Res("CaptionTextBlockStyle"), FontWeight = FontWeights.SemiBold, Opacity = 0.75 },
                        IsHitTestVisible = false,
                        MinHeight = 28,
                    });
                }
                var row = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 10, Tag = Str(m, "id") };
                row.Children.Add(new Border
                {
                    Width = 20,
                    Height = 20,
                    CornerRadius = new CornerRadius(3),
                    Background = new SolidColorBrush(ParseColor(Str(m, "color")) ?? Colors.Gray),
                });
                row.Children.Add(new TextBlock
                {
                    Text = mName,
                    VerticalAlignment = VerticalAlignment.Center,
                    FontWeight = Str(m, "id") == Str(field.F, "v") ? FontWeights.SemiBold : FontWeights.Normal,
                });
                results.Items.Add(row);
            }
        }
        search.TextChanged += (_, _) => Fill();
        results.ItemClick += (sender, e) =>
        {
            if (e.ClickedItem is StackPanel { Tag: string id })
            {
                flyout.Hide();
                if (id != Str(field.F, "v")) _ = Set(field.F, new JsonObject { ["id"] = id });
            }
        };
        flyout.Opening += async (_, _) =>
        {
            search.Text = "";
            list ??= await Materials(field.F["categories"]);
            Fill();
            Show(field.F);
        };
        button.Flyout = flyout;
        _ = LoadSwatchColors();
        async Task LoadSwatchColors()
        {
            list ??= await Materials(field.F["categories"]);
            Show(field.F);
        }
        Show(field.F);

        var stack = new StackPanel { Spacing = 4 };
        stack.Children.Add(button);
        NumberBox? rot = null, scale = null;
        if (Bool(field.F, "adjust"))
        {
            var adjust = new Grid { ColumnSpacing = 6 };
            adjust.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            adjust.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            adjust.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            var tint = new Button { Content = new FontIcon { Glyph = "", FontSize = 14 }, Padding = new Thickness(8, 6, 8, 6) };
            ToolTipService.SetToolTip(tint, "Tint colour");
            var picker = new ColorPicker { IsAlphaEnabled = false, IsMoreButtonVisible = false };
            var clear = new Button { Content = "No tint" };
            var tintBody = new StackPanel { Spacing = 8 };
            tintBody.Children.Add(picker);
            tintBody.Children.Add(clear);
            var tintFlyout = new Flyout { Content = tintBody };
            var cleared = false;
            tintFlyout.Opening += (_, _) =>
            {
                cleared = false;
                picker.Color = ParseColor(Str(field.F, "tint")) ?? Colors.White;
            };
            clear.Click += (_, _) =>
            {
                cleared = true;
                tintFlyout.Hide();
                _ = Set(field.F, new JsonObject { ["tint"] = null });
            };
            tintFlyout.Closed += (_, _) =>
            {
                if (cleared) return;
                var hex = Hex(picker.Color);
                if (!string.Equals(hex, Str(field.F, "tint") ?? "#ffffff", StringComparison.OrdinalIgnoreCase))
                    _ = Set(field.F, new JsonObject { ["tint"] = hex == "#ffffff" ? null : hex });
            };
            tint.Flyout = tintFlyout;
            adjust.Children.Add(tint);
            rot = new NumberBox { Value = Num(field.F, "rot") ?? 0, SmallChange = 15, LargeChange = 90, SpinButtonPlacementMode = NumberBoxSpinButtonPlacementMode.Compact, PlaceholderText = "Rotate" };
            ToolTipService.SetToolTip(rot, "Rotate (degrees)");
            rot.ValueChanged += (sender, e) =>
            {
                if (!_applying && !double.IsNaN(e.NewValue)) _ = Set(field.F, new JsonObject { ["rot"] = e.NewValue });
            };
            Grid.SetColumn(rot, 1);
            adjust.Children.Add(rot);
            scale = new NumberBox { Value = Num(field.F, "scale") ?? 1, SmallChange = 0.1, Minimum = 0.1, Maximum = 10, SpinButtonPlacementMode = NumberBoxSpinButtonPlacementMode.Compact };
            ToolTipService.SetToolTip(scale, "Scale");
            scale.ValueChanged += (sender, e) =>
            {
                if (!_applying && !double.IsNaN(e.NewValue)) _ = Set(field.F, new JsonObject { ["scale"] = e.NewValue });
            };
            Grid.SetColumn(scale, 2);
            adjust.Children.Add(scale);
            stack.Children.Add(adjust);
        }
        _updaters.Add(f =>
        {
            field.F = f;
            Show(f);
            if (rot != null && rot.FocusState == FocusState.Unfocused) rot.Value = Num(f, "rot") ?? 0;
            if (scale != null && scale.FocusState == FocusState.Unfocused) scale.Value = Num(f, "scale") ?? 1;
        });
        return stack;
    }

    private FrameworkElement ButtonField(FieldRef field)
    {
        var b = new Button
        {
            Content = new TextBlock { Text = Str(field.F, "label") ?? "", TextWrapping = TextWrapping.WrapWholeWords },
            HorizontalAlignment = HorizontalAlignment.Stretch,
            IsEnabled = !Bool(field.F, "disabled"),
        };
        var variant = Str(field.F, "variant");
        if (variant == "primary") b.Style = Res("AccentButtonStyle");
        if (variant == "danger") b.Foreground = NativeThemes.Danger;
        var tip = Str(field.F, "tip");
        if (!string.IsNullOrEmpty(tip)) ToolTipService.SetToolTip(b, tip);
        b.Click += (_, _) => _ = Click(field.F);
        _updaters.Add(f =>
        {
            field.F = f;
            b.IsEnabled = !Bool(f, "disabled");
        });
        return b;
    }

    private static readonly Dictionary<string, string> IconGlyphs = new(StringComparer.OrdinalIgnoreCase)
    {
        ["Rotate 15°"] = "",
        ["Flip"] = "",
        ["Duplicate"] = "",
        ["Lock"] = "",
        ["Unlock"] = "",
        ["Hide"] = "",
        ["Delete"] = "",
    };

    private FrameworkElement IconField(FieldRef field)
    {
        var label = Str(field.F, "label") ?? "";
        var glyph = IconGlyphs.FirstOrDefault(p => label.StartsWith(p.Key, StringComparison.OrdinalIgnoreCase)).Value;
        var icon = new FontIcon { Glyph = glyph ?? "", FontSize = 13 };
        var b = new Button { Content = icon, Padding = new Thickness(7, 5, 7, 5), Background = new SolidColorBrush(Colors.Transparent), BorderThickness = new Thickness(0) };
        ToolTipService.SetToolTip(b, label);
        AutomationName(b, label);
        b.Click += (_, _) => _ = Click(field.F);
        _updaters.Add(f =>
        {
            field.F = f;
            var l = Str(f, "label") ?? "";
            ToolTipService.SetToolTip(b, l);
            icon.Glyph = IconGlyphs.FirstOrDefault(p => l.StartsWith(p.Key, StringComparison.OrdinalIgnoreCase)).Value ?? "";
        });
        return b;
    }

    private FrameworkElement Info(FieldRef field)
    {
        var grid = new Grid { ColumnSpacing = 10, RowSpacing = 2, Margin = new Thickness(0, 4, 0, 4) };
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        var values = new List<TextBlock>();
        var items = (field.F["items"] as JsonArray ?? new JsonArray()).OfType<JsonObject>().ToList();
        for (var i = 0; i < items.Count; i++)
        {
            grid.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
            var k = new TextBlock { Text = Str(items[i], "label") ?? "", Style = Res("CaptionTextBlockStyle"), Opacity = 0.7 };
            var v = new TextBlock { Style = Res("CaptionTextBlockStyle"), TextWrapping = TextWrapping.Wrap };
            Grid.SetRow(k, i);
            Grid.SetRow(v, i);
            Grid.SetColumn(v, 1);
            grid.Children.Add(k);
            grid.Children.Add(v);
            values.Add(v);
        }
        void Show(JsonObject f)
        {
            var now = (f["items"] as JsonArray ?? new JsonArray()).OfType<JsonObject>().ToList();
            for (var i = 0; i < values.Count && i < now.Count; i++)
            {
                values[i].Text = Str(now[i], "value") ?? "";
                values[i].Foreground = Bool(now[i], "warn") ? NativeThemes.Warning : NativeThemes.Foreground;
            }
        }
        Show(field.F);
        _updaters.Add(f =>
        {
            field.F = f;
            Show(f);
        });
        return grid;
    }

    private static TextBlock Note(string text) =>
        new() { Text = text, TextWrapping = TextWrapping.Wrap, Style = Res("CaptionTextBlockStyle"), Opacity = 0.75, Margin = new Thickness(0, 2, 0, 2) };

    // ------------------------------------------------------------------ talking to the page

    private Task Click(JsonObject f) =>
        f["raw"] is JsonValue raw && raw.TryGetValue<long>(out var r)
            ? Send("inspectorSet", new JsonObject { ["raw"] = r })
            : Set(f, (JsonNode?)null);

    private Task Set(JsonObject f, JsonNode? value)
    {
        if (f["h"] is not JsonValue h || !h.TryGetValue<long>(out var id)) return Task.CompletedTask;
        return Send("inspectorSet", new JsonObject { ["h"] = id, ["v"] = value?.DeepClone() });
    }

    private Task Set(JsonObject f, string value) => Set(f, JsonValue.Create(value));

    private Task Set(JsonObject f, double value) => Set(f, JsonValue.Create(value));

    private Task Set(JsonObject f, bool value) => Set(f, JsonValue.Create(value));

    private async Task Send(string method, JsonObject args)
    {
        try
        {
            var bridge = _bridge();
            if (bridge != null) await bridge.CallPageAsync(method, args, 15);
        }
        catch (Exception e)
        {
            Log.Error("Inspector edit failed", e);
        }
    }

    private async Task<JsonArray> Materials(JsonNode? categories)
    {
        var key = categories?.ToJsonString() ?? "all";
        if (MaterialCache.TryGetValue(key, out var cached)) return cached;
        try
        {
            var bridge = _bridge();
            if (bridge != null && await bridge.CallPageAsync("inspectorMaterials", new JsonObject { ["categories"] = categories?.DeepClone() }) is JsonArray list)
            {
                MaterialCache[key] = list;
                return list;
            }
        }
        catch (Exception e)
        {
            Log.Error("Couldn't load the material list", e);
        }
        return new JsonArray();
    }

    // ------------------------------------------------------------------ helpers

    private static string? Str(JsonObject? o, string key) =>
        o?[key] is JsonValue v ? (v.TryGetValue<string>(out var s) ? s : v.ToJsonString().Trim('"')) : null;

    private static bool Bool(JsonObject? o, string key) => o?[key] is JsonValue v && v.TryGetValue<bool>(out var b) && b;

    private static double? Num(JsonObject? o, string key) => o?[key] is JsonValue v && v.TryGetValue<double>(out var d) ? d : null;

    private static Color? ParseColor(string? hex)
    {
        if (string.IsNullOrWhiteSpace(hex)) return null;
        var h = hex.Trim().TrimStart('#');
        if (h.Length == 3) h = string.Concat(h.Select(c => $"{c}{c}"));
        if (h.Length != 6 || !int.TryParse(h, NumberStyles.HexNumber, CultureInfo.InvariantCulture, out var rgb)) return null;
        return Color.FromArgb(255, (byte)(rgb >> 16), (byte)(rgb >> 8), (byte)rgb);
    }

    private static string Hex(Color c) => $"#{c.R:x2}{c.G:x2}{c.B:x2}";

    private static void AutomationName(DependencyObject el, string name) =>
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(el, name);

    private static Style Res(string key) => (Style)Application.Current.Resources[key];

}
