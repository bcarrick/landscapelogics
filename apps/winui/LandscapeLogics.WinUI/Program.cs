using Microsoft.UI.Dispatching;
using Microsoft.UI.Xaml;
using Microsoft.Windows.AppLifecycle;

namespace LandscapeLogics;

/// <summary>
/// Starts Landscape Logics. Only one copy runs: opening a .landscapelogics file while Landscape Logics is already open hands the file to
/// the open window instead of starting a second one.
/// </summary>
public static class Program
{
    private const string InstanceKey = "LandscapeLogics.Windows.Main";

    [STAThread]
    private static int Main(string[] args)
    {
        // A failure before the App's UnhandledException handler exists (or a startup crash outside XAML) would otherwise
        // close this windowless exe without a trace: log it to landscapelogics.log, then let it crash as before.
        try
        {
            // The installer's "Add Landscape Logics to Claude Desktop" option: do only that, without opening a window.
            if (args.Any(a => a.Equals("--add-claude-connector", StringComparison.OrdinalIgnoreCase)))
            {
                var outcome = Services.ClaudeDesktop.AddConnector();
                Log.Info("--add-claude-connector: " + outcome.Message);
                return outcome.Ok ? 0 : 1;
            }

            WinRT.ComWrappersSupport.InitializeComWrappers();

            var mainInstance = AppInstance.FindOrRegisterForKey(InstanceKey);
            if (!mainInstance.IsCurrent)
            {
                var activation = AppInstance.GetCurrent().GetActivatedEventArgs();
                // RedirectActivationToAsync must not block this STA thread's message pump, so wait on another thread.
                var done = new ManualResetEvent(false);
                Task.Run(async () =>
                {
                    try { await mainInstance.RedirectActivationToAsync(activation); }
                    finally { done.Set(); }
                });
                done.WaitOne(TimeSpan.FromSeconds(10));
                return 0;
            }

            StartupArgs.Capture(args);
            mainInstance.Activated += (_, e) => App.Current?.OnRedirectedActivation(e);

            Application.Start(_ignored =>
            {
                var context = new DispatcherQueueSynchronizationContext(DispatcherQueue.GetForCurrentThread());
                SynchronizationContext.SetSynchronizationContext(context);
                _ = new App();
            });
            return 0;
        }
        catch (Exception ex)
        {
            Log.Error("Startup failed", ex);
            throw;
        }
    }
}

/// <summary>The design file Landscape Logics was started with, if any (double-click in Explorer, or "Open with").</summary>
public static class StartupArgs
{
    private static string? _projectPath;

    public static void Capture(IEnumerable<string> args) => _projectPath = FindProjectPath(args);

    /// <summary>Returns the startup file once; later calls return null.</summary>
    public static string? Take()
    {
        var p = _projectPath;
        _projectPath = null;
        return p;
    }

    public static string? FindProjectPath(IEnumerable<string> args)
    {
        foreach (var raw in args)
        {
            var arg = raw.Trim().Trim('"');
            if (arg.Length == 0 || arg.StartsWith('-')) continue;
            var lower = arg.ToLowerInvariant();
            if ((Services.FileService.IsDesignFile(lower) || lower.EndsWith(".json")) && File.Exists(arg)) return arg;
        }
        return null;
    }

    /// <summary>Splits a Windows command line ("a b" c) into arguments.</summary>
    public static List<string> SplitCommandLine(string commandLine)
    {
        var result = new List<string>();
        var current = new System.Text.StringBuilder();
        var inQuotes = false;
        foreach (var c in commandLine)
        {
            if (c == '"') { inQuotes = !inQuotes; continue; }
            if (char.IsWhiteSpace(c) && !inQuotes)
            {
                if (current.Length > 0) { result.Add(current.ToString()); current.Clear(); }
                continue;
            }
            current.Append(c);
        }
        if (current.Length > 0) result.Add(current.ToString());
        return result;
    }
}
