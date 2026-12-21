using System.IO;
using System.Text.Json;

namespace MDViewer.Core;

/// <summary>Per-user preferences in %APPDATA%\MDViewer\settings.json. Failures are ignored: defaults are fine.</summary>
internal sealed class Settings
{
    public string Appearance { get; set; } = "system";   // system | light | dark
    public double Zoom { get; set; } = 1.0;

    private static string FilePath => Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "MDViewer", "settings.json");

    public static Settings Load()
    {
        try { return JsonSerializer.Deserialize<Settings>(File.ReadAllText(FilePath)) ?? new Settings(); }
        catch { return new Settings(); }
    }

    public void Save()
    {
        try
        {
            Directory.CreateDirectory(Path.GetDirectoryName(FilePath)!);
            File.WriteAllText(FilePath, JsonSerializer.Serialize(this));
        }
        catch { }
    }
}
