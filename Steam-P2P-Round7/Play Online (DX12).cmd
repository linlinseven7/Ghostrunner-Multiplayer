@echo off
setlocal DisableDelayedExpansion
if not exist "%~dp0Run.ps1" (
    echo Extract the entire Ghostrunner Multiplayer v1.2-UGC.1 package to a folder first.
    pause
    exit /b 1
)
set "GRC_LAUNCH_WINDOW="
if "%~1"=="" set "GRC_LAUNCH_WINDOW=1"
if "%~2"=="" if exist "%~1\." set "GRC_LAUNCH_WINDOW=1"
set "PSModulePath=%SystemRoot%\System32\WindowsPowerShell\v1.0\Modules"
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoLogo -NoProfile -STA -ExecutionPolicy Bypass -File "%~dp0Run.ps1" -Role lobby -DX12 %*
set "rc=%errorlevel%"
if not "%rc%"=="0" if defined GRC_LAUNCH_WINDOW pause
exit /b %rc%
