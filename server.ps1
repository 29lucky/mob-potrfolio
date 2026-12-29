param(
    [int]$Port = 3000,
    [string]$FramesDir = "D:\Dream Here\my portfolioo\1797954617462523-jpg-frames",
    [string]$MobileFramesDir = "D:\Dream Here\my portfolioo\1797956272271750-jpg-frames"
)

$ErrorActionPreference = "Stop"
$RootDir = $PSScriptRoot

$CandidateDirs = @(
    (Join-Path $RootDir "frames"),
    (Join-Path $RootDir "1797954617462523-jpg-frames")
)
foreach ($dir in $CandidateDirs) {
    if (Test-Path $dir) {
        $hasFrames = @(Get-ChildItem -Path $dir -File -ErrorAction SilentlyContinue | Where-Object { $_.Extension -match '\.(jpg|jpeg|webp)$' }).Count -gt 0
        if ($hasFrames) {
            $FramesDir = $dir
            break
        }
    }
}

$MobileCandidateDirs = @(
    (Join-Path $RootDir "frames-mobile"),
    (Join-Path $RootDir "1797956272271750-jpg-frames")
)
foreach ($dir in $MobileCandidateDirs) {
    if (Test-Path $dir) {
        $hasFrames = @(Get-ChildItem -Path $dir -File -ErrorAction SilentlyContinue | Where-Object { $_.Extension -match '\.(jpg|jpeg|webp)$' }).Count -gt 0
        if ($hasFrames) {
            $MobileFramesDir = $dir
            break
        }
    }
}

$AssetsDir = Join-Path $RootDir "assets"

$source = @"
using System;
using System.IO;
using System.Linq;
using System.Net;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Collections.Generic;

public class ScrollFramesServer
{
    private readonly HttpListener _listener = new HttpListener();
    private readonly string _rootDir;
    private readonly string _framesDir;
    private readonly string _mobileFramesDir;
    private readonly string _assetsDir;
    private readonly string _visitorsPath;
    private readonly string _reviewsPath;
    private readonly object _visitLock = new object();
    private readonly object _liveLock = new object();
    private readonly Dictionary<string, DateTime> _liveSessions = new Dictionary<string, DateTime>();
    private readonly object _reviewLock = new object();
    private readonly string[] _frameNames;
    private readonly byte[] _framesJsonBytes;
    private readonly string[] _mobileFrameNames;
    private readonly byte[] _mobileFramesJsonBytes;

    public ScrollFramesServer(int port, string rootDir, string framesDir, string mobileFramesDir, string assetsDir)
    {
        _rootDir = Path.GetFullPath(rootDir);
        _framesDir = Path.GetFullPath(framesDir);
        _mobileFramesDir = Path.GetFullPath(mobileFramesDir);
        _assetsDir = Path.GetFullPath(assetsDir);
        if (!Directory.Exists(_assetsDir)) Directory.CreateDirectory(_assetsDir);

        _visitorsPath = Path.Combine(_assetsDir, "visitors.txt");
        _reviewsPath = Path.Combine(_assetsDir, "reviews.json");
        if (!File.Exists(_visitorsPath)) File.WriteAllText(_visitorsPath, "0");
        if (!File.Exists(_reviewsPath)) File.WriteAllText(_reviewsPath, "[]");

        _frameNames = Directory.Exists(_framesDir)
            ? Directory.GetFiles(_framesDir)
                .Select(Path.GetFileName)
                .Where(name => Regex.IsMatch(name, @"\.(jpg|jpeg|webp)$", RegexOptions.IgnoreCase))
                .OrderBy(name => name, StringComparer.OrdinalIgnoreCase)
                .ToArray()
            : new string[0];

        var json = "[" + string.Join(",", _frameNames.Select(EscapeJsonString)) + "]";
        _framesJsonBytes = Encoding.UTF8.GetBytes(json);

        _mobileFrameNames = Directory.Exists(_mobileFramesDir)
            ? Directory.GetFiles(_mobileFramesDir)
                .Select(Path.GetFileName)
                .Where(name => Regex.IsMatch(name, @"\.(jpg|jpeg|webp)$", RegexOptions.IgnoreCase))
                .OrderBy(name => name, StringComparer.OrdinalIgnoreCase)
                .ToArray()
            : new string[0];

        var mobileJson = "[" + string.Join(",", _mobileFrameNames.Select(EscapeJsonString)) + "]";
        _mobileFramesJsonBytes = Encoding.UTF8.GetBytes(mobileJson);

        _listener.Prefixes.Add("http://localhost:" + port + "/");
        _listener.Prefixes.Add("http://127.0.0.1:" + port + "/");
    }

