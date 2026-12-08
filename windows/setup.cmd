@echo off
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0setup.ps1" -Auto
echo.
echo Setup finished. You can close this window.
pause
