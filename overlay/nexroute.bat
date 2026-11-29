@echo off
setlocal EnableExtensions DisableDelayedExpansion
chcp 65001 > nul
for %%I in ("%~dp0.") do set "NEXROUTE_ROOT=%%~fI"

rem The source overlay is not a runnable installation.
if not exist "%NEXROUTE_ROOT%\.service\version.txt" goto :incomplete_package
if not exist "%NEXROUTE_ROOT%\bin\winws.exe" goto :incomplete_package
cd /d "%NEXROUTE_ROOT%"
title NexRoute

if not exist "%NEXROUTE_ROOT%\service.bat" (
    echo [NexRoute] service.bat not found.
    echo [NexRoute] Download the complete package from GitHub Releases.
    pause
    endlocal & exit /b 1
)

rem nexroute-updater-entry.ps1 resolves GitHub API fallback metadata and delegates all verification to nexroute-updater.ps1.
if "%~1"=="" if exist "%NEXROUTE_ROOT%\.service\nexroute-updater-entry.ps1" if exist "%NEXROUTE_ROOT%\utils\check_updates.enabled" (
    powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%NEXROUTE_ROOT%\.service\nexroute-updater-entry.ps1" -Mode Auto -Root "%NEXROUTE_ROOT%" -NonInteractive -WarningAction SilentlyContinue
)

call "%NEXROUTE_ROOT%\service.bat" %*
set "NEXROUTE_EXIT_CODE=%ERRORLEVEL%"
endlocal & exit /b %NEXROUTE_EXIT_CODE%

:incomplete_package
echo [NexRoute] Incomplete installation or source overlay.
echo [NexRoute] Root: "%NEXROUTE_ROOT%"
echo [NexRoute] Missing .service\version.txt or bin\winws.exe.
echo [NexRoute] Extract the complete ZIP from https://github.com/Onmaynec/NexRoute/releases/latest
echo [NexRoute] Start nexroute.bat in the extracted folder, not in overlay.
if "%~1"=="" pause
endlocal & exit /b 2
