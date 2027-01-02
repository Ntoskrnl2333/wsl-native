<#
.SYNOPSIS
    Build the native-starter Windows Native Mode program.

.DESCRIPTION
    Compiles all top-level src\*.c files with the Visual Studio 2022 MSVC
    compiler (cl 14.x) and links them with the WDK 7.1.0 headers/libraries as a
    native-subsystem executable.

    Requirements:
      * Visual Studio 2022 or newer with the MSVC C++ build tools (vswhere
        picks the latest installation)
      * WDK 7.1.0 unpacked at %WDK_ROOT%, C:\WinDDK\7600.16385.1, or
        <project>\tools\wdk\7600.16385.1

    The resulting EXE cannot be started from Win32.  It is meant to be run by
    smss.exe from the BootExecute value during boot; use a virtual machine.

.PARAMETER Architecture
    x86, x64, or all (default: all).

.PARAMETER TargetName
    Base name of the output executable.  Default: the project folder name
    (for this folder: native-starter).

.PARAMETER BuildDir
    Root build directory.  Per-architecture output goes to <BuildDir>\<arch>\.
    Default: <project>\build

.PARAMETER VsInstallPath
    Visual Studio installation directory to use.  Default: the newest
    installation found by vswhere.

.EXAMPLE
    pwsh scripts\build.ps1
    pwsh scripts\build.ps1 -Architecture x64
#>
[CmdletBinding()]
param(
    [ValidateSet('x86', 'x64', 'all')]
    [string]$Architecture = 'all',

    [string]$TargetName = '',

    [string]$BuildDir = '',

    [string]$VsInstallPath = ''
)

$ErrorActionPreference = 'Stop'

function Join-Parts {
    param([string]$Base, [string]$Child)
    return (Join-Path $Base $Child)
}

$projectRoot = Split-Path -Parent $PSScriptRoot
if (-not $TargetName) {
    $TargetName = Split-Path -Leaf $projectRoot
}

# --- Sources ----------------------------------------------------------------
$srcDir = Join-Parts $projectRoot 'src'
if (-not (Test-Path -LiteralPath $srcDir)) {
    throw "source directory not found: $srcDir"
}

$sourcePaths = @(
    Get-ChildItem -LiteralPath $srcDir -Filter '*.c' -File |
        Sort-Object Name |
        ForEach-Object { $_.FullName }
)
if ($sourcePaths.Count -eq 0) {
    throw "no .c files found in $srcDir"
}

$stubFile = Join-Parts $PSScriptRoot 'stub-rangecheck.c'
if (-not (Test-Path -LiteralPath $stubFile)) {
    throw "stub file not found: $stubFile"
}

# --- Locate WDK 7.1.0 -------------------------------------------------------
$wdkCandidates = @()
if ($env:WDK_ROOT) { $wdkCandidates += $env:WDK_ROOT }
$wdkCandidates += 'C:\WinDDK\7600.16385.1'
$wdkCandidates += (Join-Parts (Join-Parts $projectRoot 'tools') 'wdk\7600.16385.1')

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
    throw "WDK 7.1.0 not found (tried WDK_ROOT, C:\WinDDK\7600.16385.1, $projectRoot\tools\wdk\7600.16385.1)."
}

# --- Locate Visual Studio ---------------------------------------------------
$vsInstall = ''
if ($VsInstallPath) {
    $vsInstall = [IO.Path]::GetFullPath($VsInstallPath)
} else {
    $pf86 = ${env:ProgramFiles(x86)}
    if (-not $pf86) { $pf86 = 'C:\Program Files (x86)' }
    $vswhere = Join-Parts (Join-Parts (Join-Parts $pf86 'Microsoft Visual Studio') 'Installer') 'vswhere.exe'
    if (-not (Test-Path -LiteralPath $vswhere)) {
        throw "vswhere.exe not found: $vswhere"
    }

    $vsInstall = & $vswhere -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath 2>$null
    $vsInstall = @($vsInstall) | Where-Object { $_ } | Select-Object -First 1
    if (-not $vsInstall) {
        throw 'No Visual Studio installation with the MSVC C++ tools was found by vswhere.'
    }
}

$vsDevCmd = Join-Parts (Join-Parts $vsInstall 'Common7') 'Tools\VsDevCmd.bat'
if (-not (Test-Path -LiteralPath $vsDevCmd)) {
    throw "VsDevCmd.bat not found: $vsDevCmd"
}

# --- Build -------------------------------------------------------------------
if ($BuildDir) {
    $buildRoot = [IO.Path]::GetFullPath($BuildDir)
} else {
    $buildRoot = Join-Parts $projectRoot 'build'
}

