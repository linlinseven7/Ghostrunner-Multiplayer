@echo off
setlocal DisableDelayedExpansion
if not exist "%~dp0Run.ps1" (
    echo Extract the entire Ghostrunner Multiplayer v1.2.1 package to a folder first.
    pause
    exit /b 1
)
if "%~1"=="" set "GRC_LAUNCH_WINDOW=1"
set "PSModulePath=%SystemRoot%\System32\WindowsPowerShell\v1.0\Modules"
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoLogo -NoProfile -STA -ExecutionPolicy Bypass -File "%~dp0Run.ps1" -Role host %*
set "rc=%errorlevel%"
if not "%rc%"=="0" if "%~1"=="" pause
exit /b %rc%
