using System.Diagnostics;
using System.Net.Http.Headers;
using System.Text;

namespace LandscapeLogics.Services;

/// <summary>Property Capture's folders: "&lt;address&gt;.landscapelogics", the same name Landscape Logics for Mac uses.</summary>
public static class CaptureFolders
{
    public static string CreateUnique(string baseDir, string name, string? suffix)
    {
        try
        {
            Directory.CreateDirectory(baseDir);
            var safe = SanitizeFolderName(name);
            var ext = new string((suffix ?? "").Trim().TrimStart('.').Where(c => char.IsLetterOrDigit(c) || c == '-' || c == '_').ToArray());
            var dot = ext.Length == 0 ? "" : "." + ext;
            var candidate = Path.Combine(baseDir, safe + dot);
            for (var n = 2; Directory.Exists(candidate) || File.Exists(candidate); n++)
                candidate = Path.Combine(baseDir, $"{safe} {n}{dot}");
            Directory.CreateDirectory(candidate);
            if (ext.Equals("landscapelogics", StringComparison.OrdinalIgnoreCase)) StampFolderIcon(candidate);
            return candidate;
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException)
        {
            throw new UserFacingException($"Couldn't create the capture folder: {e.Message}");
        }
    }

    /// <summary>Every file in a capture folder, as relative path + base64, so Studio can save it to the account.</summary>
    public static List<Dictionary<string, string>> ListFiles(string folder)
    {
        var root = Path.GetFullPath(folder);
        if (!Directory.Exists(root)) return [];
        var files = new List<Dictionary<string, string>>();
        foreach (var path in Directory.EnumerateFiles(root, "*", SearchOption.AllDirectories))
        {
            var rel = Path.GetRelativePath(root, path).Replace('\\', '/');
            if (rel.Equals("desktop.ini", StringComparison.OrdinalIgnoreCase)) continue;
            var info = new FileInfo(path);
            if (info.Length <= 0 || info.Length > 50L * 1024 * 1024) continue;
            files.Add(new Dictionary<string, string>
            {
                ["path"] = rel,
                ["base64"] = Convert.ToBase64String(File.ReadAllBytes(path)),
            });
        }
        return files;
    }

    public static string WriteFile(string folder, string relativePath, string? base64, string? text)
    {
        var target = folder;
        foreach (var part in relativePath.Split('/', '\\'))
        {
            if (part.Length == 0 || part == "." || part == "..") continue;
            target = Path.Combine(target, part);
        }
        try
        {
            var parent = Path.GetDirectoryName(target);
            if (parent != null) Directory.CreateDirectory(parent);
            if (base64 != null) File.WriteAllBytes(target, Convert.FromBase64String(base64));
            else if (text != null) File.WriteAllText(target, text, new UTF8Encoding(false));
            else throw new UserFacingException("Either base64Data or textData is required");
            return target;
        }
        catch (FormatException)
        {
            throw new UserFacingException("Invalid base64 data");
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException)
        {
            throw new UserFacingException($"Couldn't write {relativePath}: {e.Message}");
        }
    }

    public static string SanitizeFolderName(string raw)
    {
        var sb = new StringBuilder(raw.Length);
        foreach (var ch in raw)
        {
            if ("<>:\"/\\|?*\n\r".Contains(ch)) sb.Append('-');
            else if (!char.IsControl(ch)) sb.Append(ch);
        }
        var collapsed = string.Join(' ', sb.ToString().Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries));
        var trimmed = collapsed.Trim('.', ',', ' ');
        if (trimmed.Length > 120) trimmed = trimmed[..120];
        trimmed = trimmed.Trim('.', ',', ' ');
        return trimmed.Length == 0 ? "Property" : trimmed;
    }

    /// <summary>Gives a capture folder Landscape Logics' icon in Explorer (desktop.ini, as the Tauri build did).</summary>
    private static void StampFolderIcon(string folder)
    {
        try
        {
            var exe = Environment.ProcessPath ?? Path.Combine(AppPaths.ExeDir, "LandscapeLogics.exe");
            var ini = Path.Combine(folder, "desktop.ini");
            File.WriteAllText(ini, $"[.ShellClassInfo]\r\nIconResource={exe},0\r\nInfoTip=Landscape Logics Property Capture\r\n");
            File.SetAttributes(ini, FileAttributes.Hidden | FileAttributes.System);
            var dir = new DirectoryInfo(folder);
            dir.Attributes |= FileAttributes.ReadOnly;
        }
        catch (Exception e)
        {
            Log.Error("Setting the capture folder icon failed", e);
        }
    }
}

