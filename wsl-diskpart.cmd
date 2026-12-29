@echo off
setlocal
rem Do not run executables from the current directory.
set "NoDefaultCurrentDirectoryInExePath=1"
"%SystemRoot%\System32\where.exe" $PATH:pwsh.exe >nul 2>&1
if %ERRORLEVEL% EQU 0 (
    pwsh.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0wsl-diskpart.ps1" %*
) else (
    "%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -File "%~dp0wsl-diskpart.ps1" %*
)
exit /b %ERRORLEVEL%
