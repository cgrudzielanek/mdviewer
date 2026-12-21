using System.Diagnostics;
using System.IO;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using MDViewer.Core;
using Microsoft.Web.WebView2.Core;

namespace MDViewer;

public partial class MainWindow : Window
{
    private readonly Settings _settings = Settings.Load();
    private readonly List<TabItem> _tabs = new();
    private bool _runtimeWarned, _closing;
    // The last "tab" is a "+": selecting it opens a new tab instead of showing anything.
    private readonly TabItem _plus = new()
    {
        Header = new TextBlock { Text = "＋", FontSize = 15, Margin = new Thickness(4, 0, 4, 0) },
        ToolTip = "New tab (Ctrl+T)",
    };

    public MainWindow(string[] args)
    {
        InitializeComponent();
        Tabs.Items.Add(_plus);
        ApplyAppearance(_settings.Appearance, save: false);
        Loaded += async (_, _) =>
        {
            var files = args.Where(IsMarkdownFile).ToList();
            if (files.Count == 0) await NewTabAsync();
            foreach (var f in files) await OpenPathAsync(f, null);
        };
    }

    private DocumentTab? Current => (Tabs.SelectedItem as TabItem)?.Tag as DocumentTab;

    private static bool IsMarkdownFile(string path) =>
        PathPolicy.MarkdownExtensions.Contains(Path.GetExtension(path)) && File.Exists(path);

    // ---- Tabs ------------------------------------------------------------------------------------------------------

    private async Task<DocumentTab?> NewTabAsync()
    {
        var doc = new DocumentTab { Visibility = Visibility.Collapsed };
        var title = new TextBlock { Text = doc.Title, MaxWidth = 180, TextTrimming = TextTrimming.CharacterEllipsis };
        var close = new Button
        {
            Content = "✕", Margin = new Thickness(8, 0, 0, 0), Padding = new Thickness(4, 0, 4, 0),
            BorderThickness = new Thickness(0), Background = System.Windows.Media.Brushes.Transparent, ToolTip = "Close tab (Ctrl+W)",
        };
        var header = new Border
        {
            BorderThickness = new Thickness(0, 0, 0, 2), BorderBrush = System.Windows.Media.Brushes.Transparent,
            Padding = new Thickness(0, 0, 0, 2),
            Child = new StackPanel { Orientation = Orientation.Horizontal, Children = { title, close } },
        };
        var item = new TabItem { Header = header, Tag = doc };
        doc.TitleChanged += d => { title.Text = d.Title; item.ToolTip = d.FilePath; if (Current == d) UpdateWindowTitle(); };
        doc.OpenRequested += (path, anchor) => _ = OpenPathAsync(path, anchor);
        close.Click += (_, _) => CloseTab(item);

        Host.Children.Add(doc);
        _tabs.Add(item);
        Tabs.Items.Insert(Tabs.Items.Count - 1, item);      // before the "+"
        Tabs.SelectedItem = item;
        try
        {
            await doc.InitializeAsync();
        }
        catch (WebView2RuntimeNotFoundException)
        {
            if (!_runtimeWarned)
            {
                _runtimeWarned = true;
                MessageBox.Show("MDViewer needs the Microsoft Edge WebView2 Runtime, which isn't installed.\n\n"
                                + "Get it from https://developer.microsoft.com/microsoft-edge/webview2/ and start MDViewer again.",
                                "MDViewer", MessageBoxButton.OK, MessageBoxImage.Warning);
            }
            Close();
            return null;
        }
        doc.SetColorScheme(_settings.Appearance);
        doc.SetZoom(_settings.Zoom);
        return doc;
    }

    /// <summary>Same file twice just selects its tab; an empty selected tab is reused; otherwise a new tab.</summary>
    private async Task OpenPathAsync(string path, string? anchor)
    {
        path = Path.GetFullPath(path);
        foreach (var t in _tabs)
        {
            var d = (DocumentTab)t.Tag;
            if (string.Equals(d.FilePath, path, StringComparison.OrdinalIgnoreCase))
            {
                Tabs.SelectedItem = t;
                if (anchor != null) d.Open(path, anchor);
                return;
            }
        }
        if (Current is { IsBlank: true } blank) { blank.Open(path, anchor); return; }
        var doc = await NewTabAsync();
        doc?.Open(path, anchor);
    }

