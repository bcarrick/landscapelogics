using System.Runtime.InteropServices;
using System.Text.Json;
using Microsoft.Win32;

namespace LandscapeLogics.Services;

/// <summary>Makes .landscapelogics files open in Landscape Logics, with Landscape Logics' document icon (for the signed-in user only,
/// no admin prompt). The installer sets the same keys; this keeps them pointing at this copy of LandscapeLogics.exe.</summary>
public static class FileAssociations
{
    private const string ProgId = "LandscapeLogics.Design";

    /// <summary>The registry entry builds from before December 2026 made; removed once ours is in place.</summary>
    private const string LegacyProgId = "Groundwork.gwnative";

    /// <summary>Today's ending, and the one designs had before December 2026.</summary>
    private static readonly string[] Extensions = { ".landscapelogics", ".gwnative" };

    [DllImport("shell32.dll")]
    private static extern void SHChangeNotify(int eventId, uint flags, IntPtr item1, IntPtr item2);

    public static void Ensure()
    {
        try
        {
            var exe = Environment.ProcessPath;
            if (exe == null) return;
            var docIcon = Path.Combine(AppPaths.ExeDir, "document.ico");
            var iconValue = File.Exists(docIcon) ? $"{docIcon},0" : $"{exe},0";
            var openCommand = $"\"{exe}\" \"%1\"";

            using var classes = Registry.CurrentUser.CreateSubKey(@"Software\Classes");
            var previousCommand = classes.OpenSubKey($@"{ProgId}\shell\open\command")?.GetValue("") as string;
            var previousIcon = classes.OpenSubKey($@"{ProgId}\DefaultIcon")?.GetValue("") as string;

            foreach (var extension in Extensions)
            {
                using var ext = classes.CreateSubKey(extension);
                ext.SetValue("", ProgId);
                ext.SetValue("Content Type", "application/x-landscapelogics");
            }
            using (var prog = classes.CreateSubKey(ProgId))
            {
                prog.SetValue("", "Landscape Logics Design");
                using (var icon = prog.CreateSubKey("DefaultIcon")) icon.SetValue("", iconValue);
                using (var cmd = prog.CreateSubKey(@"shell\open\command")) cmd.SetValue("", openCommand);
            }
            // Open With → Landscape Logics for .landscapelogics.json, without taking over every .json file.
            using (var openWith = classes.CreateSubKey(@".json\OpenWithProgids"))
            {
                openWith.SetValue(ProgId, "");
                openWith.DeleteValue(LegacyProgId, throwOnMissingValue: false);
            }
            classes.DeleteSubKeyTree(LegacyProgId, throwOnMissingSubKey: false);

            if (previousCommand != openCommand || previousIcon != iconValue)
                SHChangeNotify(0x08000000, 0, IntPtr.Zero, IntPtr.Zero); // SHCNE_ASSOCCHANGED
        }
        catch (Exception e)
        {
            Log.Error("Registering .landscapelogics files failed", e);
        }
    }
}

/// <summary>File → Open Recent: the design files opened or saved most recently.</summary>
public static class RecentFiles
{
    private const int Max = 10;
    private static readonly object Gate = new();

    public static List<string> List()
    {
        lock (Gate) return Settings.Load().RecentFiles.Where(File.Exists).ToList();
    }

    public static void Add(string path)
    {
        lock (Gate)
        {
            var s = Settings.Load();
            s.RecentFiles.RemoveAll(p => string.Equals(p, path, StringComparison.OrdinalIgnoreCase));
            s.RecentFiles.Insert(0, path);
            if (s.RecentFiles.Count > Max) s.RecentFiles.RemoveRange(Max, s.RecentFiles.Count - Max);
            Settings.Save(s);
        }
    }

    public static void Remove(string path)
    {
        lock (Gate)
        {
            var s = Settings.Load();
            s.RecentFiles.RemoveAll(p => string.Equals(p, path, StringComparison.OrdinalIgnoreCase));
            Settings.Save(s);
        }
    }

