@echo off
rem ==========================================================================
rem Wrapper for build-nativeshell.ps1 (VS 2022 or newer MSVC + WDK 7.1.0 headers/libs).
rem
rem Usage: build-nativeshell.cmd [-Architecture x86|x64|all]
rem                              [-ProjectDir <NativeShell dir>]
rem                              [-BuildDir <root build dir>]
rem ==========================================================================
setlocal
set "PS=pwsh"
where pwsh >nul 2>nul
if errorlevel 1 set "PS=powershell"
"%PS%" -NoProfile -ExecutionPolicy Bypass -File "%~dp0build-nativeshell.ps1" %*
exit /b %errorlevel%
