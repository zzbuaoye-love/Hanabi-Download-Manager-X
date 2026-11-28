using Hanabi.Installer.Core;

namespace Hanabi.Installer.Smoke;

internal static class Program
{
    private static int Main(string[] args)
    {
        if (args.Length is not (1 or 4))
        {
            Console.Error.WriteLine("Usage:");
            Console.Error.WriteLine("  Hanabi.Installer.Smoke <setup.exe>");
            Console.Error.WriteLine("  Hanabi.Installer.Smoke <setup.exe> <update.hup> <base-version> <target-version>");
            return 2;
        }

        var temp = Directory.CreateTempSubdirectory("hanabi-owned-files-");
        try
        {
            Directory.CreateDirectory(Path.Combine(temp.FullName, "data"));
            var owned = Path.Combine(temp.FullName, "data", "owned.bin");
            var userFile = Path.Combine(temp.FullName, "data", "user.txt");
            File.WriteAllText(owned, "product");
            File.WriteAllText(userFile, "user");
            InstallerService.RemoveOwnedFiles(temp.FullName, ["data/owned.bin"]);
            if (File.Exists(owned) || File.ReadAllText(userFile) != "user")
                throw new InvalidDataException("Uninstall did not respect the file inventory");
        }
        finally { temp.Delete(recursive: true); }

        string setupPath = Path.GetFullPath(args[0]);
        if (!PayloadArchive.TryReadPayloadRange(setupPath, out long offset, out long length) || length <= 0)
        {
            throw new InvalidDataException("The setup payload footer could not be read.");
        }

        string extracted = PayloadArchive.ExtractEmbeddedPayload(setupPath);
        try
        {
            if (!InstallerPaths.HasValidFlutterLayout(extracted))
            {
                throw new InvalidDataException("The embedded payload does not contain a valid Flutter Windows layout.");
            }

            if (!File.Exists(InstallerPaths.GetNeoNsfExecutablePath(extracted)))
            {
                throw new InvalidDataException("The embedded payload does not contain data\\zzbuaoye_assets\\neonsf\\HanabiNeoNSF.exe.");
            }

            if (!File.Exists(InstallerPaths.GetInAppUpdaterExecutablePath(extracted)))
            {
                throw new InvalidDataException("The embedded payload does not contain data\\zzbuaoye_assets\\updater\\HanabiUpdater.exe.");
            }

            if (!File.Exists(InstallerPaths.GetUpdateExecutablePath(extracted)))
            {
                throw new InvalidDataException("The embedded payload does not contain update\\Update.exe.");
            }

            if (File.Exists(InstallerPaths.GetSetupExecutablePath(extracted)))
            {
                throw new InvalidDataException("The embedded payload contains an unnecessary full setup executable.");
            }
        }
        finally
        {
            PayloadArchive.TryDeleteDirectory(extracted);
        }

        if (args.Length == 4)
        {
            string updatePath = Path.GetFullPath(args[1]);
            UpdateManifest manifest = new UpdatePackageService().ReadManifest(updatePath);
            if (!string.Equals(manifest.Format, UpdatePackageService.ManifestFormat, StringComparison.Ordinal) ||
                !string.Equals(manifest.From, args[2], StringComparison.OrdinalIgnoreCase) ||
                !string.Equals(manifest.To, args[3], StringComparison.OrdinalIgnoreCase))
            {
                throw new InvalidDataException("The update manifest did not pass the smoke test.");
            }

            Console.WriteLine($"Smoke test passed. Payload offset={offset}, length={length}, changed={manifest.Files.Count}, deleted={manifest.Delete.Count}.");
        }
        else
        {
            Console.WriteLine($"Smoke test passed. Payload offset={offset}, length={length}.");
        }

        return 0;
    }
}
