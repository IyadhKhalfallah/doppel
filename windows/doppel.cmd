@echo off
rem doppel for Windows: runs doppel.ps1 (next to this file) with Windows PowerShell.
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0doppel.ps1" %*
exit /b %ERRORLEVEL%
