<#
.SYNOPSIS
    Build NativeShell with the Visual Studio MSVC compiler (modern cl; VS 2022 or newer) and
    the WDK 7.1.0 headers/libraries.

.DESCRIPTION
    Automates the "new cl + WDK 7.1.0 headers/libs" route: NativeShell's sources
    are compiled with cl 14.x and linked with the WDK's nt.lib, ntdll.lib,
    ntdllp.lib and BufferOverflow.lib as a native-subsystem PE.

    The project's "sources" file is parsed for TARGETNAME and SOURCES. NativeShell
    sources are not modified. The generated EXE still cannot be started from
    Win32; see docs\windows-native-mode.md.

    Requirements:
      * Visual Studio 2022 or newer with the MSVC C++ build tools (vswhere
        picks the latest installation; verified with VS 2022 and VS 2026)
      * WDK 7.1.0 unpacked at %WDK_ROOT%, C:\WinDDK\7600.16385.1, or
        <repo>\tools\wdk\7600.16385.1

.PARAMETER Architecture
    x86, x64, or all (default: all).

.PARAMETER ProjectDir
    NativeShell source directory (contains "sources", "makefile", *.c and ndk\).
    Default: <repo>\reference\NativeShell

.PARAMETER BuildDir
    Root build directory; per-architecture output goes to <BuildDir>\<arch>.
    Default: <ProjectDir>\out-msvc

.EXAMPLE
    pwsh scripts\msvc\build-nativeshell.ps1
    pwsh scripts\msvc\build-nativeshell.ps1 -Architecture x64
#>
[CmdletBinding()]
param(
    [ValidateSet('x86', 'x64', 'all')]
    [string]$Architecture = 'all',

    [string]$ProjectDir = '',

    [string]$BuildDir = ''
)

$ErrorActionPreference = 'Stop'

function Join-Parts {
    param([string]$Base, [string]$Child)
    return (Join-Path $Base $Child)
}

$repoRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)

if (-not $ProjectDir) {
    $ProjectDir = Join-Parts (Join-Parts $repoRoot 'reference') 'NativeShell'
}
$ProjectDir = [IO.Path]::GetFullPath($ProjectDir)
$sourcesFile = Join-Parts $ProjectDir 'sources'
if (-not (Test-Path -LiteralPath $sourcesFile)) {
    throw "sources file not found: $sourcesFile (use -ProjectDir to point at a NativeShell checkout)"
}

