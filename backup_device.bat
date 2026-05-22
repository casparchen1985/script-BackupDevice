@echo off
:: NOTE: If you see '[Console]::OutputEncoding' or similar messages BEFORE
:: this script's own output, they come from cmd.exe's HKCU AutoRun setting
:: (HKCU\Software\Microsoft\Command Processor\AutoRun), which fires before
:: any script content is parsed. We cannot suppress that text from inside .bat
:: -- but we can stop its tainted errorlevel from leaking out by using
:: 'exit %RC%' (not 'exit /b %RC%') at the end.
:: To bypass cmd entirely, invoke the .ps1 directly from PowerShell:
::   powershell -ExecutionPolicy Bypass -File backup_device.ps1 <args>
chcp 65001 >nul 2>&1
setlocal
set "SCRIPT_DIR=%~dp0"
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%SCRIPT_DIR%backup_device.ps1" %*
set "RC=%ERRORLEVEL%"
endlocal & exit %RC%
