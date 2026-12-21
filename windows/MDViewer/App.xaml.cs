using System.Windows;
using System.Windows.Threading;
using MDViewer.Core;

namespace MDViewer;

public partial class App : Application
{
    private void OnStartup(object sender, StartupEventArgs e)
    {
        Log.Write("start");
        AppDomain.CurrentDomain.UnhandledException += (_, ex) => Log.Write("UNHANDLED: " + ex.ExceptionObject);
        TaskScheduler.UnobservedTaskException += (_, ex) => Log.Write("UNOBSERVED: " + ex.Exception);
        DispatcherUnhandledException += (_, ex) =>
        {
            Log.Write("ERROR: " + ex.Exception);
            MessageBox.Show(ex.Exception.Message + "\n\nDetails: " + Log.UserLogPath, "MDViewer",
                            MessageBoxButton.OK, MessageBoxImage.Error);
            ex.Handled = true;
        };
        if (e.Args.Length >= 1 && e.Args[0] == "--selftest")        // path-confinement checks, no window
        {
            SelfTest.Run(e.Args.Length > 1 ? e.Args[1] : AppContext.BaseDirectory);
            Shutdown();
            return;
        }
        var window = new MainWindow(e.Args);
        window.Show();
    }
}
