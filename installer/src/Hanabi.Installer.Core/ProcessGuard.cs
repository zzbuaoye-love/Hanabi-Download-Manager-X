using System.Diagnostics;

namespace Hanabi.Installer.Core;

public static class ProcessGuard
{
    public static void EnsureClosed(string installDirectory, TimeSpan? timeout = null)
    {
        string normalizedDirectory = InstallerPaths.Normalize(installDirectory);
        string expectedExecutable = InstallerPaths.GetProductExecutablePath(normalizedDirectory);
        TimeSpan waitTimeout = timeout ?? TimeSpan.FromSeconds(8);

        // 1. Gracefully ask the main Flutter app under the exact install directory to close.
        foreach (Process process in Process.GetProcessesByName(
                     Path.GetFileNameWithoutExtension(InstallerPaths.ProductExecutableName)))
        {
            using (process)
            {
                if (process.Id == Environment.ProcessId)
                {
                    continue;
                }

                string? path = TryGetProcessPath(process);
                if (path is null ||
                    (!string.Equals(path, expectedExecutable, StringComparison.OrdinalIgnoreCase) &&
                     !InstallerPaths.IsOwnedPath(path, normalizedDirectory)))
                {
                    continue;
                }

                if (process.HasExited)
                {
                    continue;
                }

                if (process.MainWindowHandle != IntPtr.Zero)
                {
                    process.CloseMainWindow();
                }

                if (!process.WaitForExit((int)waitTimeout.TotalMilliseconds))
                {
                    throw new InvalidOperationException(
                        $"{InstallerPaths.ProductName} 仍在运行，请先从托盘菜单退出后再继续安装或更新");
                }
            }
        }

        // 2. Ensure the bundled NeoNSF download engine sidecar under the exact install directory has exited.
        EnsureSidecarClosed(
            Path.GetFileNameWithoutExtension(InstallerPaths.NeoNsfExecutableName),
            normalizedDirectory,
            gracePeriod: TimeSpan.FromSeconds(3),
            allowOrphanTerminate: true);

        // 3. Ensure any in-app updater process running from the exact install directory has exited.
        EnsureSidecarClosed(
            Path.GetFileNameWithoutExtension(InstallerPaths.InAppUpdaterExecutableName),
            normalizedDirectory,
            gracePeriod: TimeSpan.FromSeconds(5),
            allowOrphanTerminate: false);
    }

    public static void WaitForProcessExit(int processId, TimeSpan timeout)
    {
        if (processId <= 0 || processId == Environment.ProcessId)
        {
            return;
        }

        try
        {
            using Process process = Process.GetProcessById(processId);
            process.WaitForExit((int)timeout.TotalMilliseconds);
        }
        catch
        {
            // The process may already have exited.
        }
    }

    private static void EnsureSidecarClosed(
        string processName,
        string normalizedInstallDirectory,
        TimeSpan gracePeriod,
        bool allowOrphanTerminate)
    {
        foreach (Process process in Process.GetProcessesByName(processName))
        {
            using (process)
            {
                if (process.Id == Environment.ProcessId)
                {
                    continue;
                }

                string? path = TryGetProcessPath(process);
                if (path is null || !InstallerPaths.IsOwnedPath(path, normalizedInstallDirectory))
                {
                    continue;
                }

                if (process.HasExited)
                {
                    continue;
                }

                if (process.MainWindowHandle != IntPtr.Zero)
                {
                    process.CloseMainWindow();
                }

                if (process.WaitForExit((int)gracePeriod.TotalMilliseconds))
                {
                    continue;
                }

                if (allowOrphanTerminate)
                {
                    try
                    {
                        process.Kill(entireProcessTree: false);
                        if (process.WaitForExit(3000))
                        {
                            continue;
                        }
                    }
                    catch
                    {
                        // Fall through to report the locked sidecar clearly.
                    }
                }

                throw new InvalidOperationException(
                    $"检测到安装目录中的组件 {processName} 仍在运行，请退出相关进程后重试");
            }
        }
    }

    private static string? TryGetProcessPath(Process process)
    {
        try
        {
            return process.MainModule?.FileName;
        }
        catch
        {
            return null;
        }
    }
}
