@echo off
setlocal
cd /d "%~dp0"

if "%~1"=="" (
    echo Usage: aggregate_runlogs.bat FOLDER_OF_LOGS [--out OUTDIR]
    echo.
    echo Example:
    echo   aggregate_runlogs.bat C:\Users\You\Downloads\asr-logs --out C:\Users\You\Desktop\asr-out
    echo.
    echo You can also drop a folder onto this file.
    exit /b 1
)

where py >nul 2>&1
if %ERRORLEVEL%==0 (
    py -3 "%~dp0aggregate_runlogs.py" %*
    exit /b %ERRORLEVEL%
)

where python >nul 2>&1
if %ERRORLEVEL%==0 (
    python "%~dp0aggregate_runlogs.py" %*
    exit /b %ERRORLEVEL%
)

echo Could not find Python 3.
echo Install it from https://www.python.org/downloads/ and tick "Add python.exe to PATH".
exit /b 1
