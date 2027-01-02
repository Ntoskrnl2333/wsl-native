@echo off
rem ==========================================================================
rem Build native-starter with VS 2022 MSVC + WDK 7.1.0 headers/libs.
rem
rem Usage: build.cmd [-Architecture x86|x64|all]
rem                   [-TargetName <name>]
rem                   [-BuildDir <root build dir>]
rem ==========================================================================
setlocal
set "PS=pwsh"
where pwsh >nul 2>nul
if errorlevel 1 set "PS=powershell"
"%PS%" -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\build.ps1" %*
exit /b %errorlevel%
