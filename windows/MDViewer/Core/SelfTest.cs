using System.Diagnostics;
using System.IO;
using System.Text;
using System.Windows;

namespace MDViewer.Core;

/// <summary>
/// MDViewer.exe --selftest &lt;folder with docs\ and secret\&gt;
/// Copies the test files to a temp folder, creates a real directory junction (and a symlink if allowed), then throws
/// hostile relative paths at PathPolicy and logs PASS/FAIL for each. Needs no window and changes nothing outside %TEMP%.
/// </summary>
internal static class SelfTest
{
    private sealed record Case(string Name, string Relative, bool Images, bool ShouldOpen, Denied? Expect = null, long Max = long.MaxValue);

    public static void Run(string sourceRoot)
    {
        var report = new StringBuilder();
        void Line(string s) { report.AppendLine(s); Log.Write("selftest: " + s); }

        string temp = Path.Combine(Path.GetTempPath(), "mdv-selftest-" + Guid.NewGuid().ToString("N")[..8]);
        string docs = Path.Combine(temp, "docs"), secret = Path.Combine(temp, "secret"), evil = Path.Combine(temp, "docs-evil");
        string junction = Path.Combine(docs, "junction"), symdir = Path.Combine(docs, "symdir");
        bool haveJunction = false, haveSymlink = false;
        try
        {
            Line($"source: {sourceRoot}   temp: {temp}");
            CopyTree(Path.Combine(sourceRoot, "docs"), docs);
            CopyTree(Path.Combine(sourceRoot, "secret"), secret);
            Directory.CreateDirectory(evil);
            File.Copy(Path.Combine(docs, "ok-here.png"), Path.Combine(evil, "x.png"));
            File.WriteAllText(Path.Combine(secret, "outside.md"), "# outside\n");

            var psi = new ProcessStartInfo("cmd.exe", $"/c mklink /J \"{junction}\" \"{secret}\"")
                { CreateNoWindow = true, UseShellExecute = false, RedirectStandardOutput = true };
            using (var p = Process.Start(psi)) { p?.WaitForExit(10000); }
            haveJunction = Directory.Exists(junction);
            try { Directory.CreateSymbolicLink(symdir, secret); haveSymlink = Directory.Exists(symdir); } catch (Exception e) { Line("symlink not created (needs privilege): " + e.GetType().Name); }
            Line($"junction created: {haveJunction}   symlink created: {haveSymlink}");

            var cases = new List<Case>
            {
                new("image in same folder", "ok-here.png", true, true),
                new("image in subfolder", "images/ok.png", true, true),
                new("image, different letter case", "OK-HERE.PNG", true, true),
                new("markdown in subfolder", "sub/page.md", false, true),
                new("../ to sibling folder", "../secret/secret.png", true, false, Denied.Outside),
                new("..\\ backslash form", "..\\secret\\secret.png", true, false, Denied.Outside),
                new("sibling with same prefix (docs-evil)", "../docs-evil/x.png", true, false, Denied.Outside),
                new("markdown outside", "../secret/outside.md", false, false, Denied.Outside),
                new("absolute drive path", @"C:\Windows\win.ini", true, false, Denied.BadPath),
                new("rooted path", "/Windows/win.ini", true, false, Denied.BadPath),
                new("UNC path", @"\\localhost\c$\Windows\win.ini", true, false, Denied.BadPath),
                new("alternate data stream", "ok-here.png:evil", true, false, Denied.BadPath),
                new("empty path", "", true, false, Denied.BadPath),
                new("NUL character", "a\0b.png", true, false, Denied.BadPath),
                new("device name 'con'", "con", true, false, Denied.NotAllowedType),
                new("device name 'nul.png'", "nul.png", true, false, Denied.NotFound),
                new("device name 'aux.png'", "aux.png", true, false, Denied.NotFound),
                new("non-image as image", "README.md", true, false, Denied.NotAllowedType),
                new("non-markdown as link", "ok-here.png", false, false, Denied.NotAllowedType),
                new("size cap (100 bytes)", "ok-here.png", true, false, Denied.TooLarge, 100),
            };
            if (haveJunction)
            {
                cases.Add(new("junction to outside: image", "junction/secret.png", true, false, Denied.Outside));
                cases.Add(new("junction to outside: markdown", "junction/outside.md", false, false, Denied.Outside));
            }
            else Line("SKIP junction cases (mklink /J failed)");
            if (haveSymlink) cases.Add(new("symlink to outside: image", "symdir/secret.png", true, false, Denied.Outside));

            int pass = 0, fail = 0;
            foreach (var c in cases)
            {
                Func<string, bool> allowed = c.Images ? DocumentTab.ImageTypes.ContainsKey : PathPolicy.MarkdownExtensions.Contains;
                using var opened = PathPolicy.OpenConfined(docs, docs, c.Relative, allowed, c.Max, out var reason);
                bool did = opened is not null;
                bool ok = did == c.ShouldOpen && (c.ShouldOpen || c.Expect is null || reason == c.Expect);
                if (ok) pass++; else fail++;
                Line($"{(ok ? "PASS" : "FAIL")}  {c.Name}: opened={did}{(did ? "" : $" reason={reason}")}"
                     + (ok ? "" : $"   (expected opened={c.ShouldOpen}{(c.Expect is { } x ? $" reason={x}" : "")})"));
            }
            Line($"RESULT: {pass} passed, {fail} failed");
            if (fail > 0) Log.Write("selftest: FAILURES — see lines above");
        }
        catch (Exception e)
        {
            Line("selftest crashed: " + e);
        }
        finally
        {
            // Remove the junction/symlink themselves first so deleting the tree can never follow them.
            foreach (var link in new[] { junction, symdir })
                try { if (Directory.Exists(link)) Directory.Delete(link, false); } catch { }
            try { Directory.Delete(temp, true); } catch { }
        }
        MessageBox.Show(report.ToString(), "MDViewer self-test", MessageBoxButton.OK);
    }

    private static void CopyTree(string from, string to)
    {
        Directory.CreateDirectory(to);
        foreach (var f in Directory.GetFiles(from))
            if (new FileInfo(f).Length < 1_000_000) File.Copy(f, Path.Combine(to, Path.GetFileName(f)), true);
        foreach (var d in Directory.GetDirectories(from)) CopyTree(d, Path.Combine(to, Path.GetFileName(d)));
    }
}
