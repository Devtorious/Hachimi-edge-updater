@echo off
rem Double-click to check for and install a Hachimi-Edge update.
rem Extra arguments are passed through, e.g.  Update-Hachimi.cmd -Reconfigure
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0HachimiUpdater.ps1" %*
