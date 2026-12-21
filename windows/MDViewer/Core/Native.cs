using System.Runtime.InteropServices;
using System.Text;
using Microsoft.Win32.SafeHandles;

namespace MDViewer.Core;

/// <summary>Win32 calls used to learn where a handle really points (after junctions, symlinks and 8.3 names).</summary>
internal static class Native
{
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern uint GetFinalPathNameByHandleW(SafeFileHandle handle, StringBuilder buffer, uint length, uint flags);

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern SafeFileHandle CreateFileW(string name, uint access, uint share, IntPtr security,
                                                      uint disposition, uint flags, IntPtr template);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern uint GetFileType(SafeFileHandle handle);

    private const uint FILE_FLAG_BACKUP_SEMANTICS = 0x02000000;   // needed to open a directory
    private const uint OPEN_EXISTING = 3;
    private const uint FILE_SHARE_ALL = 7;
    private const uint FILE_TYPE_DISK = 1;

    /// <summary>True for a normal file on disk (not a pipe, console or other device).</summary>
    public static bool IsDiskFile(SafeFileHandle handle) => GetFileType(handle) == FILE_TYPE_DISK;

    /// <summary>The real, normalized path of an open handle, without the \\?\ prefix. Null on failure.</summary>
    public static string? FinalPath(SafeFileHandle handle)
    {
        var sb = new StringBuilder(512);
        uint n = GetFinalPathNameByHandleW(handle, sb, (uint)sb.Capacity, 0);
        if (n == 0) return null;
        if (n >= sb.Capacity)
        {
            sb = new StringBuilder((int)n + 1);
            n = GetFinalPathNameByHandleW(handle, sb, (uint)sb.Capacity, 0);
            if (n == 0 || n >= sb.Capacity) return null;
        }
        return StripPrefix(sb.ToString());
    }

    /// <summary>The real path of a directory (junctions and symlinks resolved). Null if it can't be opened.</summary>
    public static string? FinalDirectoryPath(string directory)
    {
        using var handle = CreateFileW(ExtendedPath(directory), 0, FILE_SHARE_ALL, IntPtr.Zero, OPEN_EXISTING,
                                       FILE_FLAG_BACKUP_SEMANTICS, IntPtr.Zero);
        return handle.IsInvalid ? null : FinalPath(handle);
    }

    /// <summary>
    /// \\?\ form of a full path. With it Windows does no DOS-device-name translation, so "con", "nul.png" or "aux"
    /// can't be opened as devices, and the path is taken literally.
    /// </summary>
    public static string ExtendedPath(string fullPath)
    {
        if (fullPath.StartsWith(@"\\?\", StringComparison.Ordinal)) return fullPath;
        if (fullPath.StartsWith(@"\\", StringComparison.Ordinal)) return @"\\?\UNC\" + fullPath[2..];
        return @"\\?\" + fullPath;
    }

    private static string StripPrefix(string path)
    {
        if (path.StartsWith(@"\\?\UNC\", StringComparison.OrdinalIgnoreCase)) return @"\\" + path[8..];
        if (path.StartsWith(@"\\?\", StringComparison.Ordinal)) return path[4..];
        return path;
    }
}
