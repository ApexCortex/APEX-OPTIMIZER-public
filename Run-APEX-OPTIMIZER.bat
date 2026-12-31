@echo off
setlocal
set "HOST_PATH=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
if exist "%SystemRoot%\Sysnative\WindowsPowerShell\v1.0\powershell.exe" set "HOST_PATH=%SystemRoot%\Sysnative\WindowsPowerShell\v1.0\powershell.exe"
set "SCRIPT_PATH=%~dp0APEX-OPTIMIZER.ps1"
set "VALIDATE_FLAG="
if /I "%~1"=="--validate-only" set "VALIDATE_FLAG=-ValidateOnly"
if not exist "%SCRIPT_PATH%" (
    echo [ERROR] Script not found at "%SCRIPT_PATH%"
    if not defined VALIDATE_FLAG pause
    exit /b 1
)
echo [INFO] Launching: %SCRIPT_PATH%
"%HOST_PATH%" -NoLogo -NoProfile -STA -File "%SCRIPT_PATH%" %VALIDATE_FLAG%
set "RESULT=%ERRORLEVEL%"
if not "%RESULT%"=="0" (
    echo.
    echo [ERROR] Application could not run. Check organization script restrictions and the application log. Exit code %RESULT%.
    if not defined VALIDATE_FLAG pause
)
endlocal & exit /b %RESULT%
