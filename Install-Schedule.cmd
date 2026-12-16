@echo off
rem Double-click to make Windows run the updater at logon and every hour.
rem Use  Install-Schedule.cmd -Remove  to take the schedule away again.
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Install-Schedule.ps1" %*
pause
