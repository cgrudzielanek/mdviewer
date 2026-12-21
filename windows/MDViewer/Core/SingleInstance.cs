using System.Diagnostics;
using System.IO;
using System.IO.Pipes;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.Json;

namespace MDViewer.Core;

/// <summary>
/// One MDViewer per signed-in user session. A second launch (double-clicking another .md in Explorer) hands its file
/// list to the running window over a named pipe that only the same user can open, then exits.
/// </summary>
internal sealed class SingleInstance : IDisposable
{
    [DllImport("user32.dll")] private static extern bool AllowSetForegroundWindow(int processId);
    private const int ASFW_ANY = -1;

    private readonly Mutex _mutex;
    private readonly string _pipeName;
    private readonly CancellationTokenSource _stop = new();

    public bool IsFirst { get; }

    public SingleInstance(string name)
    {
        _mutex = new Mutex(true, $@"Local\{name}", out bool created);   // Local\ = this logon session only
        IsFirst = created;
        _pipeName = $"{name}-{Process.GetCurrentProcess().SessionId}";
    }

    /// <summary>Second instance: pass our files (as absolute paths) to the first one. False if it couldn't be reached.</summary>
    public bool SendToFirst(string[] args)
    {
        try
        {
            AllowSetForegroundWindow(ASFW_ANY);     // let the running window come to the front
            string[] full = args.Select(a => { try { return Path.GetFullPath(a); } catch { return a; } }).ToArray();
            using var client = new NamedPipeClientStream(".", _pipeName, PipeDirection.Out, PipeOptions.CurrentUserOnly);
            client.Connect(2000);
            using var writer = new StreamWriter(client, new UTF8Encoding(false));
            writer.Write(JsonSerializer.Serialize(full));
            writer.Flush();
            return true;
        }
        catch (Exception e) when (e is IOException or TimeoutException or UnauthorizedAccessException) { return false; }
    }

    /// <summary>First instance: call <paramref name="onFiles"/> (on a pool thread) whenever another launch sends files.</summary>
    public void Listen(Action<string[]> onFiles)
    {
        _ = Task.Run(async () =>
        {
            while (!_stop.IsCancellationRequested)
            {
                try
                {
                    using var server = new NamedPipeServerStream(_pipeName, PipeDirection.In, 1, PipeTransmissionMode.Byte,
                                                                 PipeOptions.Asynchronous | PipeOptions.CurrentUserOnly);
                    await server.WaitForConnectionAsync(_stop.Token);
                    var buffer = new byte[64 * 1024];                      // a file list is tiny; cap what we accept
                    int n = await server.ReadAsync(buffer, _stop.Token);
                    if (JsonSerializer.Deserialize<string[]>(Encoding.UTF8.GetString(buffer, 0, n)) is { } files) onFiles(files);
                }
                catch (OperationCanceledException) { break; }
                catch (Exception e) { Log.Write("single-instance: " + e.Message); await Task.Delay(500); }
            }
        });
    }

    public void Dispose() { _stop.Cancel(); try { _mutex.ReleaseMutex(); } catch { } _mutex.Dispose(); }
}
