using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Windows.UI;

namespace LandscapeLogics;

/// <summary>Exact Studio theme ids and the native WinUI resources derived from each Studio palette.</summary>
internal sealed record NativeTheme(
    string Id,
    string Name,
    ElementTheme RequestedTheme,
    Color Background,
    Color Bar,
    Color Surface,
    Color Surface2,
    Color Surface3,
    Color Border,
    Color BorderStrong,
    Color Foreground,
    Color Foreground2,
    Color Foreground3,
    Color Accent,
    Color Accent2,
    Color AccentBright,
    Color OnAccent,
    double CardRadius)
{
    public bool IsDark => RequestedTheme == ElementTheme.Dark;
}

/// <summary>One live set of brushes used by the native window, menus, cards, inspector and capture window.</summary>
internal static class NativeThemes
{
    private const string DefaultId = "dark";
    private static readonly Dictionary<string, NativeTheme> Themes = new(StringComparer.Ordinal)
    {
        ["dark"] = new(
            "dark", "Landscape Logics", ElementTheme.Dark,
            Hex("#131715"), Hex("#171c19"), Hex("#1b201d"), Hex("#232a26"), Hex("#2d3631"),
            Hex("#2e3732"), Hex("#3d4942"),
            Hex("#f0f4f1"), Hex("#aebbb3"), Hex("#89988f"),
            Hex("#2e6b4f"), Hex("#3b8262"), Hex("#a4d9b6"), Hex("#ffffff"), 10),
        ["light"] = new(
            "light", "Daylight", ElementTheme.Light,
            Hex("#edf1f7"), Hex("#f9fbff"), Hex("#ffffff"), Hex("#f3f6fa"), Hex("#dee6f1"),
            Hex("#c9d3e0"), Hex("#9eacbe"),
            Hex("#11223d"), Hex("#354866"), Hex("#4b607a"),
            Hex("#174fc1"), Hex("#103f9e"), Hex("#143f9e"), Hex("#ffffff"), 12),
        ["blueprint"] = new(
            "blueprint", "Blueprint", ElementTheme.Dark,
            Hex("#081529"), Hex("#0b1b30"), Hex("#10223a"), Hex("#182f4a"), Hex("#233f5b"),
            Hex("#34536d"), Hex("#63859c"),
            Hex("#f1f8ff"), Hex("#c5dcee"), Hex("#a4c2d9"),
            Hex("#72dbfa"), Hex("#a7eaff"), Hex("#8de5ff"), Hex("#09253e"), 4),
        ["terracotta"] = new(
            "terracotta", "Terracotta", ElementTheme.Light,
            Hex("#f4eadc"), Hex("#faf2e6"), Hex("#fffbf3"), Hex("#f5eade"), Hex("#ead8c7"),
            Hex("#d3c1b2"), Hex("#b69d8c"),
            Hex("#35251f"), Hex("#584237"), Hex("#695043"),
            Hex("#973f27"), Hex("#78311e"), Hex("#84351f"), Hex("#fffaf2"), 6),
        ["dusk"] = new(
            "dusk", "Dusk", ElementTheme.Dark,
            Hex("#1a1225"), Hex("#21172e"), Hex("#291d37"), Hex("#342542"), Hex("#493554"),
            Hex("#644a70"), Hex("#8c6d97"),
            Hex("#fff4ff"), Hex("#e2cde8"), Hex("#cdb4d4"),
            Hex("#edabdf"), Hex("#f7c7ed"), Hex("#f8bce9"), Hex("#36152f"), 16),
        ["signal"] = new(
            "signal", "Signal", ElementTheme.Dark,
            Hex("#080808"), Hex("#000000"), Hex("#121212"), Hex("#1d1d1d"), Hex("#303030"),
            Hex("#838383"), Hex("#c9c9c9"),
            Hex("#ffffff"), Hex("#f4f4f4"), Hex("#dedede"),
            Hex("#ffe24a"), Hex("#fff09b"), Hex("#ffea70"), Hex("#101010"), 2),
    };

