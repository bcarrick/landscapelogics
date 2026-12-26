using System.Collections.Concurrent;
using System.Diagnostics;
using System.Reflection;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace LandscapeLogics.Services;

public sealed record LidarRequest(
    string JobId,
    double Lat,
    double Lon,
    double RadiusM,
    JsonNode? Footprint,
    JsonNode? Buildings,
    JsonNode? Lot,
    string Folder);

/// <summary>
/// USGS 3DEP LiDAR for Property Capture: runs lidar_analyze.py (the same script Landscape Logics for Mac runs) in a Python
/// environment Landscape Logics sets up once under %LOCALAPPDATA%\Landscape Logics. Progress lines go to the page as they come.
/// </summary>
public static class Lidar
{
    private sealed class Job
    {
        public volatile bool Cancelled;
        public Process? Child;
    }

    private static readonly ConcurrentDictionary<string, Job> Jobs = new();

    private static string SupportDir => Path.Combine(AppPaths.DataDir, "lidar");

    public static async Task<JsonNode?> RunAsync(LidarRequest req, Action<string> progress)
    {
        var job = new Job();
        Jobs[req.JobId] = job;
        try
        {
            return await Task.Run(() => Run(req, job, progress));
        }
        finally
        {
            Jobs.TryRemove(req.JobId, out _);
        }
    }

    public static void Cancel(string jobId)
    {
        if (!Jobs.TryGetValue(jobId, out var job)) return;
        job.Cancelled = true;
        KillTree(job.Child);
    }

    private static JsonNode? Run(LidarRequest req, Job job, Action<string> progress)
    {
        var (python, script) = EnsureEnvironment(job, progress);
        var input = new JsonObject
        {
            ["lat"] = req.Lat,
            ["lon"] = req.Lon,
            ["radius"] = req.RadiusM,
            ["footprint"] = req.Footprint ?? new JsonArray(),
            ["buildings"] = req.Buildings ?? new JsonArray(),
            ["lot"] = req.Lot ?? new JsonArray(),
            ["out"] = req.Folder,
            ["cache"] = Path.Combine(SupportDir, "cache"),
            ["user_agent"] = $"LandscapeLogicsWindows/{AppPaths.Version} (landscape design app)",
        };

        string? scriptError = null;
        JsonNode? result = null;
        var (code, output) = RunCommand(job, python, new[] { "-I", script }, input.ToJsonString(), line =>
        {
            JsonObject? obj;
            try { obj = JsonNode.Parse(line) as JsonObject; }
            catch (JsonException) { return; }
            if (obj == null) return;
            if (obj["progress"] is JsonValue p && p.TryGetValue<string>(out var msg)) progress(msg);
            if (obj["error"] is JsonValue e && e.TryGetValue<string>(out var err)) scriptError = err;
            if (obj["result"] is JsonNode r) result = r.DeepClone();
        });
        if (scriptError != null) throw new UserFacingException(scriptError);
        if (code != 0) throw new UserFacingException($"The lidar analysis stopped: {Tail(output, 400)}");
        return result ?? throw new UserFacingException($"The lidar analysis returned no summary: {Tail(output, 400)}");
    }

    private static (string Python, string Script) EnsureEnvironment(Job job, Action<string> progress)
    {
        Directory.CreateDirectory(SupportDir);
        var script = Path.Combine(SupportDir, "lidar_analyze.py");
        var source = ReadScript();
        if (!File.Exists(script) || File.ReadAllText(script) != source) File.WriteAllText(script, source, new UTF8Encoding(false));

        var venv = Path.Combine(SupportDir, "venv");
        var venvPython = Path.Combine(venv, "Scripts", "python.exe");
        if (File.Exists(venvPython))
        {
            var (ok, _) = RunCommand(job, venvPython, new[] { "-c", "import laspy, lazrs, numpy, pyproj" }, null, null);
            if (ok == 0) return (venvPython, script);
        }

        var (sysPython, prefix) = FindSystemPython()
            ?? throw new UserFacingException("Lidar needs Python 3 (3.9 or newer). Install Python 3 from python.org or the Microsoft Store and try again.");

        progress("Setting up Python for lidar (one time, about a minute)…");
        var (venvCode, venvOut) = RunCommand(job, sysPython, prefix.Concat(new[] { "-m", "venv", venv }), null, null);
        if (venvCode != 0) throw new UserFacingException($"Couldn't create the Python environment: {Tail(venvOut, 300)}");

        progress("Installing lidar packages (laspy, numpy, pyproj)…");
        var (pipCode, pipOut) = RunCommand(job, venvPython,
            new[] { "-m", "pip", "install", "-q", "--disable-pip-version-check", "laspy[lazrs]", "numpy", "pyproj" }, null, null);
        if (pipCode != 0) throw new UserFacingException($"Couldn't install the lidar packages: {Tail(pipOut, 300)}");
        return (venvPython, script);
    }