$archList = @()
if ($Architecture -eq 'all') {
    $archList = @('x86', 'x64')
} else {
    $archList = @($Architecture)
}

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

    $archBuildDir = Join-Parts $buildRoot $arch
    New-Item -ItemType Directory -Force -Path $archBuildDir | Out-Null

    # Full rebuild: remove stale object files so only current sources are linked.
    Get-ChildItem -LiteralPath $archBuildDir -Filter '*.obj' -File -ErrorAction SilentlyContinue |
        Remove-Item -Force -ErrorAction SilentlyContinue

    $outputExe = Join-Parts $archBuildDir ($TargetName + '.exe')
    $outputPdb = Join-Parts $archBuildDir ($TargetName + '.pdb')
    $importsTxt = Join-Parts $archBuildDir 'imports.txt'

    $objNames = @()
    foreach ($src in $sourcePaths) {
        $objNames += ([IO.Path]::GetFileNameWithoutExtension($src) + '.obj')
    }
    $objNames += ([IO.Path]::GetFileNameWithoutExtension($stubFile) + '.obj')
    $dups = $objNames | Group-Object | Where-Object { $_.Count -gt 1 }
    if ($dups) {
        throw ("duplicate object names: " + (($dups | ForEach-Object { $_.Name }) -join ', '))
    }

    $clFlags = @(
        '/nologo', '/c', '/TC', '/GS', '/O2', '/W3', '/Zi', '/Zc:wchar_t-',
        '/D_WIN32_WINNT=0x0601', '/DWINVER=0x0601', '/DNTDDI_VERSION=0x06010000',
        '/D_WIN32_IE=0x0800', '/DWIN32_LEAN_AND_MEAN=1', '/D_DLL=1', '/DNDEBUG'
    ) + $extraDefines

    $includeDirs = @(
        (Join-Parts $projectRoot 'include'),
        (Join-Parts $projectRoot 'src'),
        (Join-Parts $wdkRoot 'inc\ddk'),
        (Join-Parts $wdkRoot 'inc\api'),
        (Join-Parts $wdkRoot 'inc\crt')
    )

    $clArgs = @($clFlags)
    foreach ($inc in $includeDirs) { $clArgs += ('/I"' + $inc + '"') }
    foreach ($src in $sourcePaths) { $clArgs += ('"' + $src + '"') }
    $clArgs += ('"' + $stubFile + '"')

    $linkArgs = @(
        '/nologo', '/SUBSYSTEM:NATIVE', '/NODEFAULTLIB',
        ('/MACHINE:' + $machine), ('/ENTRY:' + $entry),
        '/DEBUG', ('/PDB:"' + $outputPdb + '"')
    )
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
    $batch += ('dumpbin /nologo /imports "' + $outputExe + '" > "' + $importsTxt + '"')
    $batch += 'if errorlevel 1 exit /b 1'
    $batch += 'exit /b 0'
    [IO.File]::WriteAllText($cmdFile, (($batch -join "`r`n") + "`r`n"), [Text.Encoding]::ASCII)

    Write-Host ("-- Building {0} ({1}) with VS MSVC + WDK 7.1.0 headers/libs --" -f $TargetName, $arch)
    & cmd.exe /d /c $cmdFile
    if ($LASTEXITCODE -ne 0) {
        throw ("build failed for {0} (exit code {1}); command script: {2}" -f $arch, $LASTEXITCODE, $cmdFile)
    }
    if (-not (Test-Path -LiteralPath $outputExe)) {
        throw "expected output not found: $outputExe"
    }

    # Subsystem must be 1 (IMAGE_SUBSYSTEM_NATIVE): optional header offset 0x44.
    $bytes = [IO.File]::ReadAllBytes($outputExe)
    $peOffset = [BitConverter]::ToInt32($bytes, 0x3C)
    $subsystem = [BitConverter]::ToUInt16($bytes, $peOffset + 0x18 + 0x44)
    if ($subsystem -ne 1) {
        throw ("unexpected PE subsystem {0} in {1} (expected Native=1)" -f $subsystem, $outputExe)
    }

    # The only imported DLL must be ntdll.dll (no kernel32 etc.).
    $importDlls = @()
    if (Test-Path -LiteralPath $importsTxt) {
        foreach ($line in (Get-Content -LiteralPath $importsTxt)) {
            if ($line -match '^\s+([^\s]+\.dll)\s*$') {
                $importDlls += $Matches[1].ToLowerInvariant()
            }
        }
    }
    $importDlls = @($importDlls | Sort-Object -Unique)
    if ($importDlls.Count -ne 1 -or $importDlls[0] -ne 'ntdll.dll') {
        throw ("unexpected import DLLs in {0}: {1} (expected only ntdll.dll)" -f $outputExe, ($importDlls -join ', '))
    }

    Write-Host ("Built {0} ({1} bytes, subsystem=Native, imports=ntdll.dll)" -f $outputExe, (Get-Item -LiteralPath $outputExe).Length)
    if (Test-Path -LiteralPath $outputPdb) {
        Write-Host ("Symbols: {0}" -f $outputPdb)
    }
    Write-Host ("Command script: {0}" -f $cmdFile)
}
