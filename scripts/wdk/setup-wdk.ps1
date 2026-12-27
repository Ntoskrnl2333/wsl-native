<#
.SYNOPSIS
    Unpack the WDK 7.1.0 build environment (the toolchain used by NativeShell)
    into a user-writable directory without administrator rights.

.DESCRIPTION
    The official KitSetup.exe installer needs elevation.  This script instead
    downloads the original ISO, extracts only the MSI packages that make up
    the build environment and merges their payloads into
    <ToolsDir>\7600.16385.1, which is exactly the tree that build-native.cmd
    looks for.

    Requirements: Python 3, Windows 10 1803+ (for tar.exe), and a copy of the
    WDK ISO (downloaded automatically when missing, ~620 MB).

.PARAMETER ToolsDir
    Where the ISO, LessMSI and the unpacked WDK tree are stored.
    Default: <repo>\tools\wdk

.PARAMETER IsoPath
    Use an already downloaded GRMWDK_EN_7600_1.ISO instead of downloading.

.PARAMETER Force
    Unpack again even if tools\wdk\7600.16385.1 already exists.
#>
[CmdletBinding()]
param(
    [string]$ToolsDir = (Join-Path (Split-Path -Parent (Split-Path -Parent $PSScriptRoot)) 'tools\wdk'),
    [string]$IsoPath = '',
    [switch]$Force
)

# Push-Location changes the current directory, so make all paths absolute up
# front (also allows a relative -ToolsDir).
$ToolsDir = [System.IO.Path]::GetFullPath($ToolsDir)
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false

$IsoSize = 649877504
# MSI packages that make up the WDK 7.1.0 build environment needed for
# native-mode programs (build.exe, compilers, headers, SDK/DDK libs, tools).
$packages = @(
    'buildtools_x86fre', 'buildtools_x64fre',
    'headers',
    'libs_x86fre', 'libs_x64fre',
    'tools_x86fre', 'tools_x64fre',
    'drvtools_x86fre', 'drvtools_x64fre',
    'generaltools_x86fre', 'generaltools_x64fre',
    'oacr_x86fre'
)

$wdkDest = Join-Path $ToolsDir '7600.16385.1'
$officialWdk = 'C:\WinDDK\7600.16385.1'

if (-not $Force) {
    if (Test-Path (Join-Path $wdkDest 'bin\setenv.bat')) {
        Write-Host "WDK 7.1.0 is already unpacked at $wdkDest"
        exit 0
    }
    if (Test-Path (Join-Path $officialWdk 'bin\setenv.bat')) {
        Write-Host "WDK 7.1.0 is already installed at $officialWdk; nothing to do."
        exit 0
    }
}

$python = (Get-Command python -ErrorAction SilentlyContinue).Source
if (-not $python) {
    throw 'Python 3 was not found in PATH; it is needed to download the ISO and LessMSI.'
}
if (-not (Get-Command tar.exe -ErrorAction SilentlyContinue)) {
    throw 'tar.exe was not found; Windows 10 1803 or newer is required.'
}

New-Item -ItemType Directory -Force -Path $ToolsDir | Out-Null

# --- 1. ISO ---------------------------------------------------------------
$iso = Join-Path $ToolsDir 'GRMWDK_EN_7600_1.ISO'
if ($IsoPath) {
    if (-not (Test-Path $IsoPath)) { throw "ISO not found: $IsoPath" }
    $iso = (Resolve-Path $IsoPath).Path
}
$needDownload = $true
if (Test-Path $iso) {
    if ((Get-Item $iso).Length -eq $IsoSize) {
        $needDownload = $false
    } elseif ($IsoPath) {
        throw "unexpected size for $iso (want $IsoSize bytes)"
    }
}
if ($needDownload) {
    if ($IsoPath) { throw "ISO is incomplete: $iso" }
    Write-Host 'Downloading WDK 7.1.0 ISO (619.8 MB) ...'
    & $python (Join-Path $PSScriptRoot 'download-wdk.py') $ToolsDir
    if ($LASTEXITCODE -ne 0) { throw 'WDK ISO download failed.' }
}

