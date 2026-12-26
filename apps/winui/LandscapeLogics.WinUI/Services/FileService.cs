using System.Diagnostics;
using System.Text;
using System.Text.Json.Serialization;

namespace LandscapeLogics.Services;

public sealed record FileFilter(string Name, List<string> Extensions);

public sealed record QuickFolder(
    [property: JsonPropertyName("id")] string Id,
    [property: JsonPropertyName("name")] string Name,
    [property: JsonPropertyName("path")] string Path);

/// <summary>A file or folder in Studio's folder browser (Home → Folders). Field names match the Tauri build's.</summary>
public sealed record DirEntryInfo(
    [property: JsonPropertyName("name")] string Name,
    [property: JsonPropertyName("path")] string Path,
    [property: JsonPropertyName("is_dir")] bool IsDir,
    [property: JsonPropertyName("size")] long Size,
    [property: JsonPropertyName("modified_ms")] long ModifiedMs,
    [property: JsonPropertyName("is_project")] bool IsProject,
    [property: JsonPropertyName("is_capture")] bool IsCapture,
    [property: JsonPropertyName("is_image")] bool IsImage,
    [property: JsonPropertyName("preview")] string? Preview);

public static class FileService
{
    private static readonly string[] ImageExts = { ".jpg", ".jpeg", ".png", ".webp", ".gif", ".bmp", ".avif" };

    /// <summary>The images that best show a Property Capture folder (Windows and Landscape Logics for Mac layouts).</summary>
    private static readonly string[] CapturePreviews =
    {
        "aerial/esri_top_down.jpg",
        "aerial/apple_satellite_top_down.jpg",
        "aerial/esri_closeup.jpg",
        "contact_sheet_aerial.jpg",
        "contact_sheet_3d_orbit.jpg",
        "contact_sheet_street_level.jpg",
    };

    public static bool IsDesignFile(string path)
    {
        // .gwnative and .groundwork.json are the endings designs had before December 2026.
        var lower = path.ToLowerInvariant();
        return lower.EndsWith(".landscapelogics") || lower.EndsWith(".landscapelogics.json")
            || lower.EndsWith(".gwnative") || lower.EndsWith(".groundwork.json");
    }

    public static string ReadText(string path)
    {
        try { return File.ReadAllText(path, Encoding.UTF8); }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException)
        {
            throw new UserFacingException($"Couldn't read {path}: {e.Message}");
        }
    }

    public static void WriteText(string path, string content)
    {
        try { WriteAtomically(path, Encoding.UTF8.GetBytes(content)); }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException)
        {
            throw new UserFacingException($"Couldn't write {path}: {e.Message}");
        }
    }

    public static void WriteBytes(string path, byte[] bytes)
    {
        try { WriteAtomically(path, bytes); }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException)
        {
            throw new UserFacingException($"Couldn't write {path}: {e.Message}");
        }
    }

    /// <summary>Writes next to the target first, so a crash halfway never leaves a half-written design.</summary>
    private static void WriteAtomically(string path, byte[] bytes)
    {
        var dir = Path.GetDirectoryName(path);
        if (!string.IsNullOrEmpty(dir)) Directory.CreateDirectory(dir);
        var temp = path + ".gwtmp";
        File.WriteAllBytes(temp, bytes);
        File.Move(temp, path, overwrite: true);
    }

    public static string? ImageMime(string lower) => Path.GetExtension(lower) switch
    {
        ".jpg" or ".jpeg" => "image/jpeg",
        ".png" => "image/png",
        ".webp" => "image/webp",
        ".gif" => "image/gif",
        ".bmp" => "image/bmp",
        ".avif" => "image/avif",
        _ => null,
    };

    public static string ReadImageDataUrl(string path)
    {
        var mime = ImageMime(path.ToLowerInvariant()) ?? throw new UserFacingException($"Not an image: {path}");
        var info = new FileInfo(path);
        if (!info.Exists) throw new UserFacingException($"Couldn't find {path}");
        if (info.Length > 60L * 1024 * 1024) throw new UserFacingException($"{path} is too large to preview");
        return $"data:{mime};base64,{Convert.ToBase64String(File.ReadAllBytes(path))}";
    }

    public static List<QuickFolder> QuickFolders()
    {
        var list = new List<QuickFolder>
        {
            new("captures", "Property Captures", AppPaths.CapturesDir),
            new("documents", "Documents", AppPaths.Documents),
            new("desktop", "Desktop", Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory)),
        };
        var downloads = KnownFolders.Downloads();
        if (downloads != null) list.Add(new QuickFolder("downloads", "Downloads", downloads));
        return list;
    }

    public static List<DirEntryInfo> ListDirectory(string path)
    {
        var dir = new DirectoryInfo(path);
        if (!dir.Exists) return new List<DirEntryInfo>();
        var entries = new List<DirEntryInfo>();
        IEnumerable<FileSystemInfo> items;
        try { items = dir.EnumerateFileSystemInfos(); }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException)
        {
            throw new UserFacingException($"Couldn't read {path}: {e.Message}");
        }
        foreach (var item in items)
        {
            try
            {
                var name = item.Name;
                if (name.StartsWith('.') || name.Equals("desktop.ini", StringComparison.OrdinalIgnoreCase)) continue;
                if ((item.Attributes & FileAttributes.Hidden) != 0 && (item.Attributes & FileAttributes.Directory) == 0) continue;
                var isDir = item is DirectoryInfo;
                var lower = name.ToLowerInvariant();
                var size = item is FileInfo fi ? fi.Length : 0;
                var isProject = !isDir && IsProjectFile(item.FullName, lower, size);
                var isCapture = isDir && (File.Exists(Path.Combine(item.FullName, "context.md")) || File.Exists(Path.Combine(item.FullName, "metadata.json")));
                var isImage = !isDir && ImageExts.Any(lower.EndsWith);
                if (!isDir && !isProject && !isImage) continue;
                string? preview = null;
                if (isCapture)
                {
                    preview = CapturePreviews
                        .Select(rel => Path.Combine(item.FullName, rel.Replace('/', Path.DirectorySeparatorChar)))
                        .FirstOrDefault(File.Exists);
                }
                var modified = new DateTimeOffset(item.LastWriteTimeUtc).ToUnixTimeMilliseconds();
                entries.Add(new DirEntryInfo(name, item.FullName, isDir, size, modified, isProject, isCapture, isImage, preview));
            }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException)
            {
                // Skip entries Windows won't let us look at.
            }
        }
        return entries
            .OrderByDescending(e => e.IsProject)
            .ThenByDescending(e => e.IsCapture)
            .ThenByDescending(e => e.IsDir)
            .ThenBy(e => e.IsImage)
            .ThenBy(e => e.Name, StringComparer.OrdinalIgnoreCase)
            .ToList();
    }

    private static bool IsProjectFile(string path, string lowerName, long size)
    {
        if (IsDesignFile(lowerName)) return true;
        if (!lowerName.EndsWith(".json") || lowerName == "metadata.json" || size <= 12 || size >= 50L * 1024 * 1024) return false;
        try
        {
            using var f = File.OpenRead(path);
            var head = new byte[512];
            var n = f.Read(head, 0, head.Length);
            var s = Encoding.UTF8.GetString(head, 0, n);
            return s.Contains("\"format\"") && s.Contains("\"groundwork\"");
        }
        catch
        {
            return false;
        }
    }
}

