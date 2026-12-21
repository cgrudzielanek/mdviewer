using System.IO;

namespace MDViewer.Core;

/// <summary>
/// Errors and a few startup steps go to %LOCALAPPDATA%\MDViewer\log.txt. If a file named debug.txt sits next to the exe,
/// the same lines are also written to log.txt there (handy when running from a share).
/// </summary>
internal static class Log
{
    private static readonly object Gate = new();

    public static string UserLogPath => Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "MDViewer", "log.txt");

    public static void Write(string message)
    {
        string line = $"{DateTime.Now:yyyy-MM-dd HH:mm:ss.fff} {message}{Environment.NewLine}";
        lock (Gate)
        {
            try { Directory.CreateDirectory(Path.GetDirectoryName(UserLogPath)!); File.AppendAllText(UserLogPath, line); } catch { }
            try
            {
                string? exeDir = Path.GetDirectoryName(Environment.ProcessPath);
                if (exeDir is not null && File.Exists(Path.Combine(exeDir, "debug.txt")))
                    File.AppendAllText(Path.Combine(exeDir, "log.txt"), line);
            }
            catch { }
        }
    }
}
