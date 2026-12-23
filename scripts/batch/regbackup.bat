@echo off
:: maravento.com

:: Script to Regedit Backup
:: FILE: regbackup.bat
:: for win 10/11

REM Checking privileges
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

setlocal enabledelayedexpansion

REM services
echo.
echo ==== Regedit Backup Menu ====
echo 1. Backup
echo 2. Exit
set "choice="
set /p choice="Enter the number (1 or 2) [2]: "
echo.
if not defined choice (
    for /f "delims=" %%I in ('powershell -NoProfile -Command "Get-Date -Format 'yyyy-MM-dd HH:mm:ss'"') do echo %%I INFO: no option selected, exit -skip
    set "choice=2"
)

REM Validate user input and perform the selected action
if "%choice%"=="1" (
    goto backup
) else if "%choice%"=="2" (
    goto end
) else (
    goto invalid
)

:backup
set "DEST=%HOMEDRIVE%\RegBackup"

if not exist "%DEST%" (
    mkdir "%DEST%"
    echo.
    echo Creating directory %DEST%...
) else (
    echo.
    echo Using existing directory %DEST%...
)

call :secure_folder
if errorlevel 1 (
    echo ERROR: Could not secure "%DEST%". Nothing was exported.
    pause
    exit /b 1
)

for /f "usebackq" %%a in (`powershell -NoProfile -Command "Get-Date -Format yyyyMMdd"`) do set yyyymmdd=%%a
set filebk=RegBk_%yyyymmdd%.reg

echo.
echo Exporting Windows Registry to %DEST%\%filebk%
start /wait %windir%\regedit.exe /e "%DEST%\%filebk%"

if exist "%DEST%\*" (
    attrib /d /s -r -h -s "%DEST%\*"
)
goto end

REM Leaves access to the folder and its contents only to Administrators and SYSTEM
:secure_folder
set "attributes="
for %%D in ("%DEST%") do set "attributes=%%~aD"
if /i not "!attributes:~0,1!"=="d" exit /b 1
REM Links and junctions are rejected: they lead to another folder
if not "!attributes:l=!"=="!attributes!" exit /b 1
icacls "%DEST%" /setowner "*S-1-5-32-544" >nul
if errorlevel 1 exit /b 1
icacls "%DEST%" /reset >nul
if errorlevel 1 exit /b 1
icacls "%DEST%" /inheritance:r /grant:r "*S-1-5-32-544:(OI)(CI)F" "*S-1-5-18:(OI)(CI)F" >nul
if errorlevel 1 exit /b 1
dir /s /b /al "%DEST%" >nul 2>&1
if not errorlevel 1 exit /b 1
REM Earlier backups lose their own permissions and inherit those of the folder
set "content="
for /f "delims=" %%F in ('dir /b /a "%DEST%" 2^>nul') do set "content=1"
if not defined content exit /b 0
icacls "%DEST%\*" /setowner "*S-1-5-32-544" /t >nul
if errorlevel 1 exit /b 1
icacls "%DEST%\*" /reset /t >nul
if errorlevel 1 exit /b 1
exit /b 0

:invalid
echo Invalid option
goto end

:end
echo Done
pause
exit /b