/// <summary>Opening things with Windows: Explorer, the default app, the default browser.</summary>
public static class Shell
{
    public static void OpenInExplorer(string path)
    {
        try
        {
            if (File.Exists(path)) Process.Start("explorer.exe", $"/select,\"{path}\"");
            else if (Directory.Exists(path)) Process.Start("explorer.exe", $"\"{path}\"");
            else
            {
                var parent = Path.GetDirectoryName(path);
                if (parent != null && Directory.Exists(parent)) Process.Start("explorer.exe", $"\"{parent}\"");
                else throw new UserFacingException($"Couldn't find {path}");
            }
        }
        catch (Exception e) when (e is not UserFacingException)
        {
            throw new UserFacingException($"Couldn't open Explorer: {e.Message}");
        }
    }

    public static void OpenPath(string path)
    {
        try { Process.Start(new ProcessStartInfo(path) { UseShellExecute = true }); }
        catch (Exception e)
        {
            throw new UserFacingException($"Couldn't open {Path.GetFileName(path)}: {e.Message}");
        }
    }

    public static void OpenUrl(string url)
    {
        if (!Uri.TryCreate(url, UriKind.Absolute, out var u) || (u.Scheme != "https" && u.Scheme != "http" && u.Scheme != "mailto")) return;
        try { Process.Start(new ProcessStartInfo(u.AbsoluteUri) { UseShellExecute = true }); }
        catch (Exception e) { Log.Error($"Opening {url} failed", e); }
    }
}

internal static class KnownFolders
{
    private static readonly Guid DownloadsId = new("374DE290-123F-4565-9164-39C4925E467B");

    [System.Runtime.InteropServices.DllImport("shell32.dll", CharSet = System.Runtime.InteropServices.CharSet.Unicode)]
    private static extern int SHGetKnownFolderPath(ref Guid id, uint flags, IntPtr token, out IntPtr path);

    public static string? Downloads()
    {
        try
        {
            var id = DownloadsId;
            if (SHGetKnownFolderPath(ref id, 0, IntPtr.Zero, out var ptr) != 0) return null;
            var path = System.Runtime.InteropServices.Marshal.PtrToStringUni(ptr);
            System.Runtime.InteropServices.Marshal.FreeCoTaskMem(ptr);
            return path;
        }
        catch
        {
            var fallback = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), "Downloads");
            return Directory.Exists(fallback) ? fallback : null;
        }
    }
}
