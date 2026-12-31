@echo off
rem ==========================================================================
rem Build this sample as a Windows Native Mode executable with the modern
rem MSVC toolchain (Visual Studio 2022 or newer + Windows 10/11 SDK), without the
rem WDK 7.1.0 build.exe system.
rem
rem Usage: build-modern.cmd [x86|x64]     (default: x64)
rem Output: build\modern-<arch>\native-smoke.exe
rem ==========================================================================
setlocal EnableExtensions

set "SRC=%~dp0"
set "ARCH=%~1"
if "%ARCH%"=="" set "ARCH=x64"

set "VSARCH=x86"
set "MACHINE=X86"
set "ENTRY=NtProcessStartup@4"
set "OUTARCH=x86"
if /i "%ARCH%"=="x64" (
    set "VSARCH=amd64"
    set "MACHINE=X64"
    set "ENTRY=NtProcessStartup"
    set "OUTARCH=x64"
)
if /i not "%ARCH%"=="x86" if /i not "%ARCH%"=="x64" (
    echo usage: build-modern.cmd [x86^|x64]
    exit /b 2
)

set "VSWHERE=%ProgramFiles(x86)%\Microsoft Visual Studio\Installer\vswhere.exe"
if not exist "%VSWHERE%" (
    echo ERROR: vswhere.exe not found; is Visual Studio installed?
    exit /b 1
)
set "VSINSTALL="
for /f "usebackq tokens=*" %%I in (`"%VSWHERE%" -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath`) do set "VSINSTALL=%%I"
if not defined VSINSTALL (
    echo ERROR: no Visual Studio installation with the MSVC C++ tools was found.
    exit /b 1
)

call "%VSINSTALL%\Common7\Tools\VsDevCmd.bat" -arch=%VSARCH% -host_arch=amd64 >nul
if errorlevel 1 exit /b 1

set "OUT=%SRC%build\modern-%OUTARCH%"
if not exist "%OUT%" mkdir "%OUT%"

cd /d "%OUT%" || exit /b 1

cl /nologo /c /GS- /O1 /W3 /WX /DNDEBUG "%SRC%main.c" "%SRC%crt-stubs.c"
if errorlevel 1 exit /b 1

rem x64 entry points are undecorated; x86 stdcall entry is NtProcessStartup@4.
link /nologo /SUBSYSTEM:NATIVE /NODEFAULTLIB /MACHINE:%MACHINE% /ENTRY:%ENTRY% main.obj crt-stubs.obj nt.lib ntdll.lib /OUT:native-smoke.exe
if errorlevel 1 exit /b 1

echo built %OUT%\native-smoke.exe
exit /b 0
