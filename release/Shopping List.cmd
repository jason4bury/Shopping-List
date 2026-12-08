@echo off
rem Shopping List - double-click to start it.
rem Each time, this makes (or refreshes) the Shopping List shortcut in this folder and in the Start menu,
rem then starts Shopping List from it. After the first run you can use the shortcut, the Start menu or
rem a pinned taskbar button instead: they start Shopping List without a console window.
rem The execution-policy bypass applies to Shopping List's own run only; no Windows settings are changed.
rem If Shopping List doesn't open, run   "Shopping List.cmd" debug   to start it in this window and see any errors.
setlocal
set "PS=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
if /i "%~1"=="debug" (
    "%PS%" -NoProfile -ExecutionPolicy Bypass -STA -File "%~dp0Shopping-List.ps1"
    pause
    exit /b
)
"%PS%" -NoProfile -ExecutionPolicy Bypass -File "%~dp0New-ShoppingListShortcut.ps1" -Launch
if errorlevel 1 pause
