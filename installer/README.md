# Hanabi Download Manager X Installer

This directory contains the Windows installer and packaging tools for Hanabi Download Manager X.
Setup uses Avalonia, the updater/uninstaller helper uses WinForms, and both share the `.NET 8` installer core for file staging, rollback, checksum verification, Windows registry integration, and shortcuts.

## Project layout

```text
installer/
├─ src/
│  ├─ Hanabi.Installer.Core/     install, rollback, checksums, process guard, registry, shortcuts
│  ├─ Hanabi.FullInstaller/      Avalonia full installer (Setup.exe)
│  └─ Hanabi.UpdateInstaller/    WinForms .hup differential updater & Windows uninstaller helper
├─ scripts/
│  └─ Build-Installers.ps1       end-to-end build and packaging script
└─ tests/
   ├─ Test-InstallerArtifacts.ps1
   ├─ Hanabi.Installer.Smoke.csproj
   └─ VisualQa/
      └─ Hanabi.Installer.VisualQa.csproj
```

## Build

From the repository root (`Hanabi-Download-Manager-X`), build everything (Flutter Windows release, NativeAOT NeoNSFX sidecar, NativeAOT in-app HanabiUpdater, and the installer artifacts):

```powershell
.\installer\scripts\Build-Installers.ps1
```

To reuse an already-built Flutter release (`build/windows/x64/runner/Release`), NeoNSFX (`build/neonsf/win-x64`), and in-app updater (`updater/dist`):

```powershell
.\installer\scripts\Build-Installers.ps1 -SkipAppBuild
```

The version is automatically read from `pubspec.yaml` (semver before `+`, e.g. `1.5.0`). You can also pass `-Version 1.5.0` explicitly to assert it matches `pubspec.yaml`.

To create a differential `.hup` update package against a previous release payload:

```powershell
.\installer\scripts\Build-Installers.ps1 `
  -BaseVersion 1.4.0 `
  -BasePayloadDirectory C:\path\to\base-1.4.0-win-x64
```

## Runtime & architecture adaptation

- **Flutter + Sidecars layout**: stages `HanabiDownloadManagerX.exe`, Flutter runtime/plugin `*.dll`, `data/` (`app.so`, `icudtl.dat`, `flutter_assets`), bundled `data/zzbuaoye_assets/neonsf/HanabiNeoNSF.exe`, `data/zzbuaoye_assets/updater/HanabiUpdater.exe`, `update/Update.exe`, and `LICENSE.txt`.
- **Auto-start compatibility**: writes `HKCU\Software\Microsoft\Windows\CurrentVersion\Run\SudaDownloadManager` with `"<InstallDir>\HanabiDownloadManagerX.exe" --autostart`, matching `lib/services/auto_start_service.dart` and `windows/runner/main.cpp`.
- **Process guard**: only targets `HanabiDownloadManagerX.exe`, `HanabiNeoNSF.exe`, and `HanabiUpdater.exe` running strictly inside the selected installation directory.
- **Uninstall & user data safety**: Windows Apps & Features invokes `update\Update.exe --uninstall`, which copies itself to `%TEMP%\HanabiDownloadManagerX\uninstall` before removing the registered installation directory, owned shortcuts, owned startup value, and installer registry keys. User downloads, logs, configuration, and plugins outside the install directory are untouched.

## Artifacts

Output is written to `installer/artifacts/<version>-win-x64/`:

```text
HanabiDownloadManagerX-v<version>-win-x64-Setup.exe
HanabiDownloadManagerX-v<version>-win-x64-full.zip
HanabiDownloadManagerX-v<version>-win-x64-Update.exe
HanabiDownloadManagerX-v<version>-win-x64-Update.hup   (when -BaseVersion is provided)
SHA256SUMS.txt
```

## Verification

```powershell
$packageDir = 'installer/artifacts/1.5.0-win-x64'
.\installer\tests\Test-InstallerArtifacts.ps1 -ArtifactDirectory $packageDir
dotnet run --project installer/tests/Hanabi.Installer.Smoke.csproj -c Release -- `
  "$packageDir/HanabiDownloadManagerX-v1.5.0-win-x64-Setup.exe"
```

Uninstall removes files recorded by the installer. Files added by the user are preserved. For installations created before the file inventory existed, uninstall removes known product binaries and leaves untracked files in place.

Self-contained .NET 8 builds use runtime and NativeAOT compiler packs at version 8.0.34 or newer. The SDK restores these packs through NuGet.
