using System.IO;
using Microsoft.Web.WebView2.Core;

namespace MDViewer.Core;

/// <summary>One WebView2 environment for the whole app (all tabs share the browser process and profile).</summary>
internal static class WebHost
{
    private static Task<CoreWebView2Environment>? _env;

    public static Task<CoreWebView2Environment> GetEnvironmentAsync() => _env ??= CreateAsync();

    private static Task<CoreWebView2Environment> CreateAsync()
    {
        // Our own schemes: the page loads from mdv://, local images come back through mdvlocal://.
        // The list is read-only and null on a default options object; it has to go in through the constructor.
        var schemes = new List<CoreWebView2CustomSchemeRegistration>
        {
            new("mdv") { TreatAsSecure = true, HasAuthorityComponent = true },
            new("mdvlocal") { TreatAsSecure = true, HasAuthorityComponent = true },
        };
        var options = new CoreWebView2EnvironmentOptions(null, null, null, false, schemes);
        string data = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
                                   "MDViewer", "WebView2");
        return CoreWebView2Environment.CreateAsync(null, data, options);
    }
}
