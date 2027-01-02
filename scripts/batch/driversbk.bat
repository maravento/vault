@echo off
:: maravento.com

:: -------------------------------------------------------
:: Driver Backup and Restore
:: FILE: driversbk.bat
::
:: Drivers are saved to / restored from the folder below.
:: To use a different path, change the DEFAULT variable.
:: -------------------------------------------------------

setlocal enabledelayedexpansion

set "DEFAULT=%HOMEDRIVE%\DriversBackup"

:check_admin
powershell -NoProfile -Command "if (([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { exit 0 }; exit 1"
if %errorlevel% neq 0 (
    if "%~1"=="elevated" (
        echo ERROR: Administrator privileges not obtained -abort
        pause
        exit /b 1
    )
    set "self=%~f0"
    powershell -NoProfile -Command "Start-Process cmd.exe -Verb RunAs -ArgumentList ('/s /c {0}{0}{1}{0} elevated{0}' -f [char]34, $env:self)"
    if errorlevel 1 (
        echo ERROR: Elevation cancelled or failed -abort
        pause
        exit /b 1
    )
    exit /b
)

:check_os
for /f "tokens=4-5 delims=. " %%i in ('ver') do set VERSION=%%i.%%j
echo Windows Version Detected: %VERSION%
if NOT "%VERSION%" == "10.0" (
    echo OS Incompatible
    echo.
    pause
    exit /b 1
)
if NOT EXIST "%PROGRAMFILES(X86)%" (
    echo OS Incompatible
    echo.
    pause
    exit /b 1
)

:check_path
if not exist "%DEFAULT%" mkdir "%DEFAULT%"

:menu
echo.
echo ==== Driver Backup and Restore ====
echo Folder: %DEFAULT%
echo.
echo 1. Backup
echo 2. Restore
echo 3. Exit
set "choice="
set /p choice="Enter option (1-3) [3]: "
echo.
if not defined choice (
    for /f "delims=" %%I in ('powershell -NoProfile -Command "Get-Date -Format 'yyyy-MM-dd HH:mm:ss'"') do echo %%I INFO: no option selected, exit -skip
    set "choice=3"
)

if "%choice%"=="1" goto :backup
if "%choice%"=="2" goto :restore
if "%choice%"=="3" goto :end
echo.
echo Invalid option.
timeout /t 2 >nul
goto :menu

:: -------------------------------------------------------
:: BACKUP - Export installed drivers using DISM
:: -------------------------------------------------------
:backup
cls
echo.
echo Backing up drivers to: %DEFAULT%
echo.
dism /online /export-driver /destination:"%DEFAULT%"
echo.
if %errorlevel% neq 0 (
    echo WARNING: backup failed -alert
) else (
    echo Done.
)
echo.
pause
goto :menu

:: -------------------------------------------------------
:: RESTORE - Install drivers from folder using pnputil
:: -------------------------------------------------------
:restore
cls
echo.
echo Restoring drivers from: %DEFAULT%
echo.
set "found="
for /f "delims=" %%F in ('dir /s /b /a-d "%DEFAULT%\*.inf" 2^>nul') do set "found=1"
if not defined found (
    echo WARNING: no drivers found in %DEFAULT% -alert
    echo.
    pause
    goto :menu
)
pnputil /add-driver "%DEFAULT%\*.inf" /subdirs /install
echo.
echo Done. Drivers already installed in the system were skipped.
echo.
pause
goto :menu

:end
endlocal
exit