    public int FrameCount { get { return _frameNames.Length; } }
    public int MobileFrameCount { get { return _mobileFrameNames.Length; } }

    public void Start()
    {
        _listener.Start();
        while (_listener.IsListening)
        {
            HttpListenerContext ctx;
            try { ctx = _listener.GetContext(); }
            catch (HttpListenerException) { break; }
            catch (ObjectDisposedException) { break; }
            ThreadPool.QueueUserWorkItem(_ => Handle(ctx));
        }
    }

    public void Stop()
    {
        try { _listener.Stop(); } catch { }
        try { _listener.Close(); } catch { }
    }

    private void Handle(HttpListenerContext ctx)
    {
        var req = ctx.Request;
        var res = ctx.Response;
        try
        {
            string rawPath = Uri.UnescapeDataString(req.Url.AbsolutePath);

            if (rawPath == "/api/frames")
            {
                SendBytes(res, _framesJsonBytes, "application/json; charset=utf-8", "no-store");
                return;
            }

            if (rawPath == "/api/frames-mobile")
            {
                SendBytes(res, _mobileFramesJsonBytes, "application/json; charset=utf-8", "no-store");
                return;
            }

            if (rawPath == "/api/live")
            {
                string sid = (req.QueryString["id"] ?? "").Trim();
                int liveCount = UpdateLivePresence(sid, false);
                SendBytes(res, Encoding.UTF8.GetBytes("{\"live\":" + liveCount + "}"), "application/json; charset=utf-8", "no-store");
                return;
            }

            if (rawPath == "/api/live/leave")
            {
                string sid = (req.QueryString["id"] ?? "").Trim();
                int liveCount = UpdateLivePresence(sid, true);
                SendBytes(res, Encoding.UTF8.GetBytes("{\"live\":" + liveCount + "}"), "application/json; charset=utf-8", "no-store");
                return;
            }

            if (rawPath == "/api/reviews" && string.Equals(req.HttpMethod, "GET", StringComparison.OrdinalIgnoreCase))
            {
                string json;
                lock (_reviewLock) { json = File.Exists(_reviewsPath) ? File.ReadAllText(_reviewsPath, Encoding.UTF8) : "[]"; }
                SendBytes(res, Encoding.UTF8.GetBytes(json), "application/json; charset=utf-8", "no-store");
                return;
            }

            if (rawPath == "/api/reviews" && string.Equals(req.HttpMethod, "POST", StringComparison.OrdinalIgnoreCase))
            {
                string body;
                using (var reader = new StreamReader(req.InputStream, Encoding.UTF8))
                {
                    body = reader.ReadToEnd();
                }
                if (body.Length > 4096) { res.StatusCode = 413; return; }

                string name = ExtractJsonField(body, "name");
                string info = ExtractJsonField(body, "info");
                string board = ExtractJsonField(body, "board");
                string message = ExtractJsonField(body, "message");
                int rating = 5;
                var rm = Regex.Match(body, "\"rating\"\\s*:\\s*([1-5])");
                if (rm.Success) int.TryParse(rm.Groups[1].Value, out rating);

                name = TrimMax(name, 80);
                info = TrimMax(info, 80);
                board = TrimMax(board, 40);
                message = TrimMax(message, 600);

                if (string.IsNullOrWhiteSpace(name) || string.IsNullOrWhiteSpace(message))
                {
                    res.StatusCode = 400;
                    SendBytes(res, Encoding.UTF8.GetBytes("{\"error\":\"Name and review are required\"}"), "application/json; charset=utf-8", "no-store");
                    return;
                }

                string dateStr = DateTime.Now.ToString("dd MMM yyyy");
                string newObj = "{\"name\":" + EscapeJsonString(name)
                    + ",\"info\":" + EscapeJsonString(info)
                    + ",\"board\":" + EscapeJsonString(board)
                    + ",\"rating\":" + rating
                    + ",\"message\":" + EscapeJsonString(message)
                    + ",\"date\":" + EscapeJsonString(dateStr) + "}";

                lock (_reviewLock)
                {
                    string existing = File.Exists(_reviewsPath) ? File.ReadAllText(_reviewsPath, Encoding.UTF8).Trim() : "[]";
                    if (string.IsNullOrEmpty(existing) || existing == "[]")
                        existing = "[" + newObj + "]";
                    else if (existing.EndsWith("]"))
                        existing = existing.Substring(0, existing.Length - 1) + "," + newObj + "]";
                    else
                        existing = "[" + newObj + "]";
                    File.WriteAllText(_reviewsPath, existing, Encoding.UTF8);
                }

                res.StatusCode = 201;
                SendBytes(res, Encoding.UTF8.GetBytes(newObj), "application/json; charset=utf-8", "no-store");
                return;
            }

            if (rawPath == "/" || rawPath == "/index.html")
            {
                ServeFile(res, Path.Combine(_rootDir, "index.html"), "text/html; charset=utf-8", "no-store");
                return;
            }

            if (rawPath == "/link-active" || rawPath == "/link-active.html")
            {
                ServeFile(res, Path.Combine(_rootDir, "link-active.html"), "text/html; charset=utf-8", "no-store");
                return;
            }

            if (string.Equals(rawPath, "/Formlink", StringComparison.OrdinalIgnoreCase)
                || string.Equals(rawPath, "/Formlink/", StringComparison.OrdinalIgnoreCase)
                || string.Equals(rawPath, "/Formlink/index.html", StringComparison.OrdinalIgnoreCase)
                || string.Equals(rawPath, "/Formlink.html", StringComparison.OrdinalIgnoreCase))
            {
                ServeFile(res, Path.Combine(_rootDir, "Formlink", "index.html"), "text/html; charset=utf-8", "no-store");
                return;
            }

            if (string.Equals(rawPath, "/formfill2", StringComparison.OrdinalIgnoreCase)
                || string.Equals(rawPath, "/formfill2/", StringComparison.OrdinalIgnoreCase)
                || string.Equals(rawPath, "/formfill2/index.html", StringComparison.OrdinalIgnoreCase)
                || string.Equals(rawPath, "/formfill2.html", StringComparison.OrdinalIgnoreCase))
            {
                ServeFile(res, Path.Combine(_rootDir, "formfill2", "index.html"), "text/html; charset=utf-8", "no-store");
                return;
            }

            if (string.Equals(rawPath, "/45", StringComparison.OrdinalIgnoreCase)
                || string.Equals(rawPath, "/45/", StringComparison.OrdinalIgnoreCase)
                || string.Equals(rawPath, "/45/index.html", StringComparison.OrdinalIgnoreCase)
                || string.Equals(rawPath, "/45.html", StringComparison.OrdinalIgnoreCase))
            {
                ServeFile(res, Path.Combine(_rootDir, "45", "index.html"), "text/html; charset=utf-8", "no-store");
                return;
            }

            if (string.Equals(rawPath, "/Buy", StringComparison.OrdinalIgnoreCase)
                || string.Equals(rawPath, "/Buy/", StringComparison.OrdinalIgnoreCase)
                || string.Equals(rawPath, "/Buy/index.html", StringComparison.OrdinalIgnoreCase)
                || string.Equals(rawPath, "/Buy.html", StringComparison.OrdinalIgnoreCase))
            {
                ServeFile(res, Path.Combine(_rootDir, "Buy", "index.html"), "text/html; charset=utf-8", "no-store");
                return;
            }

            if (string.Equals(rawPath, "/admin", StringComparison.OrdinalIgnoreCase)
                || string.Equals(rawPath, "/admin/", StringComparison.OrdinalIgnoreCase)
                || string.Equals(rawPath, "/admin/index.html", StringComparison.OrdinalIgnoreCase)
                || string.Equals(rawPath, "/admin.html", StringComparison.OrdinalIgnoreCase))
            {
                ServeFile(res, Path.Combine(_rootDir, "admin", "index.html"), "text/html; charset=utf-8", "no-store");
                return;
            }

            if (rawPath.StartsWith("/frames/", StringComparison.OrdinalIgnoreCase))
            {
                ServeSafeFromDir(res, _framesDir, rawPath.Substring("/frames/".Length), "public, max-age=0, must-revalidate");
                return;
            }

            if (rawPath.StartsWith("/frames-mobile/", StringComparison.OrdinalIgnoreCase))
            {
                ServeSafeFromDir(res, _mobileFramesDir, rawPath.Substring("/frames-mobile/".Length), "public, max-age=0, must-revalidate");
                return;
            }

            if (rawPath.StartsWith("/assets/", StringComparison.OrdinalIgnoreCase))
            {
                string assetName = rawPath.Substring("/assets/".Length);
                if (string.Equals(assetName, "visitors.txt", StringComparison.OrdinalIgnoreCase) || string.Equals(assetName, "reviews.json", StringComparison.OrdinalIgnoreCase))
                {
                    res.StatusCode = 403;
                    return;
                }
                ServeSafeFromDir(res, _assetsDir, assetName, "public, max-age=3600");
                return;
            }

            if (rawPath.StartsWith("/sections/", StringComparison.OrdinalIgnoreCase))
            {
                string sectionName = rawPath.Substring("/sections/".Length);
                ServeSafeFromDir(res, Path.Combine(_rootDir, "sections"), sectionName, "public, max-age=0, must-revalidate");
                return;
            }

            if (rawPath == "/favicon.ico")
            {
                res.StatusCode = 204;
                return;
            }

            res.StatusCode = 404;
        }
        catch
        {
            try { res.StatusCode = 500; } catch { }
        }
        finally
        {
            try { res.OutputStream.Close(); } catch { }
        }
    }

