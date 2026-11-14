@echo off
cd /d "%~dp0"
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0CodexMenuMeter_WIN\update.ps1" %*
set "updateExit=%errorlevel%"
if not "%updateExit%"=="0" echo Update failed. See the error above.
pause
exit /b %updateExit%
