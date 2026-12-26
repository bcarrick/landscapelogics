using System.Net;
using System.Net.Sockets;
using System.Text;

namespace LandscapeLogics.Services;

/// <summary>
/// Google sign-in for the desktop (OAuth for installed apps, RFC 8252). Google blocks its sign-in page inside embedded
/// browsers, so it opens in the default browser, which then redirects to a one-time listener on a free loopback port
/// here. The page checks `state` and exchanges the code (packages/studio/src/cloud/desktopSignIn.ts).
/// </summary>
public static class OAuthLoopback
{
    public sealed record Redirect(string RedirectUri, string? Code, string? State, string? Error);

    private const string PageDone = "<!doctype html><meta charset=\"utf-8\"><title>Landscape Logics</title>"
        + "<body style=\"font-family:system-ui,sans-serif;text-align:center;padding:4em;color:#1f2a1f\">"
        + "<h2>Back to Landscape Logics</h2><p>You can close this tab and return to the app.</p></body>";

    private sealed class Session
    {
        public readonly CancellationTokenSource Cts;
        public volatile bool CancelledByUser;
        public Session(int timeoutSecs) => Cts = new CancellationTokenSource(TimeSpan.FromSeconds(timeoutSecs));
    }

    private static Session? _active;

    public static async Task<Redirect> RunAsync(string authUrl, int timeoutSecs)
    {
        Cancel();
        var session = new Session(Math.Clamp(timeoutSecs, 30, 1800));
        var cts = session.Cts;
        _active = session;
        var listener = new TcpListener(IPAddress.Loopback, 0);
        listener.Start();
        try
        {
            var port = ((IPEndPoint)listener.LocalEndpoint).Port;
            var redirectUri = $"http://127.0.0.1:{port}";
            Shell.OpenUrl(authUrl.Replace("{redirect_uri}", Uri.EscapeDataString(redirectUri)));
            while (true)
            {
                TcpClient client;
                try { client = await listener.AcceptTcpClientAsync(cts.Token); }
                catch (OperationCanceledException)
                {
                    if (session.CancelledByUser) return new Redirect(redirectUri, null, null, "cancelled");
                    throw new UserFacingException("Sign-in timed out. Try again.");
                }
                using (client)
                {
                    var target = await ReadRequestTargetAsync(client);
                    if (target == null) continue;
                    var query = target.Contains('?') ? target[(target.IndexOf('?') + 1)..] : "";
                    string? code = null, state = null, error = null;
                    foreach (var pair in query.Split('&', StringSplitOptions.RemoveEmptyEntries))
                    {
                        var eq = pair.IndexOf('=');
                        var key = eq < 0 ? pair : pair[..eq];
                        var value = eq < 0 ? "" : WebUtility.UrlDecode(pair[(eq + 1)..]);
                        if (key == "code") code = value;
                        else if (key == "state") state = value;
                        else if (key == "error") error = value;
                    }
                    if (code == null && error == null)
                    {
                        // Something else, such as the browser asking for /favicon.ico: keep waiting.
                        await RespondAsync(client, "404 Not Found", "");
                        continue;
                    }
                    await RespondAsync(client, "200 OK", PageDone);
                    return new Redirect(redirectUri, code, state, error);
                }
            }
        }
        finally
        {
            listener.Stop();
            if (ReferenceEquals(_active, session)) _active = null;
            cts.Dispose();
        }
    }

    /// <summary>Ends a sign-in that is waiting for the browser (the person pressed Cancel in the app).</summary>
    public static void Cancel()
    {
        var active = _active;
        if (active == null) return;
        active.CancelledByUser = true;
        try { active.Cts.Cancel(); }
        catch (ObjectDisposedException) { }
    }

    private static async Task<string?> ReadRequestTargetAsync(TcpClient client)
    {
        try
        {
            client.ReceiveTimeout = 5000;
            var stream = client.GetStream();
            var buf = new byte[8192];
            var len = 0;
            using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(5));
            while (len < buf.Length)
            {
                var n = await stream.ReadAsync(buf.AsMemory(len), timeout.Token);
                if (n == 0) break;
                len += n;
                if (Encoding.ASCII.GetString(buf, 0, len).Contains("\r\n\r\n")) break;
            }
            var head = Encoding.ASCII.GetString(buf, 0, len);
            var firstLine = head.Split("\r\n")[0];
            var parts = firstLine.Split(' ');
            return parts.Length >= 2 && parts[0] == "GET" ? parts[1] : null;
        }
        catch
        {
            return null;
        }
    }

    private static async Task RespondAsync(TcpClient client, string status, string body)
    {
        try
        {
            var bytes = Encoding.UTF8.GetBytes(body);
            var head = $"HTTP/1.1 {status}\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: {bytes.Length}\r\nConnection: close\r\n\r\n";
            var stream = client.GetStream();
            await stream.WriteAsync(Encoding.ASCII.GetBytes(head));
            await stream.WriteAsync(bytes);
            await stream.FlushAsync();
        }
        catch
        {
            // The browser went away; nothing to tell it.
        }
    }
}