    private static string ReadScript()
    {
        using var stream = Assembly.GetExecutingAssembly().GetManifestResourceStream("lidar_analyze.py")
            ?? throw new UserFacingException("The lidar script is missing from this build of Landscape Logics.");
        using var reader = new StreamReader(stream, Encoding.UTF8);
        return reader.ReadToEnd();
    }

    private static (string Program, string[] Prefix)? FindSystemPython()
    {
        if (PythonWorks("py", new[] { "-3" })) return ("py", new[] { "-3" });
        foreach (var cand in new[] { "python", "python3" })
            if (PythonWorks(cand, Array.Empty<string>())) return (cand, Array.Empty<string>());

        var roots = new List<string>();
        var local = Environment.GetEnvironmentVariable("LOCALAPPDATA");
        if (local != null) roots.Add(Path.Combine(local, "Programs", "Python"));
        var pf = Environment.GetEnvironmentVariable("ProgramFiles");
        if (pf != null) roots.Add(pf);
        roots.Add(@"C:\");
        foreach (var root in roots.Where(Directory.Exists))
        {
            IEnumerable<string> dirs;
            try
            {
                dirs = Directory.GetDirectories(root)
                    .Where(d => Path.GetFileName(d).StartsWith("python3", StringComparison.OrdinalIgnoreCase))
                    .OrderByDescending(d => d, StringComparer.OrdinalIgnoreCase);
            }
            catch { continue; }
            foreach (var d in dirs)
            {
                var exe = Path.Combine(d, "python.exe");
                if (File.Exists(exe) && PythonWorks(exe, Array.Empty<string>())) return (exe, Array.Empty<string>());
            }
        }
        return null;
    }

    private static bool PythonWorks(string program, string[] prefix)
    {
        try
        {
            var psi = BackgroundProcess.Info(program, prefix.Concat(new[] { "-c", "import sys; raise SystemExit(0 if sys.version_info >= (3, 9) else 1)" }));
            using var p = Process.Start(psi);
            if (p == null) return false;
            p.StandardInput.Close();
            if (!p.WaitForExit(20000))
            {
                KillTree(p);
                return false;
            }
            return p.ExitCode == 0;
        }
        catch
        {
            // Not installed, or the Microsoft Store's "python" alias that only opens the Store.
            return false;
        }
    }

    /// <summary>Runs a command for a job, which Cancel can stop. Returns the exit code and stdout + stderr.</summary>
    private static (int Code, string Output) RunCommand(Job job, string program, IEnumerable<string> args, string? stdin, Action<string>? onLine)
    {
        if (job.Cancelled) throw new OperationCanceledException("Lidar cancelled");
        Process p;
        try
        {
            p = Process.Start(BackgroundProcess.Info(program, args)) ?? throw new UserFacingException($"Couldn't start {program}");
        }
        catch (System.ComponentModel.Win32Exception e)
        {
            throw new UserFacingException($"Couldn't start {program}: {e.Message}");
        }
        using (p)
        {
            job.Child = p;
            if (job.Cancelled)
            {
                KillTree(p);
                throw new OperationCanceledException("Lidar cancelled");
            }
            var stderr = p.StandardError.ReadToEndAsync();
            try
            {
                if (stdin != null) p.StandardInput.Write(stdin);
                p.StandardInput.Close();
            }
            catch (IOException)
            {
                // The process ended before reading its input; its output says why.
            }
            var combined = new StringBuilder();
            string? line;
            while ((line = p.StandardOutput.ReadLine()) != null)
            {
                onLine?.Invoke(line);
                combined.AppendLine(line);
            }
            p.WaitForExit();
            combined.Append(stderr.GetAwaiter().GetResult());
            job.Child = null;
            if (job.Cancelled) throw new OperationCanceledException("Lidar cancelled");
            return (p.ExitCode, combined.ToString());
        }
    }

    private static void KillTree(Process? p)
    {
        try
        {
            if (p != null && !p.HasExited) p.Kill(entireProcessTree: true);
        }
        catch
        {
            // Already gone.
        }
    }

    private static string Tail(string s, int max)
    {
        s = s.Trim();
        return s.Length <= max ? s : s[^max..].Trim();
    }
}
