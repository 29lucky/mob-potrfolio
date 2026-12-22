param(
    [int]$Port = 3000,
    [string]$FramesDir = "d:\Downloads\1797880850089644-jpg-frames"
)

$ErrorActionPreference = "Stop"
$RootDir = $PSScriptRoot
$LocalFramesDir = Join-Path $RootDir "frames"
if (Test-Path $LocalFramesDir) {
    $hasFrames = @(Get-ChildItem -Path $LocalFramesDir -File -ErrorAction SilentlyContinue | Where-Object { $_.Extension -match '\.(jpg|jpeg|png|webp)$' }).Count -gt 0
    if ($hasFrames) {
        $FramesDir = $LocalFramesDir
    }
}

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
    private readonly string[] _frameNames;
    private readonly byte[] _framesJsonBytes;

    public ScrollFramesServer(int port, string rootDir, string framesDir)
    {
        _rootDir = Path.GetFullPath(rootDir);
        _framesDir = Path.GetFullPath(framesDir);

        _frameNames = Directory.Exists(_framesDir)
            ? Directory.GetFiles(_framesDir)
                .Select(Path.GetFileName)
                .Where(name => Regex.IsMatch(name, @"\.(jpg|jpeg|png|webp)$", RegexOptions.IgnoreCase))
                .OrderBy(name => name, StringComparer.OrdinalIgnoreCase)
                .ToArray()
            : new string[0];

        var json = "[" + string.Join(",", _frameNames.Select(EscapeJsonString)) + "]";
        _framesJsonBytes = Encoding.UTF8.GetBytes(json);

        _listener.Prefixes.Add("http://localhost:" + port + "/");
        _listener.Prefixes.Add("http://127.0.0.1:" + port + "/");
    }

    public int FrameCount { get { return _frameNames.Length; } }

    public void Start()
    {
        _listener.Start();
        while (_listener.IsListening)
        {
            HttpListenerContext ctx;
            try
            {
                ctx = _listener.GetContext();
            }
            catch (HttpListenerException)
            {
                break;
            }
            catch (ObjectDisposedException)
            {
                break;
            }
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
                res.StatusCode = 200;
                res.ContentType = "application/json; charset=utf-8";
                res.Headers["Cache-Control"] = "no-store";
                res.ContentLength64 = _framesJsonBytes.Length;
                res.OutputStream.Write(_framesJsonBytes, 0, _framesJsonBytes.Length);
                return;
            }

            if (rawPath == "/" || rawPath == "/index.html")
            {
                ServeFile(res, Path.Combine(_rootDir, "index.html"), "text/html; charset=utf-8", "no-store");
                return;
            }

            if (rawPath.StartsWith("/frames/", StringComparison.OrdinalIgnoreCase))
            {
                string fileName = rawPath.Substring("/frames/".Length);
                if (fileName.Contains("/") || fileName.Contains("\\") || fileName.Contains(".."))
                {
                    res.StatusCode = 403;
                    return;
                }
                string fullPath = Path.GetFullPath(Path.Combine(_framesDir, fileName));
                if (!fullPath.StartsWith(_framesDir, StringComparison.OrdinalIgnoreCase) || !File.Exists(fullPath))
                {
                    res.StatusCode = 404;
                    return;
                }
                ServeFile(res, fullPath, GetContentType(fullPath), "public, max-age=86400, immutable");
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

    private static void ServeFile(HttpListenerResponse res, string path, string contentType, string cacheControl)
    {
        if (!File.Exists(path))
        {
            res.StatusCode = 404;
            return;
        }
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
        if (ext == ".html") return "text/html; charset=utf-8";
        return "application/octet-stream";
    }

    private static string EscapeJsonString(string s)
    {
        return "\"" + s.Replace("\\", "\\\\").Replace("\"", "\\\"") + "\"";
    }
}
"@

Add-Type -TypeDefinition $source -Language CSharp

# Pick the requested port or the next available port up to Port + 20
$selectedPort = $null
for ($p = $Port; $p -le ($Port + 20); $p++) {
    try {
        $test = New-Object System.Net.Sockets.TcpListener([System.Net.IPAddress]::Loopback, $p)
        $test.Start()
        $test.Stop()
        $selectedPort = $p
        break
    } catch {
        continue
    }
}

if (-not $selectedPort) {
    throw "No available port found between $Port and $($Port + 20)."
}

$server = New-Object ScrollFramesServer($selectedPort, $RootDir, $FramesDir)
Write-Host "Serving $($server.FrameCount) frames from: $FramesDir"
Write-Host "Local URL: http://localhost:$selectedPort/"
[Console]::Out.Flush()

try {
    $server.Start()
} finally {
    $server.Stop()
}
