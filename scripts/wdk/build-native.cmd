@echo off
rem ==========================================================================
rem Build a WDK "sources"-style Windows Native Mode project.
rem
rem Usage: build-native.cmd <project-dir> [x86|x64] [WIN7|WXP]
rem
rem   <project-dir>  directory containing "sources", "makefile" and the C files
rem   x86|x64        target architecture (default: x86)
rem   WIN7|WXP       target OS environment (default: WIN7)
rem
rem The WDK root is taken from %WDK_ROOT% when set, otherwise from
rem C:\WinDDK\7600.16385.1, otherwise from <repo>\tools\wdk\7600.16385.1.
rem OACR analysis is disabled (no_oacr) so the build also works without
rem write access to HKCU\Software\Microsoft\OACR.
rem ==========================================================================
setlocal EnableExtensions

set "PROJECT=%~1"
if "%PROJECT%"=="" (
    echo usage: build-native.cmd ^<project-dir^> [x86^|x64] [WIN7^|WXP]
    exit /b 2
)

set "ARCH=%~2"
if "%ARCH%"=="" set "ARCH=x86"
set "TARGETOS=%~3"
if "%TARGETOS%"=="" set "TARGETOS=WIN7"

if not defined WDK_ROOT set "WDK_ROOT=C:\WinDDK\7600.16385.1"
if exist "%WDK_ROOT%\bin\setenv.bat" goto :wdk_found
for %%I in ("%~dp0..\..") do set "REPO_ROOT=%%~fI"
set "WDK_ROOT=%REPO_ROOT%\tools\wdk\7600.16385.1"
if exist "%WDK_ROOT%\bin\setenv.bat" goto :wdk_found
if not exist "%WDK_ROOT%\bin\setenv.bat" (
    echo ERROR: WDK 7.1.0 not found.
    echo   Set WDK_ROOT, install WDK 7.1.0 to C:\WinDDK\7600.16385.1,
    echo   or run scripts\wdk\setup-wdk.ps1 to unpack it under tools\wdk.
    exit /b 1
)
:wdk_found

rem setenv.bat keeps the quotes around its first argument, so the WDK path
rem has to be passed unquoted and therefore must not contain spaces.
set "WDK_ARG=%WDK_ROOT%"
if not "%WDK_ARG: =%"=="%WDK_ARG%" (
    echo ERROR: the WDK path contains spaces: "%WDK_ROOT%"
    echo setenv.bat cannot handle a WDK path with spaces; move the WDK to a
    echo space-free directory such as C:\WinDDK\7600.16385.1 and set WDK_ROOT.
    exit /b 1
)

for %%I in ("%PROJECT%") do set "PROJECT=%%~fI"
if not exist "%PROJECT%\sources" (
    echo ERROR: "%PROJECT%" does not contain a sources file.
    exit /b 1
)

call "%WDK_ROOT%\bin\setenv.bat" %WDK_ARG% fre %ARCH% %TARGETOS% no_oacr
if errorlevel 1 exit /b 1

cd /d "%PROJECT%" || exit /b 1

if defined WDK_BUILD_ARGS (
    build /g /w %WDK_BUILD_ARGS%
) else (
    build /g /w
)
exit /b %errorlevel%
