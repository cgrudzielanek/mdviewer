using System.IO;
using System.Reflection;

namespace MDViewer.Core;

/// <summary>
/// Serves the embedded renderer (the same Resources/web the macOS app ships) under mdv://app/. Same idea as the Mac
/// build: a real origin, a CSP response header, and the page never touches the file system.
/// </summary>
internal static class WebAssets
{
    public static readonly Uri Index = new("mdv://app/index.html");

    // Identical to BundleSchemeHandler.csp on macOS.
    public const string Csp = "default-src 'none'; script-src mdv:; style-src mdv:; img-src data: mdvlocal:; font-src 'none'; "
                            + "connect-src 'none'; media-src 'none'; object-src 'none'; frame-src 'none'; "
                            + "form-action 'none'; base-uri 'none'";

    private static readonly Assembly Assembly = typeof(WebAssets).Assembly;

    private static readonly Dictionary<string, string> Mime = new(StringComparer.Ordinal)
    {
        [".html"] = "text/html; charset=utf-8",
        [".js"] = "text/javascript; charset=utf-8",
        [".css"] = "text/css; charset=utf-8",
    };

    public static string Headers(string contentType, long length, bool csp) =>
        $"Content-Type: {contentType}\r\nContent-Length: {length}\r\nX-Content-Type-Options: nosniff\r\nCache-Control: no-store"
        + (csp ? $"\r\nContent-Security-Policy: {Csp}" : "");

    /// <summary>Flat lookup: only index.html, .js and .css files, no subpaths.</summary>
    public static bool TryGet(Uri uri, out byte[] data, out string headers)
    {
        data = Array.Empty<byte>(); headers = "";
        if (!uri.Scheme.Equals("mdv", StringComparison.OrdinalIgnoreCase) || uri.Host != "app") return false;
        string name = uri.AbsolutePath.TrimStart('/');
        if (name.Length == 0 || name.Contains('/') || name.Contains('\\')) return false;
        if (!Mime.TryGetValue(Path.GetExtension(name), out var mime)) return false;
        using Stream? s = Assembly.GetManifestResourceStream("web/" + name);
        if (s is null) return false;
        using var ms = new MemoryStream();
        s.CopyTo(ms);
        data = ms.ToArray();
        headers = Headers(mime, data.Length, csp: true);
        return true;
    }

    public static string? ReadText(string name)
    {
        using Stream? s = Assembly.GetManifestResourceStream("web/" + name);
        if (s is null) return null;
        using var r = new StreamReader(s);
        return r.ReadToEnd();
    }
}