/// <summary>The app's own HTTP client, for map, imagery and records services that don't allow web pages to call
/// them directly (CORS).</summary>
public static class Http
{
    public sealed record Response(int Status, string ContentType, string Base64);

    private static readonly HttpClient Client = CreateClient();

    private static HttpClient CreateClient()
    {
        var handler = new SocketsHttpHandler
        {
            ConnectTimeout = TimeSpan.FromSeconds(15),
            AutomaticDecompression = System.Net.DecompressionMethods.All,
            PooledConnectionLifetime = TimeSpan.FromMinutes(5),
        };
        var client = new HttpClient(handler) { Timeout = Timeout.InfiniteTimeSpan };
        client.DefaultRequestHeaders.UserAgent.ParseAdd($"LandscapeLogicsWindows/{AppPaths.Version} (3D landscape design app)");
        return client;
    }

    public static async Task<Response> FetchAsync(string url, string? method, string? body, string? contentType, int? timeoutSecs)
    {
        if (!Uri.TryCreate(url, UriKind.Absolute, out var uri) || (uri.Scheme != "https" && uri.Scheme != "http"))
            throw new UserFacingException($"Not a web address: {url}");
        var seconds = Math.Clamp(timeoutSecs ?? 45, 5, 180);
        // `timeoutSecs` is how long to wait for a reply to start; a large download gets longer to finish.
        using var cts = new CancellationTokenSource(TimeSpan.FromSeconds(Math.Min(seconds * 4, 600)));
        using var req = new HttpRequestMessage(new HttpMethod(string.IsNullOrEmpty(method) ? "GET" : method), uri);
        if (body != null)
        {
            req.Content = new StringContent(body, Encoding.UTF8);
            if (contentType != null) req.Content.Headers.ContentType = MediaTypeHeaderValue.Parse(contentType);
        }
        try
        {
            using var resp = await Client.SendAsync(req, HttpCompletionOption.ResponseHeadersRead, cts.Token);
            var status = (int)resp.StatusCode;
            var ct = resp.Content.Headers.ContentType?.ToString() ?? "application/octet-stream";
            var limit = resp.IsSuccessStatusCode ? 32 * 1024 * 1024 : 2 * 1024 * 1024;
            await using var stream = await resp.Content.ReadAsStreamAsync(cts.Token);
            using var ms = new MemoryStream();
            var buffer = new byte[81920];
            int read;
            while ((read = await stream.ReadAsync(buffer, cts.Token)) > 0)
            {
                if (ms.Length + read > limit)
                {
                    if (resp.IsSuccessStatusCode) throw new UserFacingException($"The reply from {uri.Host} is too large");
                    break;
                }
                ms.Write(buffer, 0, read);
            }
            return new Response(status, ct, Convert.ToBase64String(ms.GetBuffer(), 0, (int)ms.Length));
        }
        catch (OperationCanceledException)
        {
            throw new UserFacingException($"Network error for {url}: timed out");
        }
        catch (HttpRequestException e)
        {
            throw new UserFacingException($"Network error for {url}: {e.Message}");
        }
    }
}

/// <summary>Runs a program in the background, without a console window.</summary>
internal static class BackgroundProcess
{
    public static ProcessStartInfo Info(string program, IEnumerable<string> args)
    {
        var psi = new ProcessStartInfo(program)
        {
            UseShellExecute = false,
            CreateNoWindow = true,
            RedirectStandardOutput = true,
            RedirectStandardError = true,
            RedirectStandardInput = true,
            StandardOutputEncoding = Encoding.UTF8,
            StandardErrorEncoding = Encoding.UTF8,
        };
        foreach (var a in args) psi.ArgumentList.Add(a);
        psi.Environment["PYTHONUTF8"] = "1";
        psi.Environment["PYTHONIOENCODING"] = "utf-8";
        psi.Environment["PIP_DISABLE_PIP_VERSION_CHECK"] = "1";
        return psi;
    }
}