    private static ResourceDictionary? _resources;
    /// <summary>The brush keys point at the live brush objects above, so they are inserted once; a theme change only
    /// updates each brush's Color. Re-inserting a brush that elements already use throws 0x800F0902 in WinUI.</summary>
    private static bool _brushesInstalled;
    private static readonly SolidColorBrush BackgroundValue = new();
    private static readonly SolidColorBrush BarValue = new();
    private static readonly SolidColorBrush SurfaceValue = new();
    private static readonly SolidColorBrush Surface2Value = new();
    private static readonly SolidColorBrush Surface3Value = new();
    private static readonly SolidColorBrush BorderValue = new();
    private static readonly SolidColorBrush BorderStrongValue = new();
    private static readonly SolidColorBrush ForegroundValue = new();
    private static readonly SolidColorBrush Foreground2Value = new();
    private static readonly SolidColorBrush Foreground3Value = new();
    private static readonly SolidColorBrush AccentValue = new();
    private static readonly SolidColorBrush Accent2Value = new();
    private static readonly SolidColorBrush AccentBrightValue = new();
    private static readonly SolidColorBrush OnAccentValue = new();
    private static readonly SolidColorBrush DangerValue = new(Hex("#c7474f"));
    private static readonly SolidColorBrush WarningValue = new(Hex("#d28a20"));
    private static readonly SolidColorBrush SuccessValue = new(Hex("#27875d"));
    private static readonly SolidColorBrush SuccessSoftValue = new();
    private static readonly SolidColorBrush OverlayValue = new(Color.FromArgb(0xaa, 0, 0, 0));

    public static NativeTheme Current { get; private set; } = Themes[DefaultId];
    public static Brush Background => BackgroundValue;
    public static Brush Bar => BarValue;
    public static Brush Surface => SurfaceValue;
    public static Brush Surface2 => Surface2Value;
    public static Brush Surface3 => Surface3Value;
    public static Brush Border => BorderValue;
    public static Brush BorderStrong => BorderStrongValue;
    public static Brush Foreground => ForegroundValue;
    public static Brush Foreground2 => Foreground2Value;
    public static Brush Foreground3 => Foreground3Value;
    public static Brush Accent => AccentValue;
    public static Brush Accent2 => Accent2Value;
    public static Brush AccentBright => AccentBrightValue;
    public static Brush OnAccent => OnAccentValue;
    public static Brush Danger => DangerValue;
    public static Brush Warning => WarningValue;
    public static Brush Success => SuccessValue;
    public static Brush SuccessSoft => SuccessSoftValue;
    public static Brush Overlay => OverlayValue;
    public static Color AccentColor => AccentValue.Color;
    public static Color AccentBrightColor => AccentBrightValue.Color;
    public static Color DangerColor => DangerValue.Color;

    /// <summary>Initialize the live brush objects after WinUI's control resources have been merged.</summary>
    public static void Initialize(ResourceDictionary resources)
    {
        _resources = resources;
        Apply(DefaultId);
        Set(resources, "LandscapeLogicsBackgroundBrush", BackgroundValue);
        Set(resources, "LandscapeLogicsBarBrush", BarValue);
        Set(resources, "LandscapeLogicsSurfaceBrush", SurfaceValue);
        Set(resources, "LandscapeLogicsSurface2Brush", Surface2Value);
        Set(resources, "LandscapeLogicsSurface3Brush", Surface3Value);
        Set(resources, "LandscapeLogicsBorderBrush", BorderValue);
        Set(resources, "LandscapeLogicsBorderStrongBrush", BorderStrongValue);
        Set(resources, "LandscapeLogicsAccentBrush", AccentValue);
        Set(resources, "LandscapeLogicsAccent2Brush", Accent2Value);
        Set(resources, "LandscapeLogicsAccentBrightBrush", AccentBrightValue);
        Set(resources, "LandscapeLogicsOnAccentBrush", OnAccentValue);
    }

    /// <summary>Resolve the exact webTheme id, falling back to the legacy light/dark config.theme value.</summary>
    public static string Resolve(string? webTheme, string? legacyTheme)
    {
        if (webTheme != null && Themes.ContainsKey(webTheme)) return webTheme;
        return legacyTheme != null && Themes.ContainsKey(legacyTheme) ? legacyTheme : DefaultId;
    }