# --- 2. LessMSI (extracts MSI payloads without the Windows Installer
#        service, which would require elevation) -------------------------
$lessDir = Join-Path $ToolsDir 'lessmsi'
$lessExe = Join-Path $lessDir 'lessmsi.exe'
if (-not (Test-Path $lessExe)) {
    Write-Host 'Downloading LessMSI ...'
    $lessZip = Join-Path $ToolsDir 'lessmsi.zip'
    $url = 'https://github.com/activescott/lessmsi/releases/download/v2.12.15/lessmsi-v2.12.15.zip'
    & $python -c "import urllib.request; urllib.request.urlretrieve('$url', r'$lessZip')"
    if ($LASTEXITCODE -ne 0) { throw 'LessMSI download failed.' }
    New-Item -ItemType Directory -Force -Path $lessDir | Out-Null
    Expand-Archive -Path $lessZip -DestinationPath $lessDir -Force
}
if (-not (Test-Path $lessExe)) { throw "LessMSI not found after extraction: $lessExe" }

# --- 3. Extract the MSI/CAB pairs from the ISO ----------------------------
$isoExtract = Join-Path $ToolsDir 'iso'
New-Item -ItemType Directory -Force -Path $isoExtract | Out-Null
$entries = @()
foreach ($p in $packages) {
    $entries += "WDK/$p.msi"
    $entries += "WDK/${p}_cab001.cab"
}
Write-Host 'Extracting WDK MSI packages from the ISO ...'
& tar.exe -xf $iso -C $isoExtract @entries
if ($LASTEXITCODE -ne 0) { throw 'tar.exe failed to extract MSI packages from the ISO.' }

# --- 4. Unpack each MSI and merge its WinDDK tree -------------------------
$msiWork = Join-Path $ToolsDir 'msi'
New-Item -ItemType Directory -Force -Path $msiWork | Out-Null
New-Item -ItemType Directory -Force -Path $wdkDest | Out-Null

foreach ($p in $packages) {
    Write-Host "Unpacking $p ..."
    $msi = Join-Path $isoExtract "WDK\$p.msi"
    Push-Location $msiWork
    try {
        & $lessExe x $msi | Out-Null
        $rc = $LASTEXITCODE
    } finally {
        Pop-Location
    }
    if ($rc -ne 0) { throw "LessMSI failed for $p (exit code $rc)." }

    # lessmsi extracts <msi-name>\SourceDir\WinDDK\<version>\...
    $verRoot = Join-Path $msiWork "$p\SourceDir\WinDDK"
    if (-not (Test-Path $verRoot)) { throw "unexpected LessMSI layout for $p" }
    $ver = Get-ChildItem -Path $verRoot -Directory | Select-Object -First 1
    if (-not $ver) { throw "no version directory in $verRoot" }

    robocopy $ver.FullName $wdkDest /E /NFL /NDL /NJH /NJS /NP | Out-Null
    if ($LASTEXITCODE -ge 8) { throw "robocopy failed while merging $p (exit code $LASTEXITCODE)." }
}

# --- 5. Sanity check -------------------------------------------------------
$required = @(
    'bin\setenv.bat',
    'bin\x86\x86\cl.exe',
    'bin\x86\amd64\cl.exe',
    'lib\win7\i386\ntdll.lib',
    'lib\win7\i386\nt.lib',
    'lib\win7\amd64\ntdll.lib',
    'lib\win7\amd64\nt.lib'
)
foreach ($f in $required) {
    if (-not (Test-Path (Join-Path $wdkDest $f))) {
        throw "WDK unpack is incomplete: missing $f"
    }
}

Write-Host ''
Write-Host "WDK 7.1.0 unpacked to: $wdkDest"
Write-Host 'Build with: scripts\wdk\build-native.cmd <project-dir> [x86|x64] [WIN7|WXP]'
exit 0