    public static void Clear()
    {
        lock (Gate)
        {
            var s = Settings.Load();
            s.RecentFiles.Clear();
            Settings.Save(s);
        }
    }
}

/// <summary>The window's own settings (%LOCALAPPDATA%\Landscape Logics\settings.json). Studio keeps its settings in the page.</summary>
public sealed class Settings
{
    public int? WindowWidth { get; set; }
    public int? WindowHeight { get; set; }
    public bool Maximized { get; set; }
    public List<string> RecentFiles { get; set; } = new();

    private static string FilePath => Path.Combine(AppPaths.DataDir, "settings.json");

    public static Settings Load()
    {
        try
        {
            if (File.Exists(FilePath)) return JsonSerializer.Deserialize<Settings>(File.ReadAllText(FilePath)) ?? new Settings();
        }
        catch (Exception e)
        {
            Log.Error("Reading settings failed", e);
        }
        return new Settings();
    }

    public static void Save(Settings s)
    {
        try
        {
            Directory.CreateDirectory(AppPaths.DataDir);
            var temp = FilePath + ".tmp";
            File.WriteAllText(temp, JsonSerializer.Serialize(s, new JsonSerializerOptions { WriteIndented = true }));
            File.Move(temp, FilePath, overwrite: true);
        }
        catch (Exception e)
        {
            Log.Error("Saving settings failed", e);
        }
    }
}

/// <summary>
/// The Tauri build of Landscape Logics for Windows kept everything Studio stores on the computer (projects not yet synced,
/// settings, API keys, media) in its WebView2 profile. On first start, Landscape Logics copies that profile so it all
/// opens here; the page is served from the same address (http://tauri.localhost), so the browser storage matches.
/// The old profile is left as it was.
/// </summary>
public static class ProfileMigration
{
    private static string TauriProfile => Path.Combine(AppPaths.TauriDataDir, "EBWebView");

    private static string Marker => Path.Combine(AppPaths.DataDir, "profile-migrated");

    public static bool NeedsMigration() =>
        !File.Exists(Marker) && !Directory.Exists(AppPaths.WebViewDataDir) && Directory.Exists(TauriProfile);

    public static void CopyTauriProfile()
    {
        try
        {
            Directory.CreateDirectory(AppPaths.DataDir);
            var temp = AppPaths.WebViewDataDir + ".copying";
            if (Directory.Exists(temp)) Directory.Delete(temp, recursive: true);
            CopyDirectory(TauriProfile, temp);
            Directory.Move(temp, AppPaths.WebViewDataDir);
            File.WriteAllText(Marker, DateTime.UtcNow.ToString("o"));
            Log.Info("Copied the Tauri build's WebView2 profile");
        }
        catch (Exception e)
        {
            // Projects synced to the account still come back after sign-in, so start fresh rather than fail.
            Log.Error("Copying the previous Landscape Logics profile failed", e);
            try { File.WriteAllText(Marker, "failed " + DateTime.UtcNow.ToString("o")); } catch { }
        }
    }

    private static void CopyDirectory(string from, string to)
    {
        Directory.CreateDirectory(to);
        foreach (var file in Directory.EnumerateFiles(from))
        {
            var name = Path.GetFileName(file);
            // Lock and crash files belong to the running browser, not to the data.
            if (name is "lockfile" or "LOCK" or "SingletonLock" || name.EndsWith(".tmp", StringComparison.OrdinalIgnoreCase)) continue;
            try
            {
                using var src = new FileStream(file, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete);
                using var dst = File.Create(Path.Combine(to, name));
                src.CopyTo(dst);
            }
            catch (IOException e)
            {
                Log.Error($"Skipped {file} while copying the profile", e);
            }
        }
        foreach (var dir in Directory.EnumerateDirectories(from))
        {
            var name = Path.GetFileName(dir);
            if (name is "Crashpad" or "GrShaderCache" or "ShaderCache" or "GraphiteDawnCache" or "Code Cache" or "GPUCache") continue;
            CopyDirectory(dir, Path.Combine(to, name));
        }
    }
}
