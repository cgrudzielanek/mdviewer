using System.IO;

namespace MDViewer.Core;

internal enum Denied { None, BadPath, Outside, NotAllowedType, TooLarge, NotFound }

/// <summary>An opened file that passed the checks. Dispose the stream when done.</summary>
internal sealed record Confined(FileStream Stream, string RealPath, Denied Reason) : IDisposable
{
    public void Dispose() => Stream?.Dispose();
}

/// <summary>
/// What a document may read: only files inside the folder the user opened (their real location, after junctions and
/// symlinks), only of an allowed type, only up to a size cap. The check is made on the handle that is actually
/// opened, so a path that changes between "check" and "read" can't slip through.
/// </summary>
internal static class PathPolicy
{
    public static readonly HashSet<string> MarkdownExtensions =
        new(StringComparer.OrdinalIgnoreCase) { ".md", ".markdown", ".mdown", ".mkd" };

    public static bool Inside(string root, string path)
    {
        string boundary = root.EndsWith('\\') ? root : root + "\\";
        return path.StartsWith(boundary, StringComparison.OrdinalIgnoreCase);
    }

    /// <summary>
    /// Opens <paramref name="relative"/> (resolved against <paramref name="docDir"/>) read-only if it really lives
    /// inside <paramref name="root"/> and has an allowed extension (checked before opening and again on the real path).
    /// On refusal returns null stream with the reason in <paramref name="reason"/>.
    /// </summary>
    public static Confined? OpenConfined(string docDir, string root, string relative,
                                         Func<string, bool> extensionAllowed, long maxBytes, out Denied reason)
    {
        reason = Denied.BadPath;
        // No drive letters, alternate data streams (file.png:stream), rooted/UNC paths or NULs.
        if (relative.Length == 0 || relative.Contains('\0') || relative.Contains(':') || Path.IsPathRooted(relative))
            return null;

        string? realRoot = Native.FinalDirectoryPath(root);
        if (realRoot is null) { reason = Denied.NotFound; return null; }

        string candidate;
        try { candidate = Path.GetFullPath(Path.Combine(docDir, relative)); }
        catch { return null; }

        if (!extensionAllowed(Path.GetExtension(candidate))) { reason = Denied.NotAllowedType; return null; }

        FileStream? stream = null;
        try
        {
            stream = new FileStream(Native.ExtendedPath(candidate), FileMode.Open, FileAccess.Read,
                                    FileShare.ReadWrite | FileShare.Delete, 4096, FileOptions.SequentialScan);
            if (!Native.IsDiskFile(stream.SafeFileHandle)) { reason = Denied.BadPath; stream.Dispose(); return null; }
            string? real = Native.FinalPath(stream.SafeFileHandle);
            if (real is null) { reason = Denied.NotFound; stream.Dispose(); return null; }
            if (!Inside(realRoot, real)) { reason = Denied.Outside; stream.Dispose(); return null; }
            if (!extensionAllowed(Path.GetExtension(real))) { reason = Denied.NotAllowedType; stream.Dispose(); return null; }
            if (stream.Length > maxBytes) { reason = Denied.TooLarge; stream.Dispose(); return null; }
            reason = Denied.None;
            return new Confined(stream, real, Denied.None);
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or NotSupportedException
                                    or ArgumentException or System.Security.SecurityException)
        {
            stream?.Dispose();
            reason = Denied.NotFound;
            return null;
        }
    }
}
