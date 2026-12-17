using System;
using System.IO;
using Microsoft.Win32;
using ActivityTracker.Core.Database;

namespace ActivityTracker.App;

/// Starts the app at Windows sign-in via the per-user Run registry key
/// (HKCU\Software\Microsoft\Windows\CurrentVersion\Run) — no admin rights needed.
/// The registry is the source of truth, so changes made in Task Manager's
/// Startup tab are reflected too.
public static class LaunchAtLogin
{
    private const string RunKeyPath = @"Software\Microsoft\Windows\CurrentVersion\Run";
    private const string ValueName = "ActivityTracker";

    public static bool IsEnabled
    {
        get
        {
            if (!OperatingSystem.IsWindows()) return false;
            try
            {
                using var key = Registry.CurrentUser.OpenSubKey(RunKeyPath);
                return key?.GetValue(ValueName) is string;
            }
            catch { return false; }
        }
    }

    public static bool SetEnabled(bool enabled)
    {
        if (!OperatingSystem.IsWindows()) return false;
        try
        {
            using var key = Registry.CurrentUser.CreateSubKey(RunKeyPath);
            if (enabled)
            {
                var exe = Environment.ProcessPath;
                if (string.IsNullOrEmpty(exe)) return false;
                key.SetValue(ValueName, $"\"{exe}\"");
            }
            else
            {
                key.DeleteValue(ValueName, throwOnMissingValue: false);
            }
            return true;
        }
        catch (Exception ex)
        {
            Log.Info($"Launch at login change failed: {ex.Message}");
            return false;
        }
    }

    /// Enable once, on the very first run; afterwards the user's choice is never overridden.
    public static void ApplyDefaultOnFirstLaunch()
    {
        try
        {
            var marker = Path.Combine(DatabaseManager.AppDataDirectory, ".launch-at-login-configured");
            if (File.Exists(marker)) return;
            File.WriteAllText(marker, "");
            SetEnabled(true);
        }
        catch (Exception ex)
        {
            Log.Info($"Launch at login default failed: {ex.Message}");
        }
    }
}
