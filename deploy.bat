@echo off
setlocal
cd /d "%~dp0"

powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\deploy.ps1" %*
set "DEPLOY_EXIT_CODE=%ERRORLEVEL%"

rem Keep a double-clicked window open so errors remain visible.
if "%~1"=="" pause
exit /b %DEPLOY_EXIT_CODE%