    private void CloseTab(TabItem item)
    {
        var doc = (DocumentTab)item.Tag;
        if (_tabs.Count == 1) { Close(); return; }
        int index = _tabs.IndexOf(item);
        _closing = true;                                     // don't treat a passing selection of "+" as a click
        try
        {
            Tabs.SelectedItem = _tabs[index < _tabs.Count - 1 ? index + 1 : index - 1];
            _tabs.Remove(item);
            Tabs.Items.Remove(item);
            Host.Children.Remove(doc);
            doc.Close();
        }
        finally { _closing = false; }
        RefreshTabs();
    }

    private void OnTabSelected(object sender, SelectionChangedEventArgs e)
    {
        if (e.Source != Tabs) return;
        if (Tabs.SelectedItem == _plus)
        {
            if (!_closing && _tabs.Count > 0) _ = NewTabAsync();   // the "+" was clicked
            return;
        }
        RefreshTabs();
    }

    /// <summary>Shows the selected document, hides the rest, and marks the active tab (underline + semibold).</summary>
    private void RefreshTabs()
    {
        foreach (var t in _tabs)
        {
            bool selected = t == Tabs.SelectedItem;
            ((DocumentTab)t.Tag).Visibility = selected ? Visibility.Visible : Visibility.Collapsed;
            var header = (Border)t.Header;
            header.BorderBrush = selected ? SystemColors.HighlightBrush : System.Windows.Media.Brushes.Transparent;
            ((TextBlock)((StackPanel)header.Child).Children[0]).FontWeight = selected ? FontWeights.SemiBold : FontWeights.Normal;
        }
        UpdateWindowTitle();
    }

    private void UpdateWindowTitle() => Title = Current is { IsBlank: false } d ? $"{d.Title} — MDViewer" : "MDViewer";

    /// <summary>Another launch (e.g. a second double-click in Explorer) sent files: open them here and come to the front.</summary>
    public async void OpenFromOtherInstance(string[] files)
    {
        if (WindowState == WindowState.Minimized) WindowState = WindowState.Normal;
        Activate();
        foreach (var f in files.Where(IsMarkdownFile)) await OpenPathAsync(f, null);
    }

    // ---- Commands --------------------------------------------------------------------------------------------------

    private async void OnNewTab(object sender, RoutedEventArgs e) => await NewTabAsync();

    private async void OnOpen(object sender, RoutedEventArgs e)
    {
        var dialog = new Microsoft.Win32.OpenFileDialog
        {
            Filter = "Markdown (*.md;*.markdown;*.mdown;*.mkd)|*.md;*.markdown;*.mdown;*.mkd|All files (*.*)|*.*",
            Multiselect = true,
        };
        if (dialog.ShowDialog(this) != true) return;
        foreach (var f in dialog.FileNames) await OpenPathAsync(f, null);
    }

    private void OnChooseFolder(object sender, RoutedEventArgs e) => Current?.ChooseFolder();
    private async void OnExportPdf(object sender, RoutedEventArgs e) { if (Current is { } d) await d.ExportPdfAsync(); }
    private void OnPrint(object sender, RoutedEventArgs e) => Current?.Print();
    private void OnCloseTab(object sender, RoutedEventArgs e) { if (Tabs.SelectedItem is TabItem t) CloseTab(t); }
    private void OnExit(object sender, RoutedEventArgs e) => Close();

    private void OnZoomIn(object sender, RoutedEventArgs e) => Zoom(_settings.Zoom + 0.1);
    private void OnZoomOut(object sender, RoutedEventArgs e) => Zoom(_settings.Zoom - 0.1);
    private void OnZoomReset(object sender, RoutedEventArgs e) => Zoom(1.0);
    private void Zoom(double factor)
    {
        _settings.Zoom = Math.Round(Math.Clamp(factor, 0.5, 3.0), 2);
        foreach (var t in _tabs) ((DocumentTab)t.Tag).SetZoom(_settings.Zoom);
        _settings.Save();
    }

    private void OnAppearance(object sender, RoutedEventArgs e) => ApplyAppearance((string)((MenuItem)sender).Tag, save: true);

    private void ApplyAppearance(string mode, bool save)
    {
        if (mode is not ("light" or "dark")) mode = "system";
        _settings.Appearance = mode;
        AppSystem.IsChecked = mode == "system"; AppLight.IsChecked = mode == "light"; AppDark.IsChecked = mode == "dark";
        Application.Current.ThemeMode = mode switch { "light" => ThemeMode.Light, "dark" => ThemeMode.Dark, _ => ThemeMode.System };
        foreach (var t in _tabs) ((DocumentTab)t.Tag).SetColorScheme(mode);
        if (save) _settings.Save();
    }

