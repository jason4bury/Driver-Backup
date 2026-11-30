@echo off
rem Driver Backup - double-click to start it.
rem Each time, this makes (or refreshes) the Driver Backup shortcut in this folder and in the Start menu,
rem then starts Driver Backup from it. After the first run you can use the shortcut, the Start menu or
rem a pinned taskbar button instead: they start Driver Backup without a console window.
rem The execution-policy bypass applies to Driver Backup's own run only; no Windows settings are changed.
rem If Driver Backup doesn't open, run   "Driver Backup.cmd" debug   to start it in this window and see any errors.
setlocal
set "PS=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
if /i "%~1"=="debug" (
    "%PS%" -NoProfile -ExecutionPolicy Bypass -STA -File "%~dp0Driver-Backup.ps1"
    pause
    exit /b
)
"%PS%" -NoProfile -ExecutionPolicy Bypass -File "%~dp0New-DriverBackupShortcut.ps1" -Launch
if errorlevel 1 pause
