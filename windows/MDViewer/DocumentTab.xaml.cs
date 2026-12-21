using System.Diagnostics;
using System.IO;
using System.Text;
using System.Runtime.InteropServices;
using System.Text.Json;
using System.Web;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Threading;
using MDViewer.Core;
using Microsoft.Web.WebView2.Core;

namespace MDViewer;

public sealed record TocEntry(string Id, string Text, int Level)
{
    public Thickness Indent => new(Math.Max(0, Level - 1) * 12, 2, 0, 2);
}

/// <summary>One document: a WebView2 running the shared renderer, a contents list, live reload and the file rules.</summary>
public partial class DocumentTab : UserControl
{
    public const int MaxDocumentBytes = 20 * 1024 * 1024;
    private const int MaxImageBytes = 30 * 1024 * 1024;

    internal static readonly Dictionary<string, string> ImageTypes = new(StringComparer.OrdinalIgnoreCase)
    {
        [".png"] = "image/png", [".jpg"] = "image/jpeg", [".jpeg"] = "image/jpeg", [".gif"] = "image/gif",
        [".webp"] = "image/webp", [".svg"] = "image/svg+xml", [".bmp"] = "image/bmp", [".ico"] = "image/x-icon",
    };

    public string? FilePath { get; private set; }
    /// <summary>What relative images and links are confined to. Defaults to the file's own folder.</summary>
    public string? Root { get; private set; }
    public string Title => FilePath is null ? "New tab" : Path.GetFileName(FilePath);
    public bool IsBlank => FilePath is null;

    public event Action<DocumentTab>? TitleChanged;
    /// <summary>A Markdown link was clicked and passed the folder rules: open this real path, scroll to the anchor.</summary>
    public event Action<string, string?>? OpenRequested;

    private readonly DispatcherTimer _timer = new() { Interval = TimeSpan.FromMilliseconds(500) };
    private bool _pageReady, _busy, _missing;
    private int _generation;
    private (string Text, bool Keep)? _pendingRender;
    private string? _pendingAnchor;
    private FileStamp? _stamp;
    private bool _bannerDismissed, _folderPromptShown;

    private readonly record struct FileStamp(DateTime Modified, long Size);
    private enum Kind { Ok, TooLarge, Failed }
    private sealed record LoadResult(Kind Kind, string? Text = null, FileStamp? Stamp = null, long Size = 0,
                                     string? Message = null, bool Missing = false);

    public DocumentTab()
    {
        InitializeComponent();
        _timer.Tick += async (_, _) => await PollAsync();
        TocColumn.Width = new GridLength(0);
    }

    public async Task InitializeAsync()
    {
        Log.Write("tab: creating environment");
        var env = await WebHost.GetEnvironmentAsync();
        Log.Write("tab: environment ready, ensuring core");
        await Web.EnsureCoreWebView2Async(env);
        var core = Web.CoreWebView2 ?? throw new InvalidOperationException("WebView2 started but has no core.");
        Log.Write("tab: core ready (" + core.Source + ")");

        var s = core.Settings;
        s.AreDevToolsEnabled = false;
        s.AreHostObjectsAllowed = false;
        s.IsStatusBarEnabled = false;
        s.IsBuiltInErrorPageEnabled = false;
        s.IsGeneralAutofillEnabled = false;
        s.IsPasswordAutosaveEnabled = false;
        s.IsSwipeNavigationEnabled = false;
        s.IsPinchZoomEnabled = false;

        core.AddWebResourceRequestedFilter("mdv://*", CoreWebView2WebResourceContext.All);
        core.AddWebResourceRequestedFilter("mdvlocal://*", CoreWebView2WebResourceContext.All);
        core.WebResourceRequested += OnResourceRequested;
        core.WebMessageReceived += OnWebMessage;
        core.NavigationStarting += OnNavigationStarting;
        // Sub-frames may only be the Mermaid diagram page (top-level navigation is handled by NavigationStarting).
        core.FrameNavigationStarting += (_, e) =>
        {
            if (!(Uri.TryCreate(e.Uri, UriKind.Absolute, out var u) && u == WebAssets.Frame)) e.Cancel = true;
        };
        core.NewWindowRequested += (_, e) => { e.Handled = true; OpenExternal(e.Uri); };
        core.PermissionRequested += (_, e) => e.State = CoreWebView2PermissionState.Deny;
        core.DownloadStarting += (_, e) => e.Cancel = true;
        core.ProcessFailed += (_, _) => Dispatcher.Invoke(() => { _pageReady = false; core.Navigate(WebAssets.Index.ToString()); });

        core.Navigate(WebAssets.Index.ToString());
        Log.Write("tab: navigating");
        // Only now hide the web view for an empty tab: WebView2 initializes while it is visible.
        if (FilePath is null) ShowMessage("Open a Markdown file with Ctrl+O, or drop one here.");
    }

