namespace LandscapeLogics;

/// <summary>A small log at %LOCALAPPDATA%\Landscape Logics\landscapelogics.log, for problems people send us.</summary>
public static class Log
{
    private static readonly object Gate = new();

    public static void Info(string message) => Write("INFO", message);

    public static void Error(string message, Exception? e = null) => Write("ERROR", e == null ? message : $"{message}: {e}");

    private static void Write(string level, string message)
    {
        try
        {
            lock (Gate)
            {
                Directory.CreateDirectory(AppPaths.DataDir);
                var path = Path.Combine(AppPaths.DataDir, "landscapelogics.log");
                if (File.Exists(path) && new FileInfo(path).Length > 2 * 1024 * 1024)
                    File.Move(path, path + ".old", overwrite: true);
                File.AppendAllText(path, $"{DateTime.Now:yyyy-MM-dd HH:mm:ss} {level} {message}{Environment.NewLine}");
            }
        }
        catch
        {
            // Logging must never take the app down.
        }
    }
}

/// <summary>Where Landscape Logics keeps its own files.</summary>
public static class AppPaths
{
    /// <summary>%LOCALAPPDATA%\Landscape Logics: settings, the WebView2 profile, the LiDAR Python environment, the log.</summary>
    public static string DataDir { get; } =
        Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Landscape Logics");

    /// <summary>Where the Tauri build of Landscape Logics for Windows kept its data (its WebView2 profile holds the projects).</summary>
    public static string TauriDataDir { get; } =
        Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "com.groundwork.windows");

    public static string WebViewDataDir => Path.Combine(DataDir, "WebView2");

    public static string ExeDir { get; } = AppContext.BaseDirectory;

    public static string WebDir => Path.Combine(ExeDir, "Web");

    public static string Documents => Environment.GetFolderPath(Environment.SpecialFolder.MyDocuments);

    public static string CapturesDir => Path.Combine(Documents, "Landscape Logics Property Captures");

    public static string Version =>
        typeof(AppPaths).Assembly.GetName().Version?.ToString(3) ?? "0.0.0";
}
