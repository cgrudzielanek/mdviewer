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
        var options = new CoreWebView2EnvironmentOptions();
        // Our own schemes: the page loads from mdv://, local images come back through mdvlocal://.
        options.CustomSchemeRegistrations.Add(new CoreWebView2CustomSchemeRegistration("mdv")
            { TreatAsSecure = true, HasAuthorityComponent = true });
        options.CustomSchemeRegistrations.Add(new CoreWebView2CustomSchemeRegistration("mdvlocal")
            { TreatAsSecure = true, HasAuthorityComponent = true });
        string data = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
                                   "MDViewer", "WebView2");
        return CoreWebView2Environment.CreateAsync(null, data, options);
    }
}
