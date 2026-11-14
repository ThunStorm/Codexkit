using System;
using System.Drawing;
using System.IO;
using System.Reflection;
using System.Windows.Forms;
using Microsoft.Win32;

// Runs the installed binary's real context, timer, process monitor and App Server.
internal static class LifecycleProbe
{
    [STAThread]
    private static int Main(string[] args)
    {
        string log = args[1];
        Action<string> record = message => File.AppendAllText(log,
            DateTime.Now.ToString("O") + " " + message + Environment.NewLine);
        Application.SetUnhandledExceptionMode(UnhandledExceptionMode.ThrowException);
        ApplicationContext context = null;
        try
        {
            Application.EnableVisualStyles();
            Assembly binary = Assembly.LoadFrom(args[0]);
            Type type = binary.GetType("CodexMenuMeter.TrayApplicationContext", true);
            using (RegistryKey run = Registry.CurrentUser.OpenSubKey(
                @"Software\Microsoft\Windows\CurrentVersion\Run", true))
            {
                object original = run.GetValue("CodexMenuMeter");
                try { context = (ApplicationContext)Activator.CreateInstance(type, true); }
                finally
                {
                    if (original == null) run.DeleteValue("CodexMenuMeter", false);
                    else run.SetValue("CodexMenuMeter", original);
                }
            }
            BindingFlags flags = BindingFlags.Instance | BindingFlags.NonPublic;
            NotifyIcon tray = (NotifyIcon)type.GetField("notifyIcon", flags).GetValue(context);
            int phase = 0;
            DateTime deadline = DateTime.UtcNow.AddMinutes(3);
            bool success = false;
            using (Timer observer = new Timer { Interval = 250 })
            {
                observer.Tick += delegate
                {
                    object quota = type.GetField("quota", flags).GetValue(context);
                    if (phase == 0 && tray.Visible && quota != null)
                    {
                        record("READY: installed binary visible; " + tray.Text);
                        phase = 1;
                    }
                    else if (phase == 1 && !tray.Visible)
                    {
                        if (tray.Icon != null) throw new Exception("Hidden tray retained icon");
                        record("HIDDEN: real Codex exit detected; icon detached");
                        phase = 2;
                    }
                    else if (phase == 2 && tray.Visible && quota != null)
                    {
                        if (tray.Icon == null || tray.Icon.Handle == IntPtr.Zero)
                            throw new Exception("Reactivated icon handle invalid");
                        using (Bitmap bitmap = tray.Icon.ToBitmap())
                            bitmap.Save(Path.ChangeExtension(log, ".png"));
                        record("PASS: real Codex relaunch; valid icon; " + tray.Text);
                        success = true;
                        context.ExitThread();
                    }
                    if (DateTime.UtcNow > deadline) throw new TimeoutException("Lifecycle verification timed out, phase=" + phase);
                };
                observer.Start();
                Application.Run(context);
            }
            context = null;
            return success ? 0 : 1;
        }
        catch (Exception error) { record("FAIL: " + error); return 1; }
        finally { if (context != null) context.ExitThread(); }
    }
}
