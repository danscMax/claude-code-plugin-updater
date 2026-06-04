@echo off
chcp 65001 >nul
title Claude Code - Plugin Updater
:: ===========================================================================
::  Thin launcher. All the progress UI, logging and error/recovery handling
::  live in update-plugins.ps1 (next to this file). Double-click to run.
:: ===========================================================================
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0update-plugins.ps1" %*
set "RC=%ERRORLEVEL%"
echo.
if "%RC%"=="0" (
    echo   [OK] Finished. Restart Claude Code or run /reload-plugins to apply.
) else (
    echo   [!!] Finished with errors ^(exit %RC%^) -- see the summary / log above.
)
echo.
pause
