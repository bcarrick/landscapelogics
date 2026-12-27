using System.Text.Json;
using System.Text.Json.Nodes;
using Microsoft.Web.WebView2.Core;
using LandscapeLogics.Services;

namespace LandscapeLogics;

/// <summary>
/// The page's calls into the app, over WebView2 messages. The page (apps/winui/host.ts) sends
/// { type: 'invoke', id, cmd, args } and gets { type: 'result', id, ok, value | error } back; it also sends
/// 'ready' and 'menu-state', and the app sends it { type: 'event', name, payload }.
/// The commands match the old Tauri build's, so Studio works the same as it did there.
/// </summary>
internal sealed class HostBridge
{
    private readonly MainWindow _window;
    private readonly CoreWebView2 _core;

    public HostBridge(MainWindow window, CoreWebView2 core)
    {
        _window = window;
        _core = core;
    }

    public void OnMessage(string json)
    {
        JsonObject? msg;
        try { msg = JsonNode.Parse(json) as JsonObject; }
        catch (JsonException) { return; }
        if (msg == null) return;
        switch (msg["type"]?.GetValue<string>())
        {
            case "invoke":
                _ = HandleInvokeAsync(msg);
                break;
            case "ready":
                _window.OnPageReady();
                break;
            case "menu-state":
                if (msg["payload"] is JsonObject state) _window.OnMenuState(state);
                break;
            case "open-capture":
                _window.OpenCaptureWindow();
                break;
            case "capture-event":
                if (msg["payload"] is JsonObject ev) _window.Capture?.OnEvent(ev);
                break;
            case "capture-done":
                if (msg["payload"] is JsonObject done) _window.OnCaptureDone(done);
                break;
            case "inspector":
                if (msg["payload"] is JsonObject inspector) _window.Inspector.Apply(inspector);
                break;
            case "page-result":
                if (msg["payload"] is JsonObject result) CompletePageCall(result);
                break;
            case "home-refresh":
                // A Field visit arrived or was opened (apps/winui/windowsEdition.tsx): reload the cards' blue dots.
                _window.OnHomeRefresh();
                break;
        }
    }

    // ------------------------------------------------------------------ calls into the page (apps/winui/homeBridge.ts)

    private readonly Dictionary<long, TaskCompletionSource<JsonNode?>> _pageCalls = new();
    private long _nextPageCall = 1;

    /// <summary>Asks the page to do something (list projects, open one…) and waits for its answer.</summary>
    public async Task<JsonNode?> CallPageAsync(string method, JsonObject? args = null, int timeoutSecs = 30)
    {
        var id = _nextPageCall++;
        var tcs = new TaskCompletionSource<JsonNode?>(TaskCreationOptions.RunContinuationsAsynchronously);
        _pageCalls[id] = tcs;
        PostEvent("page-call", new JsonObject { ["id"] = id, ["method"] = method, ["args"] = args ?? new JsonObject() });
        var finished = await Task.WhenAny(tcs.Task, Task.Delay(TimeSpan.FromSeconds(timeoutSecs)));
        if (finished != tcs.Task)
        {
            _pageCalls.Remove(id);
            throw new UserFacingException("Landscape Logics' design view didn't answer. Try again.");
        }
        return await tcs.Task;
    }

    private void CompletePageCall(JsonObject result)
    {
        var id = result["id"] is JsonValue v && v.TryGetValue<long>(out var n) ? n : -1;
        if (!_pageCalls.Remove(id, out var tcs)) return;
        if (result["ok"] is JsonValue ok && ok.TryGetValue<bool>(out var b) && b) tcs.TrySetResult(result["value"]?.DeepClone());
        else tcs.TrySetException(new UserFacingException(result["error"]?.GetValue<string>() ?? "That didn't work."));
    }

    /// <summary>The page reloaded or crashed: nothing it was asked will be answered.</summary>
    public void FailPendingPageCalls()
    {
        foreach (var tcs in _pageCalls.Values) tcs.TrySetException(new UserFacingException("The design view restarted. Try again."));
        _pageCalls.Clear();
    }

