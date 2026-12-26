@echo off
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0start.ps1" -Action Install -Trial
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0start.ps1" -Action Verify -Trial
pause