    // ---- Opening and reloading -------------------------------------------------------------------------------------

    public void Open(string path, string? anchor = null)
    {
        path = Path.GetFullPath(path);
        bool same = string.Equals(path, FilePath, StringComparison.OrdinalIgnoreCase);
        if (same) { if (anchor != null) ScrollToAnchor(anchor); return; }

        FilePath = path;
        string dir = Path.GetDirectoryName(path)!;
        // Keep a wider folder the user chose, as long as this file is still inside it.
        if (Root is null || !PathPolicy.Inside(Root.TrimEnd('\\'), path)) Root = dir;
        _bannerDismissed = false; _folderPromptShown = false; _missing = false;
        _stamp = null; _pendingAnchor = anchor;
        SetToc(Array.Empty<TocEntry>());
        HideBanner();
        TitleChanged?.Invoke(this);
        _ = LoadAsync(keepScroll: false);
        _timer.Start();
    }

    private static FileStamp? StampOf(string path)
    {
        try { var i = new FileInfo(path); return i.Exists ? new FileStamp(i.LastWriteTimeUtc, i.Length) : null; }
        catch { return null; }
    }

    /// <summary>The stamp is taken before the read: an edit during the read is then picked up by the next poll.</summary>
    private static LoadResult Read(string path)
    {
        var stamp = StampOf(path);
        try
        {
            using var fs = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete,
                                          4096, FileOptions.SequentialScan);
            if (fs.Length > MaxDocumentBytes) return new LoadResult(Kind.TooLarge, Stamp: stamp, Size: fs.Length);
            var ms = new MemoryStream();
            var buffer = new byte[81920];
            int n;
            while ((n = fs.Read(buffer, 0, buffer.Length)) > 0)
            {
                ms.Write(buffer, 0, n);
                if (ms.Length > MaxDocumentBytes) return new LoadResult(Kind.TooLarge, Stamp: stamp, Size: ms.Length);
            }
            string text = new UTF8Encoding(false, false).GetString(ms.GetBuffer(), 0, (int)ms.Length);
            if (text.Length > 0 && text[0] == '\uFEFF') text = text[1..];
            return new LoadResult(Kind.Ok, text, stamp);
        }
        catch (Exception e) when (e is FileNotFoundException or DirectoryNotFoundException)
        {
            return new LoadResult(Kind.Failed, Message: e.Message, Missing: true);
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException)
        {
            return new LoadResult(Kind.Failed, Message: e.Message);
        }
    }

    private async Task LoadAsync(bool keepScroll)
    {
        if (FilePath is null) return;
        string path = FilePath;
        int generation = ++_generation;
        var result = await Task.Run(() => Read(path));
        if (generation != _generation || !string.Equals(path, FilePath, StringComparison.OrdinalIgnoreCase)) return; // superseded

        string name = Path.GetFileName(path);
        switch (result.Kind)
        {
            case Kind.Ok:
                _stamp = result.Stamp; _missing = false;
                HideBanner();
                ShowContent();
                Render(result.Text!, keepScroll);
                break;
            case Kind.TooLarge:
                _stamp = result.Stamp;
                if (!keepScroll)
                    ShowMessage($"{name} is {result.Size / 1_048_576} MB. MDViewer opens files up to {MaxDocumentBytes / 1_048_576} MB.");
                else _missing = false;
                break;
            default:
                if (keepScroll) { if (result.Missing) MarkMissing(); }       // keep the last version, and say so
                else if (result.Missing) ShowMessage($"{name} doesn't exist any more.");
                else ShowMessage($"Couldn't read {name}: {result.Message}");
                break;
        }
    }

    private void MarkMissing()
    {
        _missing = true;
        ShowBanner("This file was deleted or moved. Showing the last version; it reloads if the file comes back.", folder: false);
    }

    /// <summary>Editors often save by replacing the file, so poll modified time and size instead of watching a handle.</summary>
    private async Task PollAsync()
    {
        if (_busy || FilePath is null) return;
        _busy = true;
        try
        {
            string path = FilePath;
            var now = await Task.Run(() => StampOf(path));
            if (!string.Equals(path, FilePath, StringComparison.OrdinalIgnoreCase)) return;
            if (now is null) { if (_stamp is not null && !_missing && Message.Visibility != Visibility.Visible) MarkMissing(); return; }
            if (_missing) { _missing = false; HideBanner(); _stamp = null; }          // it came back: reload it
            if (now != _stamp) await LoadAsync(keepScroll: true);
        }
        finally { _busy = false; }
    }

    // ---- Page <-> app ----------------------------------------------------------------------------------------------

    private async void Render(string text, bool keepScroll)
    {
        if (!_pageReady) { _pendingRender = (text, keepScroll); return; }
        string js = $"render({JsonSerializer.Serialize(text)}, {(keepScroll ? "true" : "false")})";
        try { await Web.CoreWebView2.ExecuteScriptAsync(js); } catch (Exception e) when (e is InvalidOperationException or COMException) { }
    }

    private async void ScrollToAnchor(string anchor)
    {
        if (!_pageReady) return;
        string js = $"scrollToHeading({JsonSerializer.Serialize(anchor.ToLowerInvariant())})";
        try { await Web.CoreWebView2.ExecuteScriptAsync(js); } catch (Exception e) when (e is InvalidOperationException or COMException) { }
    }

    private void OnWebMessage(object? sender, CoreWebView2WebMessageReceivedEventArgs e)
    {
        // Only our own page may talk to the app.
        if (!Uri.TryCreate(e.Source, UriKind.Absolute, out var src) || src != WebAssets.Index) return;
        try
        {
            using var doc = JsonDocument.Parse(e.WebMessageAsJson);
            var root = doc.RootElement;
            if (root.ValueKind == JsonValueKind.String)            // postMessageWithAdditionalObjects: a name plus files
            {
                if (root.GetString() == "files-dropped")
                    foreach (var o in e.AdditionalObjects)
                        if (o is CoreWebView2File f && PathPolicy.MarkdownExtensions.Contains(Path.GetExtension(f.Path)) && File.Exists(f.Path))
                            OpenRequested?.Invoke(Path.GetFullPath(f.Path), null);
                return;
            }
            switch (root.GetProperty("type").GetString())
            {
                case "ready":
                    _pageReady = true;
                    if (_pendingRender is { } p) { _pendingRender = null; Render(p.Text, p.Keep); }
                    else if (FilePath is not null) _ = LoadAsync(keepScroll: false);   // page reloaded (F5, crash)
                    break;
                case "link":
                    if (root.GetProperty("href").GetString() is { } href) OpenLocalLink(href);
                    break;
                case "toc":
                    var items = new List<TocEntry>();
                    foreach (var it in root.GetProperty("items").EnumerateArray())
                        items.Add(new TocEntry(it.GetProperty("id").GetString() ?? "", it.GetProperty("text").GetString() ?? "",
                                               it.GetProperty("level").GetInt32()));
                    SetToc(items);
                    if (_pendingAnchor is { } a) { _pendingAnchor = null; ScrollToAnchor(a); }
                    break;
            }
        }
        catch (Exception ex) when (ex is JsonException or KeyNotFoundException or InvalidOperationException) { }
    }

    private void OnNavigationStarting(object? sender, CoreWebView2NavigationStartingEventArgs e)
    {
        if (Uri.TryCreate(e.Uri, UriKind.Absolute, out var u) && u == WebAssets.Index) return;   // our own page, nothing else
        e.Cancel = true;
        if (e.IsUserInitiated) OpenExternal(e.Uri);
    }

    private static void OpenExternal(string uri)
    {
        if (!Uri.TryCreate(uri, UriKind.Absolute, out var u)) return;
        if (u.Scheme is not ("http" or "https" or "mailto")) return;
        try { Process.Start(new ProcessStartInfo(u.AbsoluteUri) { UseShellExecute = true }); } catch { }
    }

    // ---- Serving the page and local images -------------------------------------------------------------------------

    private void OnResourceRequested(object? sender, CoreWebView2WebResourceRequestedEventArgs e)
    {
        if (!Uri.TryCreate(e.Request.Uri, UriKind.Absolute, out var uri)) { e.Response = NotFound(); return; }

        if (uri.Scheme.Equals("mdv", StringComparison.OrdinalIgnoreCase))
        {
            e.Response = WebAssets.TryGet(uri, out var data, out var headers)
                ? Web.CoreWebView2.Environment.CreateWebResourceResponse(new MemoryStream(data), 200, "OK", headers)
                : NotFound();
            return;
        }
        if (uri.Scheme.Equals("mdvlocal", StringComparison.OrdinalIgnoreCase))
        {
            var deferral = e.GetDeferral();
            _ = ServeLocalAsync(e, uri, deferral);
        }
    }

    private CoreWebView2WebResourceResponse NotFound() =>
        Web.CoreWebView2.Environment.CreateWebResourceResponse(new MemoryStream(), 404, "Not Found",
                                                               WebAssets.Headers("text/plain", 0, csp: false));

    /// <summary>mdvlocal://doc/?p=&lt;relative path&gt; — the path is in a query item so ".." survives URL parsing.</summary>
    private async Task ServeLocalAsync(CoreWebView2WebResourceRequestedEventArgs e, Uri uri, CoreWebView2Deferral deferral)
    {
        try
        {
            string? relative = HttpUtility.ParseQueryString(uri.Query)["p"];
            string? file = FilePath, root = Root;
            (byte[]? data, string mime, Denied reason) result = (null, "", Denied.BadPath);
            if (relative is not null && file is not null && root is not null)
                result = await Task.Run(() => LoadImage(Path.GetDirectoryName(file)!, root, relative));

            if (result.data is not null)
                e.Response = Web.CoreWebView2.Environment.CreateWebResourceResponse(
                    new MemoryStream(result.data), 200, "OK", WebAssets.Headers(result.mime, result.data.Length, csp: false));
            else
            {
                e.Response = NotFound();
                if (result.reason == Denied.Outside) NoteOutsideFolder();
            }
        }
        catch (Exception) { e.Response = NotFound(); }
        finally { deferral.Complete(); }
    }

    private static (byte[]? data, string mime, Denied reason) LoadImage(string docDir, string root, string relative)
    {
        using var c = PathPolicy.OpenConfined(docDir, root, relative, ImageTypes.ContainsKey, MaxImageBytes, out var reason);
        if (c is null) return (null, "", reason);
        var ms = new MemoryStream((int)c.Stream.Length);
        c.Stream.CopyTo(ms);
        return (ms.ToArray(), ImageTypes[Path.GetExtension(c.RealPath)], Denied.None);
    }

    /// <summary>A relative Markdown link was clicked. Only Markdown files inside the allowed folder open, as tabs.</summary>
    private void OpenLocalLink(string href)
    {
        if (FilePath is null || Root is null) return;
        string path = href, anchor = "";
        int i = path.IndexOf('#'); if (i >= 0) { anchor = path[(i + 1)..]; path = path[..i]; }
        i = path.IndexOf('?'); if (i >= 0) path = path[..i];
        try { path = Uri.UnescapeDataString(path); anchor = Uri.UnescapeDataString(anchor); } catch (UriFormatException) { }
        if (path.Length == 0 || !PathPolicy.MarkdownExtensions.Contains(Path.GetExtension(path))) return;

        using var c = PathPolicy.OpenConfined(Path.GetDirectoryName(FilePath)!, Root, path,
                                              PathPolicy.MarkdownExtensions.Contains, long.MaxValue, out var reason);
        if (c is null)
        {
            if (reason == Denied.Outside) NoteOutsideFolder();
            else ShowBanner($"Couldn't open {path}: it's missing or not a Markdown file.", folder: false);
            return;
        }
        OpenRequested?.Invoke(c.RealPath, anchor.Length > 0 ? anchor : null);   // the real path, after links are resolved
    }

    // ---- Folder, banner, contents ----------------------------------------------------------------------------------

    private void NoteOutsideFolder()
    {
        Dispatcher.Invoke(() =>
        {
            if (_bannerDismissed || _folderPromptShown) return;
            _folderPromptShown = true;
            ShowBanner("Some images or links point outside this file's folder. Choose a folder to allow read-only access to it and its subfolders.", folder: true);
        });
    }

    public void ChooseFolder()
    {
        if (FilePath is null) return;
        var dialog = new Microsoft.Win32.OpenFolderDialog
        {
            Title = "Choose a folder. MDViewer reads only images and Markdown files inside it.",
            InitialDirectory = Path.GetDirectoryName(FilePath),
        };
        if (dialog.ShowDialog() != true) return;
        string? real = Native.FinalDirectoryPath(dialog.FolderName), file = null;
        if (real is null) return;
        using (var fs = new FileStream(Native.ExtendedPath(FilePath), FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete))
            file = Native.FinalPath(fs.SafeFileHandle);
        if (file is null || !PathPolicy.Inside(real, file))
        {
            ShowBanner("That folder doesn't contain the open file, so it can't be used.", folder: true);
            return;
        }
        Root = dialog.FolderName;
        HideBanner();
        _ = LoadAsync(keepScroll: true);      // re-render so images are requested again
    }

    private void ShowBanner(string text, bool folder)
    {
        BannerText.Text = text;
        BannerFolder.Visibility = folder ? Visibility.Visible : Visibility.Collapsed;
        Banner.Visibility = Visibility.Visible;
    }
    private void HideBanner() => Banner.Visibility = Visibility.Collapsed;
    private void OnBannerClose(object sender, RoutedEventArgs e) { _bannerDismissed = true; HideBanner(); }
    private void OnBannerFolder(object sender, RoutedEventArgs e) => ChooseFolder();

    private void ShowContent() { Message.Visibility = Visibility.Collapsed; Web.Visibility = Visibility.Visible; }
    private void ShowMessage(string text)
    {
        Message.Text = text; Message.Visibility = Visibility.Visible; Web.Visibility = Visibility.Collapsed;
        SetToc(Array.Empty<TocEntry>());
    }

    private void SetToc(IReadOnlyList<TocEntry> items)
    {
        TocList.ItemsSource = items;
        TocColumn.Width = items.Count == 0 ? new GridLength(0) : new GridLength(220);
    }

    private async void OnTocSelected(object sender, SelectionChangedEventArgs e)
    {
        if (TocList.SelectedItem is not TocEntry entry || !_pageReady) return;
        try { await Web.CoreWebView2.ExecuteScriptAsync($"scrollToHeading({JsonSerializer.Serialize(entry.Id)})"); }
        catch (Exception ex) when (ex is InvalidOperationException or COMException) { }
        TocList.SelectedItem = null;
    }

    // ---- Commands from the window ----------------------------------------------------------------------------------

    public void SetColorScheme(string mode)
    {
        if (Web.CoreWebView2 is null) return;
        Web.CoreWebView2.Profile.PreferredColorScheme = mode switch
        {
            "light" => CoreWebView2PreferredColorScheme.Light,
            "dark" => CoreWebView2PreferredColorScheme.Dark,
            _ => CoreWebView2PreferredColorScheme.Auto,
        };
    }

    public void SetZoom(double factor) { if (Web.CoreWebView2 is not null) Web.ZoomFactor = Math.Clamp(factor, 0.5, 3.0); }
    public void Print() { if (!IsBlank && Web.CoreWebView2 is not null) Web.CoreWebView2.ShowPrintUI(CoreWebView2PrintDialogKind.Browser); }

    public async Task ExportPdfAsync()
    {
        if (IsBlank || Web.CoreWebView2 is null) return;
        var dialog = new Microsoft.Win32.SaveFileDialog
        {
            Filter = "PDF document (*.pdf)|*.pdf",
            FileName = Path.GetFileNameWithoutExtension(FilePath!) + ".pdf",
        };
        if (dialog.ShowDialog() == true) await Web.CoreWebView2.PrintToPdfAsync(dialog.FileName);
    }

    public void Close()
    {
        _timer.Stop();
        Web.Dispose();
    }
}