    private int ReadVisitors()
    {
        try
        {
            if (!File.Exists(_visitorsPath)) return 0;
            int n;
            return int.TryParse(File.ReadAllText(_visitorsPath).Trim(), out n) ? Math.Max(0, n) : 0;
        }
        catch { return 0; }
    }

    private int UpdateLivePresence(string sid, bool leaving)
    {
        DateTime now = DateTime.UtcNow;
        TimeSpan ttl = TimeSpan.FromSeconds(25);
        lock (_liveLock)
        {
            if (!string.IsNullOrEmpty(sid) && sid.Length <= 64)
            {
                if (leaving) _liveSessions.Remove(sid);
                else _liveSessions[sid] = now;
            }

            var expired = _liveSessions.Where(kv => (now - kv.Value) > ttl).Select(kv => kv.Key).ToList();
            foreach (var key in expired) _liveSessions.Remove(key);
            return _liveSessions.Count;
        }
    }

    private static string ExtractJsonField(string json, string field)
    {
        var m = Regex.Match(json, "\"" + Regex.Escape(field) + "\"\\s*:\\s*\"((?:\\\\.|[^\"\\\\])*)\"");
        if (!m.Success) return "";
        return m.Groups[1].Value
            .Replace("\\\"", "\"")
            .Replace("\\n", "\n")
            .Replace("\\r", "\r")
            .Replace("\\t", "\t")
            .Replace("\\\\", "\\");
    }

