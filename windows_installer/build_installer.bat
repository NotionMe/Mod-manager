@echo off
REM Builds the Windows installer. Run it from the root of the repository.

echo ========================================
echo  Zenith - Windows installer
echo ========================================
echo.

cd mod_manager_flutter

echo [1/3] Building the app...
call flutter build windows --release
if %ERRORLEVEL% NEQ 0 (
    echo The build failed.
    pause
    exit /b %ERRORLEVEL%
)

echo.
echo [2/3] Looking for Inno Setup...

set INNO_SETUP_PATH=C:\Program Files (x86)\Inno Setup 6\ISCC.exe
if not exist "%INNO_SETUP_PATH%" (
    echo.
    echo Inno Setup 6 was not found. Install it from:
    echo https://jrsoftware.org/isdl.php
    echo.
    pause
    exit /b 1
)

echo Found: %INNO_SETUP_PATH%

cd ..

echo.
echo [3/3] Making the installer...
"%INNO_SETUP_PATH%" "windows_installer\setup.iss"
if %ERRORLEVEL% NEQ 0 (
    echo Making the installer failed.
    pause
    exit /b %ERRORLEVEL%
)

echo.
echo ========================================
echo  Done. The installer is in windows_installer\output\
echo ========================================
echo.

pause