# --- Parse TARGETNAME and SOURCES from the WDK "sources" file ---------------
$targetName = ''
$sourceFiles = New-Object 'System.Collections.Generic.List[string]'
$lines = @(Get-Content -LiteralPath $sourcesFile)
for ($i = 0; $i -lt $lines.Count; $i++) {
    $line = $lines[$i]
    if ($line -match '^\s*TARGETNAME\s*=\s*(\S+)') {
        $targetName = $Matches[1]
        continue
    }
    if ($line -match '^\s*SOURCES\s*=\s*(.*)$') {
        $chunk = $Matches[1]
        while ($true) {
            $trimmed = $chunk.TrimEnd()
            if ($trimmed.EndsWith('\')) {
                $chunk = $trimmed.Substring(0, $trimmed.Length - 1)
                $i++
                if ($i -ge $lines.Count) { break }
                $chunk = $chunk + ' ' + $lines[$i].Trim()
            } else {
                break
            }
        }
        foreach ($token in ($chunk -split '\s+')) {
            if ($token) { $sourceFiles.Add($token) }
        }
    }
}
if (-not $targetName) { throw "TARGETNAME not found in $sourcesFile" }
if ($sourceFiles.Count -eq 0) { throw "SOURCES not found in $sourcesFile" }

$sourcePaths = @()
foreach ($name in $sourceFiles) {
    if ($name.StartsWith('$(')) {
        throw "SOURCES entry '$name' uses a macro; this script only supports plain file names"
    }
    $full = Join-Parts $ProjectDir $name
    if (-not (Test-Path -LiteralPath $full)) { throw "source file not found: $full" }
    if ([IO.Path]::GetExtension($full).ToLowerInvariant() -ne '.c') {
        throw "unsupported source type (only .c is supported): $full"
    }
    $sourcePaths += $full
}

$stubFile = Join-Parts $PSScriptRoot 'stub-rangecheck.c'
if (-not (Test-Path -LiteralPath $stubFile)) {
    throw "stub file not found: $stubFile"
}

# --- Locate WDK 7.1.0 -------------------------------------------------------
$wdkCandidates = @()
if ($env:WDK_ROOT) { $wdkCandidates += $env:WDK_ROOT }
$wdkCandidates += 'C:\WinDDK\7600.16385.1'
$wdkCandidates += (Join-Parts (Join-Parts $repoRoot 'tools') 'wdk\7600.16385.1')
$wdkRoot = ''
foreach ($candidate in $wdkCandidates) {
    if (-not $candidate) { continue }
    $candidate = [IO.Path]::GetFullPath($candidate)
    if ((Test-Path -LiteralPath (Join-Parts $candidate 'inc\api\winnt.h')) -and
        (Test-Path -LiteralPath (Join-Parts $candidate 'inc\crt\stdio.h')) -and
        (Test-Path -LiteralPath (Join-Parts $candidate 'inc\ddk')) -and
        (Test-Path -LiteralPath (Join-Parts $candidate 'bin\setenv.bat'))) {
        $wdkRoot = $candidate
        break
    }
}
if (-not $wdkRoot) {
    throw "WDK 7.1.0 not found (tried WDK_ROOT, C:\WinDDK\7600.16385.1, $repoRoot\tools\wdk\7600.16385.1). Run scripts\wdk\setup-wdk.ps1 first."
}

# --- Locate Visual Studio ----------------------------------------------------
$pf86 = ${env:ProgramFiles(x86)}
if (-not $pf86) { $pf86 = 'C:\Program Files (x86)' }
$vswhere = Join-Parts (Join-Parts (Join-Parts $pf86 'Microsoft Visual Studio') 'Installer') 'vswhere.exe'
if (-not (Test-Path -LiteralPath $vswhere)) { throw "vswhere.exe not found: $vswhere" }

$vsInstall = & $vswhere -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath 2>$null
$vsInstall = @($vsInstall) | Where-Object { $_ } | Select-Object -First 1
if (-not $vsInstall) {
    throw 'No Visual Studio installation with the MSVC C++ tools was found by vswhere.'
}
$vsDevCmd = Join-Parts (Join-Parts $vsInstall 'Common7') 'Tools\VsDevCmd.bat'
if (-not (Test-Path -LiteralPath $vsDevCmd)) { throw "VsDevCmd.bat not found: $vsDevCmd" }

# --- Build -------------------------------------------------------------------
$archList = @()
if ($Architecture -eq 'all') { $archList = @('x86', 'x64') } else { $archList = @($Architecture) }
$ndkDir = Join-Parts $ProjectDir 'ndk'

foreach ($arch in $archList) {
    if ($arch -eq 'x64') {
        $vsArch = 'amd64'
        $wdkLibArch = 'amd64'
        $machine = 'X64'
        $entry = 'NtProcessStartup'
        $extraDefines = @('/D_WIN64', '/D_AMD64_', '/DAMD64')
    } else {
        $vsArch = 'x86'
        $wdkLibArch = 'i386'
        $machine = 'X86'
        $entry = 'NtProcessStartup@4'
        $extraDefines = @('/D_X86_=1', '/Di386=1')
    }

    $libDir = Join-Parts (Join-Parts (Join-Parts $wdkRoot 'lib') 'win7') $wdkLibArch
    $requiredLibs = @('nt.lib', 'ntdll.lib', 'ntdllp.lib', 'BufferOverflow.lib')
    foreach ($lib in $requiredLibs) {
        if (-not (Test-Path -LiteralPath (Join-Parts $libDir $lib))) {
            throw "missing WDK library: $(Join-Parts $libDir $lib)"
        }
    }

    if ($BuildDir) {
        $archBuildDir = Join-Parts ([IO.Path]::GetFullPath($BuildDir)) $arch
    } else {
        $archBuildDir = Join-Parts (Join-Parts $ProjectDir 'out-msvc') $arch
    }
    New-Item -ItemType Directory -Force -Path $archBuildDir | Out-Null
    # Recompile everything: drop stale object files from previous runs.
    Get-ChildItem -LiteralPath $archBuildDir -Filter '*.obj' -File -ErrorAction SilentlyContinue |
        Remove-Item -Force -ErrorAction SilentlyContinue

    $outputExe = Join-Parts $archBuildDir ($targetName + '.exe')
    $objNames = @()
    foreach ($src in $sourcePaths) {
        $objNames += ([IO.Path]::GetFileNameWithoutExtension($src) + '.obj')
    }
    $objNames += ([IO.Path]::GetFileNameWithoutExtension($stubFile) + '.obj')
    $dups = $objNames | Group-Object | Where-Object { $_.Count -gt 1 }
    if ($dups) {
        throw ("duplicate object names in SOURCES: " + (($dups | ForEach-Object { $_.Name }) -join ', '))
    }

    $clFlags = @(
        '/nologo', '/c', '/TC', '/GS', '/O2', '/W3', '/Zc:wchar_t-',
        '/DWIN32_NO_STATUS', '/DNTOS_MODE_USER'
    ) + $extraDefines + @(
        '/DCONDITION_HANDLING=1', '/DNT_UP=1', '/DNT_INST=0', '/DWIN32=100',
        '/D_NT1X_=100', '/DWINNT=1', '/D_WIN32_WINNT=0x0601', '/DWINVER=0x0601',
        '/D_WIN32_IE=0x0800', '/DWIN32_LEAN_AND_MEAN=1', '/DDEVL=1', '/DNDEBUG',
        '/D_DLL=1', '/DNTDDI_VERSION=0x06010000'
    )
    $includeDirs = @((Join-Parts $wdkRoot 'inc\ddk'))
    if (Test-Path -LiteralPath $ndkDir) { $includeDirs += $ndkDir }
    $includeDirs += (Join-Parts $wdkRoot 'inc\api')
    $includeDirs += (Join-Parts $wdkRoot 'inc\crt')

    $clArgs = @($clFlags)
    foreach ($inc in $includeDirs) { $clArgs += ('/I"' + $inc + '"') }
    foreach ($src in $sourcePaths) { $clArgs += ('"' + $src + '"') }
    $clArgs += ('"' + $stubFile + '"')

    $linkArgs = @('/nologo', '/SUBSYSTEM:NATIVE', '/NODEFAULTLIB', ('/MACHINE:' + $machine), ('/ENTRY:' + $entry))
    foreach ($obj in $objNames) { $linkArgs += ('"' + $obj + '"') }
    foreach ($lib in $requiredLibs) { $linkArgs += ('"' + (Join-Parts $libDir $lib) + '"') }
    $linkArgs += ('/OUT:"' + $outputExe + '"')

    $cmdFile = Join-Parts $archBuildDir ('build-msvc-' + $arch + '.cmd')
    $batch = @()
    $batch += '@echo off'
    $batch += 'setlocal'
    $batch += ('call "' + $vsDevCmd + '" -arch=' + $vsArch + ' -host_arch=amd64 >nul')
    $batch += 'if errorlevel 1 exit /b 1'
    $batch += 'set "INCLUDE="'
    $batch += 'set "LIB="'
    $batch += ('cd /d "' + $archBuildDir + '"')
    $batch += ('cl ' + ($clArgs -join ' '))
    $batch += 'if errorlevel 1 exit /b 1'
    $batch += ('link ' + ($linkArgs -join ' '))
    $batch += 'if errorlevel 1 exit /b 1'
    $batch += ('if not exist "' + $outputExe + '" exit /b 1')
    $batch += 'exit /b 0'
    [IO.File]::WriteAllText($cmdFile, (($batch -join "`r`n") + "`r`n"), [Text.Encoding]::ASCII)

    Write-Host ("-- Building NativeShell ({0}) with VS MSVC + WDK 7.1.0 headers/libs --" -f $arch)
    & cmd.exe /d /c $cmdFile
    if ($LASTEXITCODE -ne 0) {
        throw ("build failed for {0} (exit code {1}); command script: {2}" -f $arch, $LASTEXITCODE, $cmdFile)
    }
    if (-not (Test-Path -LiteralPath $outputExe)) { throw "expected output not found: $outputExe" }

    # Sanity check: PE subsystem (optional header + 0x44) must be 1 (Native).
    $bytes = [IO.File]::ReadAllBytes($outputExe)
    $peOffset = [BitConverter]::ToInt32($bytes, 0x3C)
    $subsystem = [BitConverter]::ToUInt16($bytes, $peOffset + 0x18 + 0x44)
    if ($subsystem -ne 1) {
        throw ("unexpected PE subsystem {0} in {1} (expected Native=1)" -f $subsystem, $outputExe)
    }

    Write-Host ("Built {0} ({1} bytes, subsystem=Native)" -f $outputExe, (Get-Item -LiteralPath $outputExe).Length)
    Write-Host ("Command script: {0}" -f $cmdFile)
}