    public void PostEvent(string name, JsonNode? payload)
    {
        var msg = new JsonObject { ["type"] = "event", ["name"] = name, ["payload"] = payload };
        Post(msg.ToJsonString());
    }

    private void Post(string json)
    {
        if (_window.DispatcherQueue.HasThreadAccess) SafePost(json);
        else _window.DispatcherQueue.TryEnqueue(() => SafePost(json));
    }

    private void SafePost(string json)
    {
        try { _core.PostWebMessageAsJson(json); }
        catch (Exception ex) { Log.Error("Posting to the page failed", ex); }
    }

    private async Task HandleInvokeAsync(JsonObject msg)
    {
        var id = msg["id"]?.GetValue<long>() ?? 0;
        var cmd = msg["cmd"]?.GetValue<string>() ?? "";
        var args = msg["args"] as JsonObject ?? new JsonObject();
        JsonObject reply;
        try
        {
            var value = await RunAsync(cmd, new Args(args));
            reply = new JsonObject { ["type"] = "result", ["id"] = id, ["ok"] = true, ["value"] = value };
        }
        catch (Exception ex)
        {
            if (ex is not UserFacingException) Log.Error($"Command {cmd} failed", ex);
            reply = new JsonObject { ["type"] = "result", ["id"] = id, ["ok"] = false, ["error"] = ex.Message };
        }
        Post(reply.ToJsonString());
    }

    private async Task<JsonNode?> RunAsync(string cmd, Args a)
    {
        switch (cmd)
        {
            // Files and dialogs
            case "read_project_file":
            {
                var path = a.Str("path");
                var text = await Task.Run(() => FileService.ReadText(path));
                if (FileService.IsDesignFile(path))
                {
                    RecentFiles.Add(path);
                    _window.OnRecentFilesChanged();
                }
                return text;
            }
            case "write_text_file":
            {
                var path = a.Str("path");
                await Task.Run(() => FileService.WriteText(path, a.Str("content")));
                if (FileService.IsDesignFile(path))
                {
                    RecentFiles.Add(path);
                    _window.OnRecentFilesChanged();
                }
                return null;
            }
            case "write_binary_file":
            {
                var path = a.Str("path");
                var b64 = a.Str("base64");
                await Task.Run(() => FileService.WriteBytes(path, Convert.FromBase64String(b64)));
                return null;
            }
            case "save_file_dialog":
                return await Dialogs.SaveFileAsync(_window, a.OptStr("suggestedName") ?? "Untitled", a.Filters("filters"));
            case "open_file_dialog":
                return await Dialogs.OpenFileAsync(_window, a.Filters("filters"));
            case "pick_folder_dialog":
                return await Dialogs.PickFolderAsync(_window);
            case "read_image_data_url":
            {
                var path = a.Str("path");
                return await Task.Run(() => FileService.ReadImageDataUrl(path));
            }
            case "list_quick_folders":
                return JsonSerializer.SerializeToNode(FileService.QuickFolders());
            case "list_directory_entries":
            {
                var path = a.Str("path");
                return JsonSerializer.SerializeToNode(await Task.Run(() => FileService.ListDirectory(path)));
            }
            case "open_in_explorer":
                Shell.OpenInExplorer(a.Str("path"));
                return null;
            case "open_path_default":
                Shell.OpenPath(a.Str("path"));
                return null;

            // Property Capture
            case "default_capture_folder":
                return AppPaths.CapturesDir;
            case "create_unique_folder":
            {
                var baseDir = a.Str("baseDir");
                var name = a.Str("name");
                var suffix = a.OptStr("suffix");
                return await Task.Run(() => CaptureFolders.CreateUnique(baseDir, name, suffix));
            }
            case "read_capture_folder":
            {
                var folder = a.Str("folder");
                return JsonSerializer.SerializeToNode(await Task.Run(() => CaptureFolders.ListFiles(folder)));
            }
            case "write_capture_file":
            {
                var folder = a.Str("folder");
                var rel = a.Str("relativePath");
                var b64 = a.OptStr("base64Data");
                var text = a.OptStr("textData");
                return await Task.Run(() => CaptureFolders.WriteFile(folder, rel, b64, text));
            }
            case "http_fetch_base64":
            {
                var r = await Http.FetchAsync(a.Str("url"), a.OptStr("method"), a.OptStr("body"), a.OptStr("contentType"), a.OptInt("timeoutSecs"));
                return new JsonObject { ["status"] = r.Status, ["content_type"] = r.ContentType, ["base64"] = r.Base64 };
            }
            case "run_lidar_analysis":
            {
                var jobId = a.Str("jobId");
                var req = new LidarRequest(
                    jobId,
                    a.Double("lat"),
                    a.Double("lon"),
                    a.Double("radiusM"),
                    a.Raw("footprint"),
                    a.Raw("buildings"),
                    a.Raw("lot"),
                    a.Str("folder"));
                return await Lidar.RunAsync(req, message =>
                    PostEvent("lidar-progress", new JsonObject { ["job_id"] = jobId, ["message"] = message }));
            }
            case "cancel_lidar_analysis":
                Lidar.Cancel(a.Str("jobId"));
                return null;

            // Assistants
            case "get_mcp_helper_path":
                return Path.Combine(AppPaths.ExeDir, "landscapelogics-mcp.exe");
            case "add_claude_desktop_connector":
            {
                var outcome = _window.AddToClaudeDesktop();
                return new JsonObject { ["ok"] = outcome.Ok, ["message"] = outcome.Message };
            }

            // Window
            case "take_startup_project_path":
                return StartupArgs.Take();
            case "set_window_title":
                _window.SetProjectTitle(a.OptStr("title") ?? "Landscape Logics");
                return null;
            case "destroy_window":
                _window.CloseNow();
                return null;
            case "close_blocked":
                _window.CloseWasBlocked();
                return null;

            // Google sign-in
            case "oauth_loopback":
            {
                var r = await OAuthLoopback.RunAsync(a.Str("authUrl"), a.OptInt("timeoutSecs") ?? 300);
                return new JsonObject { ["redirect_uri"] = r.RedirectUri, ["code"] = r.Code, ["state"] = r.State, ["error"] = r.Error };
            }
            case "cancel_oauth_loopback":
                OAuthLoopback.Cancel();
                return null;

            default:
                throw new UserFacingException($"Unknown command: {cmd}");
        }
    }

