using Microsoft.Win32;

namespace Hanabi.Installation;

internal static class InstalledFileInventory
{
    internal const string RegistryPath = @"Software\HanabiDownloadManagerX\Installer";
    internal const string ValueName = "OwnedFiles";

    internal static void Update(string directory, IEnumerable<string> added, IEnumerable<string> removed,
        IEnumerable<string>? legacyFiles = null)
    {
        if (!OperatingSystem.IsWindows()) return;
        using var key = Registry.CurrentUser.OpenSubKey(RegistryPath, writable: true);
        if (key?.GetValue("InstallPath") is not string registered ||
            !string.Equals(Path.TrimEndingDirectorySeparator(Path.GetFullPath(registered)),
                Path.TrimEndingDirectorySeparator(Path.GetFullPath(directory)), StringComparison.OrdinalIgnoreCase))
            return;

        var owned = new HashSet<string>(key.GetValue(ValueName) as string[] ?? legacyFiles ?? [],
            StringComparer.OrdinalIgnoreCase);
        owned.ExceptWith(removed.Select(path => path.Replace(Path.DirectorySeparatorChar, '/')));
        owned.UnionWith(added.Select(path => path.Replace(Path.DirectorySeparatorChar, '/')));
        key.SetValue(ValueName, owned.ToArray(), RegistryValueKind.MultiString);
    }
}
