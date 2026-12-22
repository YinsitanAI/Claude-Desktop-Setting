@echo off
setlocal
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -File "%~dp0ClaudeSetup.ps1" %*
set "code=%errorlevel%"
if not "%code%"=="0" if not "%code%"=="3010" pause
exit /b %code%