    public static NativeTheme Apply(string? id)
    {
        if (id == null || !Themes.TryGetValue(id, out var theme)) theme = Themes[DefaultId];
        Current = theme;
        BackgroundValue.Color = theme.Background;
        BarValue.Color = theme.Bar;
        SurfaceValue.Color = theme.Surface;
        Surface2Value.Color = theme.Surface2;
        Surface3Value.Color = theme.Surface3;
        BorderValue.Color = theme.Border;
        BorderStrongValue.Color = theme.BorderStrong;
        ForegroundValue.Color = theme.Foreground;
        Foreground2Value.Color = theme.Foreground2;
        Foreground3Value.Color = theme.Foreground3;
        AccentValue.Color = theme.Accent;
        Accent2Value.Color = theme.Accent2;
        AccentBrightValue.Color = theme.AccentBright;
        OnAccentValue.Color = theme.OnAccent;
        DangerValue.Color = theme.IsDark ? Hex("#ff767d") : Hex("#982b35");
        WarningValue.Color = theme.IsDark ? Hex("#ffc66f") : Hex("#804400");
        SuccessValue.Color = theme.IsDark ? Hex("#80dca4") : Hex("#146443");
        SuccessSoftValue.Color = Alpha(SuccessValue.Color, 0x30);
        if (_resources != null)
        {
            try { InstallAccentResources(_resources); }
            catch (Exception e) { Log.Error($"Installing the {theme.Id} theme resources failed", e); }
        }
        return theme;
    }

    private static void InstallAccentResources(ResourceDictionary resources)
    {
        // Colors are plain values, so they can be replaced on every theme change.
        Set(resources, "SystemAccentColor", Current.Accent);
        Set(resources, "SystemAccentColorDark1", Current.Accent2);
        Set(resources, "SystemAccentColorDark2", Current.Accent2);
        Set(resources, "SystemAccentColorDark3", Current.Accent2);
        Set(resources, "SystemAccentColorLight1", Current.AccentBright);
        Set(resources, "SystemAccentColorLight2", Current.AccentBright);
        Set(resources, "SystemAccentColorLight3", Current.AccentBright);

        // The brushes are the live objects whose Color Apply has just updated: insert them only once.
        if (_brushesInstalled) return;
        _brushesInstalled = true;
        Set(resources, "AccentFillColorDefaultBrush", AccentValue);
        Set(resources, "AccentFillColorSecondaryBrush", Accent2Value);
        Set(resources, "AccentFillColorTertiaryBrush", AccentBrightValue);
        Set(resources, "AccentFillColorDisabledBrush", Surface3Value);
        Set(resources, "AccentTextFillColorPrimaryBrush", AccentBrightValue);
        Set(resources, "AccentTextFillColorSecondaryBrush", AccentValue);
        Set(resources, "AccentTextFillColorTertiaryBrush", Accent2Value);
        Set(resources, "AccentTextFillColorDisabledBrush", Foreground3Value);
        Set(resources, "TextOnAccentFillColorPrimaryBrush", OnAccentValue);
        Set(resources, "TextOnAccentFillColorSecondaryBrush", OnAccentValue);
        Set(resources, "TextOnAccentFillColorDisabledBrush", Foreground3Value);
        Set(resources, "TextFillColorPrimaryBrush", ForegroundValue);
        Set(resources, "TextFillColorSecondaryBrush", Foreground2Value);
        Set(resources, "TextFillColorTertiaryBrush", Foreground3Value);
        Set(resources, "CardBackgroundFillColorDefaultBrush", SurfaceValue);
        Set(resources, "CardStrokeColorDefaultBrush", BorderValue);
        Set(resources, "LayerFillColorDefaultBrush", SurfaceValue);
        Set(resources, "ControlFillColorDefaultBrush", Surface2Value);
        Set(resources, "ControlFillColorSecondaryBrush", Surface3Value);
        Set(resources, "ControlStrokeColorDefaultBrush", BorderStrongValue);
    }

    /// <summary>Sets one resource, skipping a key that already holds this value and logging (not throwing) on failure,
    /// so a theme resource can never stop Landscape Logics from starting.</summary>
    private static void Set(ResourceDictionary resources, string key, object value)
    {
        try
        {
            if (resources.TryGetValue(key, out var existing) && Equals(existing, value)) return;
            resources[key] = value;
        }
        catch (Exception e)
        {
            Log.Error($"Setting theme resource {key} failed", e);
        }
    }

    public static CornerRadius CardCorners() => new(Current.CardRadius);

    public static Color Alpha(Color color, byte alpha) => Color.FromArgb(alpha, color.R, color.G, color.B);

    private static Color Hex(string hex)
    {
        var value = Convert.ToUInt32(hex.TrimStart('#'), 16);
        return Color.FromArgb(255, (byte)(value >> 16), (byte)(value >> 8), (byte)value);
    }
}