    /// <summary>Typed access to a call's arguments.</summary>
    private readonly struct Args
    {
        private readonly JsonObject _o;

        public Args(JsonObject o) => _o = o;

        public string Str(string key) =>
            OptStr(key) ?? throw new UserFacingException($"Missing argument: {key}");

        public string? OptStr(string key) =>
            _o[key] is JsonValue v && v.TryGetValue<string>(out var s) ? s : null;

        public int? OptInt(string key) =>
            _o[key] is JsonValue v && v.TryGetValue<double>(out var d) ? (int)d : null;

        public double Double(string key) =>
            _o[key] is JsonValue v && v.TryGetValue<double>(out var d) ? d : throw new UserFacingException($"Missing argument: {key}");

        public JsonNode? Raw(string key) => _o[key]?.DeepClone();

        public List<FileFilter> Filters(string key)
        {
            var list = new List<FileFilter>();
            if (_o[key] is not JsonArray arr) return list;
            foreach (var f in arr.OfType<JsonObject>())
            {
                var name = f["name"]?.GetValue<string>() ?? "Files";
                var exts = (f["extensions"] as JsonArray)?.Select(e => e?.GetValue<string>() ?? "").Where(e => e.Length > 0).ToList() ?? new List<string>();
                if (exts.Count > 0) list.Add(new FileFilter(name, exts));
            }
            return list;
        }
    }
}

/// <summary>An error whose message is meant for the person (it is shown in Studio, not logged as a bug).</summary>
public sealed class UserFacingException : Exception
{
    public UserFacingException(string message) : base(message) { }
}