    private void OnAbout(object sender, RoutedEventArgs e)
    {
        string version = typeof(MainWindow).Assembly
            .GetCustomAttributes(typeof(System.Reflection.AssemblyInformationalVersionAttribute), false)
            .OfType<System.Reflection.AssemblyInformationalVersionAttribute>().FirstOrDefault()?.InformationalVersion ?? "?";
        int plus = version.IndexOf('+');                         // 1.0.0+<full commit> -> 1.0.0 (<short commit>)
        if (plus >= 0) version = $"{version[..plus]} ({version[(plus + 1)..][..Math.Min(7, version.Length - plus - 1)]})";
        string webview;
        try { webview = CoreWebView2Environment.GetAvailableBrowserVersionString(); } catch { webview = "not found"; }
        MessageBox.Show(this,
            $"MDViewer {version}\n\nA small Markdown viewer. MIT licensed.\nhttps://github.com/cgrudzielanek/mdviewer\n\n"
            + $"WebView2 runtime: {webview}\nLog file: {Log.UserLogPath}",
            "About MDViewer", MessageBoxButton.OK, MessageBoxImage.Information);
    }

    private void OnLicenses(object sender, RoutedEventArgs e)
    {
        string text = (WebAssets.ReadText("LICENSE.txt") ?? "") + "\n\n" + (WebAssets.ReadText("THIRD-PARTY-LICENSES.txt") ?? "");
        string file = Path.Combine(Path.GetTempPath(), "MDViewer-licenses.txt");
        File.WriteAllText(file, text);
        try { Process.Start(new ProcessStartInfo(file) { UseShellExecute = true }); } catch { }
    }

    // ---- Drag and drop, shortcuts ----------------------------------------------------------------------------------

    private static IEnumerable<string> DroppedMarkdown(IDataObject data) =>
        data.GetDataPresent(DataFormats.FileDrop) && data.GetData(DataFormats.FileDrop) is string[] files
            ? files.Where(IsMarkdownFile) : Enumerable.Empty<string>();

    private void OnDragOver(object sender, DragEventArgs e)
    {
        e.Effects = DroppedMarkdown(e.Data).Any() ? DragDropEffects.Copy : DragDropEffects.None;
        e.Handled = true;
    }

    private async void OnDrop(object sender, DragEventArgs e)
    {
        foreach (var f in DroppedMarkdown(e.Data).ToList()) await OpenPathAsync(f, null);
        e.Handled = true;
    }

    protected override async void OnPreviewKeyDown(KeyEventArgs e)
    {
        base.OnPreviewKeyDown(e);
        var mods = Keyboard.Modifiers;
        if (!mods.HasFlag(ModifierKeys.Control) || mods.HasFlag(ModifierKeys.Alt)) return;
        bool shift = mods.HasFlag(ModifierKeys.Shift);
        bool handled = true;
        switch (e.Key)
        {
            case Key.T: await NewTabAsync(); break;
            case Key.O: if (shift) Current?.ChooseFolder(); else OnOpen(this, e); break;
            case Key.W: OnCloseTab(this, e); break;
            case Key.P: Current?.Print(); break;
            case Key.E when shift: if (Current is { } d) await d.ExportPdfAsync(); break;
            case Key.OemPlus: case Key.Add: Zoom(_settings.Zoom + 0.1); break;
            case Key.OemMinus: case Key.Subtract: Zoom(_settings.Zoom - 0.1); break;
            case Key.D0: case Key.NumPad0: Zoom(1.0); break;
            case Key.Tab when _tabs.Count > 1:
                Tabs.SelectedIndex = (Tabs.SelectedIndex + (shift ? -1 : 1) + _tabs.Count) % _tabs.Count; break;
            case >= Key.D1 and <= Key.D9: SelectNumbered(e.Key - Key.D1); break;
            case >= Key.NumPad1 and <= Key.NumPad9: SelectNumbered(e.Key - Key.NumPad1); break;
            default: handled = false; break;
        }
        if (handled) e.Handled = true;
    }

    private void SelectNumbered(int index)
    {
        if (_tabs.Count == 0) return;
        // Like browsers: Ctrl+9 jumps to the last tab.
        Tabs.SelectedIndex = index == 8 ? _tabs.Count - 1 : Math.Min(index, _tabs.Count - 1);
    }
}