    private static string TrimMax(string s, int max)
    {
        if (string.IsNullOrEmpty(s)) return "";
        s = s.Trim();
        return s.Length > max ? s.Substring(0, max) : s;
    }

    private static void SendBytes(HttpListenerResponse res, byte[] data, string contentType, string cacheControl)
    {
        if (res.StatusCode == 0) res.StatusCode = 200;
        res.ContentType = contentType;
        res.Headers["Cache-Control"] = cacheControl;
        res.ContentLength64 = data.Length;
        res.OutputStream.Write(data, 0, data.Length);
    }

    private static void ServeSafeFromDir(HttpListenerResponse res, string baseDir, string fileName, string cacheControl)
    {
        if (string.IsNullOrEmpty(fileName) || fileName.Contains("/") || fileName.Contains("\\") || fileName.Contains(".."))
        {
            res.StatusCode = 403;
            return;
        }
        string fullPath = Path.GetFullPath(Path.Combine(baseDir, fileName));
        if (!fullPath.StartsWith(baseDir, StringComparison.OrdinalIgnoreCase) || !File.Exists(fullPath))
        {
            res.StatusCode = 404;
            return;
        }
        ServeFile(res, fullPath, GetContentType(fullPath), cacheControl);
    }

    private static void ServeFile(HttpListenerResponse res, string path, string contentType, string cacheControl)
    {
        if (!File.Exists(path)) { res.StatusCode = 404; return; }
        var fi = new FileInfo(path);
        res.StatusCode = 200;
        res.ContentType = contentType;
        res.Headers["Cache-Control"] = cacheControl;
        res.ContentLength64 = fi.Length;
        using (var fs = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read, 65536))
        {
            fs.CopyTo(res.OutputStream);
        }
    }

    private static string GetContentType(string path)
    {
        string ext = Path.GetExtension(path).ToLowerInvariant();
        if (ext == ".jpg" || ext == ".jpeg") return "image/jpeg";
        if (ext == ".png") return "image/png";
        if (ext == ".webp") return "image/webp";
        if (ext == ".svg") return "image/svg+xml";
        if (ext == ".html") return "text/html; charset=utf-8";
        return "application/octet-stream";
    }

    private static string EscapeJsonString(string s)
    {
        if (s == null) return "\"\"";
        return "\"" + s.Replace("\\", "\\\\").Replace("\"", "\\\"").Replace("\r", "\\r").Replace("\n", "\\n").Replace("\t", "\\t") + "\"";
    }
}
"@

Add-Type -TypeDefinition $source -Language CSharp

$selectedPort = $null
for ($p = $Port; $p -le ($Port + 20); $p++) {
    try {
        $test = New-Object System.Net.Sockets.TcpListener([System.Net.IPAddress]::Loopback, $p)
        $test.Start()
        $test.Stop()
        $selectedPort = $p
        break
    } catch { continue }
}

if (-not $selectedPort) { throw "No available port found between $Port and $($Port + 20)." }

$server = New-Object ScrollFramesServer($selectedPort, $RootDir, $FramesDir, $MobileFramesDir, $AssetsDir)
Write-Host "Serving $($server.FrameCount) desktop (16:9) frames from: $FramesDir"
Write-Host "Serving $($server.MobileFrameCount) mobile (9:16) frames from: $MobileFramesDir"
Write-Host "Serving assets from: $AssetsDir"
Write-Host "Local URL: http://localhost:$selectedPort/"
Write-Host "Link Active Page: http://localhost:$selectedPort/link-active.html"
[Console]::Out.Flush()

try { $server.Start() } finally { $server.Stop() }
