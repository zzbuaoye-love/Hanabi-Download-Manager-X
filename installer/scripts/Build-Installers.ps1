[CmdletBinding()]
param(
    [string]$Version = "",
    [string]$Configuration = "Release",
    [string]$Runtime = "win-x64",
    [string]$BasePayloadDirectory = "",
    [string]$BaseVersion = "",
    [switch]$SkipAppBuild,
    [switch]$SkipBuild
)

$ErrorActionPreference = "Stop"
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem

$repoRoot = (Resolve-Path (Join-Path $PSScriptRoot "..\..")).Path
$installerRoot = Join-Path $repoRoot "installer"

# Ensure vswhere is on PATH for NativeAOT builds (NeoNSF & HanabiUpdater).
$vsInstallerDir = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer"
if (Test-Path (Join-Path $vsInstallerDir "vswhere.exe") -PathType Leaf) {
    $env:PATH = "$vsInstallerDir;$env:PATH"
}

function Get-PubspecSemver {
    param([string]$PubspecPath)

    if (-not (Test-Path -LiteralPath $PubspecPath -PathType Leaf)) {
        throw "pubspec.yaml was not found at $PubspecPath."
    }

    $match = Select-String -LiteralPath $PubspecPath -Pattern '^\s*version:\s*([^\s#]+)' | Select-Object -First 1
    if ($null -eq $match) {
        throw "Unable to read version from $PubspecPath."
    }

    $rawVersion = $match.Matches[0].Groups[1].Value.Trim()
    return ($rawVersion -split '\+', 2)[0]
}

$pubspecVersion = Get-PubspecSemver (Join-Path $repoRoot "pubspec.yaml")
if ([string]::IsNullOrWhiteSpace($Version)) {
    $Version = $pubspecVersion
}
elseif ($Version -ne $pubspecVersion) {
    throw "Requested version $Version differs from pubspec.yaml version $pubspecVersion."
}

$workRoot = Join-Path $installerRoot ".work\$Version-$Runtime"
$artifactRoot = Join-Path $installerRoot "artifacts\$Version-$Runtime"
$flutterReleaseDir = Join-Path $repoRoot "build\windows\x64\runner\Release"
$neonsfDistDir = Join-Path $repoRoot "build\neonsf\win-x64"
$inAppUpdaterDistDir = Join-Path $repoRoot "updater\dist"
$fullPublish = Join-Path $workRoot "full-installer-publish"
$updatePublish = Join-Path $workRoot "update-installer-publish"
$installedPayload = Join-Path $workRoot "installed-payload"
$payloadZip = Join-Path $workRoot "application-payload.zip"

if ([string]::IsNullOrWhiteSpace($BasePayloadDirectory) -and -not [string]::IsNullOrWhiteSpace($BaseVersion)) {
    $candidateBase = Join-Path $installerRoot ".work\published-$BaseVersion\setup-payload"
    if (-not (Test-Path $candidateBase -PathType Container)) {
        $candidateBase = Join-Path $installerRoot ".work\base-$BaseVersion-$Runtime"
    }
    if (Test-Path $candidateBase -PathType Container) {
        $BasePayloadDirectory = $candidateBase
    }
}

if (-not [string]::IsNullOrWhiteSpace($BaseVersion) -and [string]::IsNullOrWhiteSpace($BasePayloadDirectory)) {
    throw "The published $BaseVersion payload is required to build a differential update. Pass -BasePayloadDirectory."
}

function Invoke-CheckedCommand {
    param(
        [string]$FilePath,
        [string[]]$Arguments
    )

    & $FilePath @Arguments
    if ($LASTEXITCODE -ne 0) {
        throw "Command '$FilePath $($Arguments -join ' ')' failed with exit code $LASTEXITCODE."
    }
}

function New-ZipFromDirectory {
    param(
        [string]$SourceDirectory,
        [string]$DestinationZip
    )

    $parent = Split-Path $DestinationZip -Parent
    if (-not [string]::IsNullOrWhiteSpace($parent)) {
        New-Item -ItemType Directory -Force -Path $parent | Out-Null
    }

    if (Test-Path -LiteralPath $DestinationZip) {
        Remove-Item -LiteralPath $DestinationZip -Force
    }

    [IO.Compression.ZipFile]::CreateFromDirectory(
        $SourceDirectory,
        $DestinationZip,
        [IO.Compression.CompressionLevel]::Optimal,
        $false
    )
}

