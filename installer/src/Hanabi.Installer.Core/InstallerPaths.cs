using Microsoft.Win32;

namespace Hanabi.Installer.Core;

public static class InstallerPaths
{
    public const string ProductName = "Hanabi Download Manager X";
    public const string ShortProductName = "Hanabi X";
    public const string InstallFolderName = "HanabiDownloadManagerX";
    public const string PublisherName = "ZZBuAoYe";
    public const string ProductUrl = "https://x.zzbuaoye.net";

    public const string ProductExecutableName = "HanabiDownloadManagerX.exe";
    public const string FlutterRuntimeDllName = "flutter_windows.dll";
    public const string SetupExecutableName = "HanabiDownloadManagerX-Setup.exe";
    public const string UpdateExecutableName = "Update.exe";
    public const string SupportDirectoryName = "update";

    public const string NeoNsfExecutableName = "HanabiNeoNSF.exe";
    public const string InAppUpdaterExecutableName = "HanabiUpdater.exe";

    public const string InstallerRegistryPath = Hanabi.Installation.InstalledFileInventory.RegistryPath;
    public const string UninstallRegistryPath =
        @"Software\Microsoft\Windows\CurrentVersion\Uninstall\HanabiDownloadManagerX";
    public const string StartupRegistryPath =
        @"Software\Microsoft\Windows\CurrentVersion\Run";

    // Must match lib/services/auto_start_service.dart and windows/runner/main.cpp
    public const string StartupValueName = "SudaDownloadManager";
    public const string StartupArguments = "--autostart";

    public static string DefaultInstallDirectory => Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
        "Programs",
        InstallFolderName);

    public static string StartMenuDirectory => Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.StartMenu),
        "Programs",
        ProductName);

    public static string DesktopDirectory =>
        Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory);

    public static string GetProductExecutablePath(string installDirectory) =>
        Path.Combine(Normalize(installDirectory), ProductExecutableName);

    public static string GetFlutterRuntimeDllPath(string installDirectory) =>
        Path.Combine(Normalize(installDirectory), FlutterRuntimeDllName);

    public static string GetFlutterAppLibraryPath(string installDirectory) =>
        Path.Combine(Normalize(installDirectory), "data", "app.so");

    public static string GetFlutterIcuDataPath(string installDirectory) =>
        Path.Combine(Normalize(installDirectory), "data", "icudtl.dat");

    public static string GetNeoNsfExecutablePath(string installDirectory) =>
        Path.Combine(Normalize(installDirectory), "data", "zzbuaoye_assets", "neonsf", NeoNsfExecutableName);

    public static string GetInAppUpdaterExecutablePath(string installDirectory) =>
        Path.Combine(Normalize(installDirectory), "data", "zzbuaoye_assets", "updater", InAppUpdaterExecutableName);

    public static string GetSupportDirectory(string installDirectory) =>
        Path.Combine(Normalize(installDirectory), SupportDirectoryName);

    public static string GetSetupExecutablePath(string installDirectory) =>
        Path.Combine(GetSupportDirectory(installDirectory), SetupExecutableName);

    public static string GetUpdateExecutablePath(string installDirectory) =>
        Path.Combine(GetSupportDirectory(installDirectory), UpdateExecutableName);

    public static bool HasValidFlutterLayout(string directory)
    {
        if (!Directory.Exists(directory))
        {
            return false;
        }

        string normalized = Normalize(directory);
        return File.Exists(GetProductExecutablePath(normalized)) &&
               File.Exists(GetFlutterRuntimeDllPath(normalized)) &&
               File.Exists(GetFlutterAppLibraryPath(normalized)) &&
               File.Exists(GetFlutterIcuDataPath(normalized));
    }

    public static string Normalize(string path) =>
        Path.GetFullPath(Environment.ExpandEnvironmentVariables(path.Trim()));

    public static bool IsUsableInstallDirectory(string path, out string error)
    {
        error = string.Empty;
        try
        {
            string fullPath = Normalize(path);
            string? root = Path.GetPathRoot(fullPath);
            if (string.IsNullOrWhiteSpace(root) ||
                string.Equals(fullPath.TrimEnd(Path.DirectorySeparatorChar), root.TrimEnd(Path.DirectorySeparatorChar), StringComparison.OrdinalIgnoreCase))
            {
                error = "安装目录不能是磁盘根目录";
                return false;
            }

            if (fullPath.Length > 240)
            {
                error = "安装目录路径过长";
                return false;
            }

            return true;
        }
        catch (Exception ex) when (ex is ArgumentException or NotSupportedException or PathTooLongException)
        {
            error = "安装目录无效";
            return false;
        }
    }

    public static bool IsOwnedPath(string candidate, string installDirectory)
    {
        string normalizedCandidate = Normalize(candidate).TrimEnd(Path.DirectorySeparatorChar);
        string normalizedInstall = Normalize(installDirectory).TrimEnd(Path.DirectorySeparatorChar);
        return string.Equals(normalizedCandidate, normalizedInstall, StringComparison.OrdinalIgnoreCase) ||
               normalizedCandidate.StartsWith(normalizedInstall + Path.DirectorySeparatorChar, StringComparison.OrdinalIgnoreCase);
    }

    public static RegistryKey? OpenInstallerKey(bool writable) =>
        Registry.CurrentUser.OpenSubKey(InstallerRegistryPath, writable);
}