function Get-RelativeFileMap {
    param([string]$Root)

    $rootPath = (Resolve-Path $Root).Path
    $rootUri = [Uri]::new(($rootPath.TrimEnd('\') + '\'))
    $map = @{}
    foreach ($file in Get-ChildItem -LiteralPath $rootPath -File -Recurse) {
        $relative = [Uri]::UnescapeDataString($rootUri.MakeRelativeUri([Uri]$file.FullName).ToString()).Replace('\', '/')
        $map[$relative] = $file.FullName
    }
    return $map
}

function Add-EmbeddedPayload {
    param(
        [string]$InstallerPath,
        [string]$PayloadPath
    )

    $payloadBytes = [IO.File]::ReadAllBytes($PayloadPath)
    $markerBytes = [Text.Encoding]::ASCII.GetBytes("HANABI_PAYLOAD_V1")
    $stream = [IO.File]::Open($InstallerPath, [IO.FileMode]::Append, [IO.FileAccess]::Write, [IO.FileShare]::Read)
    try {
        $stream.Write($payloadBytes, 0, $payloadBytes.Length)
        $writer = [IO.BinaryWriter]::new($stream, [Text.Encoding]::UTF8, $true)
        try {
            $writer.Write([int64]$payloadBytes.Length)
            $writer.Write($markerBytes)
            $writer.Flush()
        }
        finally {
            $writer.Dispose()
        }
    }
    finally {
        $stream.Dispose()
    }
}

New-Item -ItemType Directory -Force -Path $workRoot, $artifactRoot | Out-Null

# 1. Build Flutter app + NativeAOT NeoNSF + NativeAOT HanabiUpdater (unless skipped)
if (-not $SkipBuild -and -not $SkipAppBuild) {
    Push-Location $repoRoot
    try {
        $rhttpFixScript = Join-Path $repoRoot "scripts\apply-rhttp-windows-fix.ps1"
        if (Test-Path -LiteralPath $rhttpFixScript -PathType Leaf) {
            Write-Host "[1/6] Applying rhttp Windows fix..."
            & $rhttpFixScript
        }

        Write-Host "[2/6] Syncing l10n..."
        Invoke-CheckedCommand "dart" @("run", "tool\sync_l10n.dart")

        Write-Host "[3/6] Building NativeAOT NeoNSFX sidecar..."
        & (Join-Path $repoRoot "neonsf\build_dotnet.ps1")

        Write-Host "[4/6] Building Flutter Windows release..."
        Invoke-CheckedCommand "flutter" @("build", "windows", "--release")

        Write-Host "[5/6] Building NativeAOT in-app HanabiUpdater..."
        & (Join-Path $repoRoot "updater\build_dotnet.ps1")

        $neonsfTestScript = Join-Path $repoRoot "scripts\test-neonsf-bundle.ps1"
        if (Test-Path -LiteralPath $neonsfTestScript -PathType Leaf) {
            & $neonsfTestScript -BundleDirectory $neonsfDistDir
        }

        $updaterTestScript = Join-Path $repoRoot "scripts\test-updater-bundle.ps1"
        if (Test-Path -LiteralPath $updaterTestScript -PathType Leaf) {
            & $updaterTestScript -BundleDirectory $inAppUpdaterDistDir
        }
    }
    finally {
        Pop-Location
    }
}

# 2. Build Hanabi.FullInstaller and Hanabi.UpdateInstaller
if (-not $SkipBuild) {
    Write-Host "[6/6] Publishing installer and updater executables (v$Version)..."
    foreach ($publishDirectory in @($fullPublish, $updatePublish, $installedPayload)) {
        if (Test-Path -LiteralPath $publishDirectory) {
            Remove-Item -LiteralPath $publishDirectory -Recurse -Force
        }
    }

    Invoke-CheckedCommand "dotnet" @(
        "publish", (Join-Path $installerRoot "src\Hanabi.FullInstaller\Hanabi.FullInstaller.csproj"),
        "-c", $Configuration,
        "-r", $Runtime,
        "--self-contained", "true",
        "-p:Version=$Version",
        "-p:PublishSingleFile=true",
        "-p:IncludeNativeLibrariesForSelfExtract=true",
        "-p:EnableCompressionInSingleFile=true",
        "-p:DebugType=None",
        "-p:DebugSymbols=false",
        "-o", $fullPublish,
        "--nologo"
    )

    Invoke-CheckedCommand "dotnet" @(
        "publish", (Join-Path $installerRoot "src\Hanabi.UpdateInstaller\Hanabi.UpdateInstaller.csproj"),
        "-c", $Configuration,
        "-r", $Runtime,
        "--self-contained", "true",
        "-p:Version=$Version",
        "-p:PublishSingleFile=true",
        "-p:IncludeNativeLibrariesForSelfExtract=true",
        "-p:EnableCompressionInSingleFile=true",
        "-p:DebugType=None",
        "-p:DebugSymbols=false",
        "-o", $updatePublish,
        "--nologo"
    )
}

# 3. Validate all required runtime pieces
$requiredReleaseFiles = @(
    (Join-Path $flutterReleaseDir "HanabiDownloadManagerX.exe"),
    (Join-Path $flutterReleaseDir "flutter_windows.dll"),
    (Join-Path $flutterReleaseDir "data\app.so"),
    (Join-Path $flutterReleaseDir "data\icudtl.dat")
)
foreach ($requiredFile in $requiredReleaseFiles) {
    if (-not (Test-Path -LiteralPath $requiredFile -PathType Leaf)) {
        throw "Flutter release output is missing required file: $requiredFile"
    }
}

$neonsfExe = Join-Path $neonsfDistDir "HanabiNeoNSF.exe"
if (-not (Test-Path -LiteralPath $neonsfExe -PathType Leaf)) {
    throw "NeoNSFX sidecar output is missing: $neonsfExe. Run neonsf\build_dotnet.ps1 or omit -SkipAppBuild."
}

foreach ($updaterFile in @("HanabiUpdater.exe", "av_libglesv2.dll", "libHarfBuzzSharp.dll", "libSkiaSharp.dll")) {
    $updaterFilePath = Join-Path $inAppUpdaterDistDir $updaterFile
    if (-not (Test-Path -LiteralPath $updaterFilePath -PathType Leaf)) {
        throw "In-app HanabiUpdater bundle is missing required file: $updaterFilePath"
    }
}

$setupSource = Join-Path $fullPublish "Hanabi.FullInstaller.exe"
$updateSource = Join-Path $updatePublish "Hanabi.UpdateInstaller.exe"
if (-not (Test-Path -LiteralPath $setupSource -PathType Leaf)) {
    throw "Full installer publish output is missing Hanabi.FullInstaller.exe."
}
if (-not (Test-Path -LiteralPath $updateSource -PathType Leaf)) {
    throw "Update installer publish output is missing Hanabi.UpdateInstaller.exe."
}

# 4. Stage installed payload matching Hanabi Download Manager X runtime layout
if (Test-Path -LiteralPath $installedPayload) {
    Remove-Item -LiteralPath $installedPayload -Recurse -Force
}
New-Item -ItemType Directory -Force -Path $installedPayload, (Join-Path $installedPayload "update") | Out-Null

Copy-Item -LiteralPath (Join-Path $flutterReleaseDir "HanabiDownloadManagerX.exe") -Destination $installedPayload -Force
foreach ($dll in Get-ChildItem -LiteralPath $flutterReleaseDir -Filter "*.dll" -File) {
    Copy-Item -LiteralPath $dll.FullName -Destination $installedPayload -Force
}
Copy-Item -LiteralPath (Join-Path $flutterReleaseDir "data") -Destination (Join-Path $installedPayload "data") -Recurse -Force

$stagedAssetsDir = Join-Path $installedPayload "data\zzbuaoye_assets"
$stagedUpdaterDir = Join-Path $stagedAssetsDir "updater"
$stagedNeonsfDir = Join-Path $stagedAssetsDir "neonsf"
foreach ($dir in @($stagedUpdaterDir, $stagedNeonsfDir)) {
    if (Test-Path -LiteralPath $dir) {
        Remove-Item -LiteralPath $dir -Recurse -Force
    }
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
}
Copy-Item -Path (Join-Path $inAppUpdaterDistDir "*") -Destination $stagedUpdaterDir -Recurse -Force
Copy-Item -Path (Join-Path $neonsfDistDir "*") -Destination $stagedNeonsfDir -Recurse -Force

Copy-Item -LiteralPath $updateSource -Destination (Join-Path $installedPayload "update\Update.exe") -Force
Copy-Item -LiteralPath (Join-Path $repoRoot "LICENSE") -Destination (Join-Path $installedPayload "LICENSE.txt") -Force
$pluginsLicense = Join-Path $repoRoot "plugins\LICENSE"
if (Test-Path -LiteralPath $pluginsLicense -PathType Leaf) {
    Copy-Item -LiteralPath $pluginsLicense -Destination (Join-Path $installedPayload "LICENSE.plugins.txt") -Force
}

# 5. Archive payload and build artifacts
New-ZipFromDirectory -SourceDirectory $installedPayload -DestinationZip $payloadZip

$artifactNames = @(
    "HanabiDownloadManagerX-v$Version-$Runtime-Setup.exe",
    "HanabiDownloadManagerX-v$Version-$Runtime-Update.exe",
    "HanabiDownloadManagerX-v$Version-$Runtime-Update.hup",
    "HanabiDownloadManagerX-v$Version-$Runtime-full.zip",
    "SHA256SUMS.txt"
)
foreach ($artifactName in $artifactNames) {
    $artifactPath = Join-Path $artifactRoot $artifactName
    if (Test-Path -LiteralPath $artifactPath -PathType Leaf) {
        Remove-Item -LiteralPath $artifactPath -Force
    }
}

$setupPath = Join-Path $artifactRoot "HanabiDownloadManagerX-v$Version-$Runtime-Setup.exe"
Copy-Item -LiteralPath $setupSource -Destination $setupPath -Force
Add-EmbeddedPayload -InstallerPath $setupPath -PayloadPath $payloadZip

$fullZipPath = Join-Path $artifactRoot "HanabiDownloadManagerX-v$Version-$Runtime-full.zip"
Copy-Item -LiteralPath $payloadZip -Destination $fullZipPath -Force

Copy-Item -LiteralPath $updateSource -Destination (Join-Path $artifactRoot "HanabiDownloadManagerX-v$Version-$Runtime-Update.exe") -Force

# 6. Build differential .hup update package when a baseline payload is provided
if (-not [string]::IsNullOrWhiteSpace($BasePayloadDirectory)) {
    if (-not (Test-Path -LiteralPath $BasePayloadDirectory -PathType Container)) {
        throw "Base payload directory was not found: $BasePayloadDirectory"
    }

    $baseMap = Get-RelativeFileMap $BasePayloadDirectory
    $newMap = Get-RelativeFileMap $installedPayload
    $updateRoot = Join-Path $workRoot "update-content"
    if (Test-Path -LiteralPath $updateRoot) {
        Remove-Item -LiteralPath $updateRoot -Recurse -Force
    }
    New-Item -ItemType Directory -Force -Path $updateRoot | Out-Null

    $changedFiles = [Collections.Generic.List[object]]::new()
    foreach ($relative in $newMap.Keys) {
        $newPath = $newMap[$relative]
        $isChanged = $true
        if ($baseMap.ContainsKey($relative)) {
            $oldHash = (Get-FileHash -LiteralPath $baseMap[$relative] -Algorithm SHA256).Hash
            $newHash = (Get-FileHash -LiteralPath $newPath -Algorithm SHA256).Hash
            $isChanged = -not [string]::Equals($oldHash, $newHash, [StringComparison.OrdinalIgnoreCase])
        }
        if ($isChanged) {
            $destination = Join-Path $updateRoot $relative.Replace('/', '\')
            New-Item -ItemType Directory -Force -Path (Split-Path $destination -Parent) | Out-Null
            Copy-Item -LiteralPath $newPath -Destination $destination -Force
            $hash = Get-FileHash -LiteralPath $newPath -Algorithm SHA256
            $changedFiles.Add([ordered]@{
                    path   = $relative
                    sha256 = $hash.Hash
                    size   = (Get-Item -LiteralPath $newPath).Length
                })
        }
    }

    $deletedFiles = [Collections.Generic.List[string]]::new()
    foreach ($relative in $baseMap.Keys) {
        if (-not $newMap.ContainsKey($relative)) {
            $deletedFiles.Add($relative)
        }
    }

    $manifest = [ordered]@{
        format = "hanabi-update-1"
        from   = $BaseVersion
        to     = $Version
        files  = $changedFiles.ToArray()
        delete = $deletedFiles.ToArray()
    }
    $manifestPath = Join-Path $updateRoot "update.manifest.json"
    $manifest | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $manifestPath -Encoding UTF8

    $updatePath = Join-Path $artifactRoot "HanabiDownloadManagerX-v$Version-$Runtime-Update.hup"
    $updateZipPath = Join-Path $workRoot "update-package.zip"
    New-ZipFromDirectory -SourceDirectory $updateRoot -DestinationZip $updateZipPath
    Move-Item -LiteralPath $updateZipPath -Destination $updatePath -Force
}

$hashLines = foreach ($artifact in Get-ChildItem -LiteralPath $artifactRoot -File | Where-Object Name -ne "SHA256SUMS.txt") {
    $hash = Get-FileHash -LiteralPath $artifact.FullName -Algorithm SHA256
    "{0}  {1}" -f $hash.Hash.ToLowerInvariant(), $artifact.Name
}
$hashLines | Set-Content -LiteralPath (Join-Path $artifactRoot "SHA256SUMS.txt") -Encoding ASCII

$savedBase = Join-Path $installerRoot ".work\base-$Version-$Runtime"
if (Test-Path -LiteralPath $savedBase) {
    Remove-Item -LiteralPath $savedBase -Recurse -Force
}
Copy-Item -LiteralPath $installedPayload -Destination $savedBase -Recurse -Force

Write-Host "Installer artifacts written to $artifactRoot"
