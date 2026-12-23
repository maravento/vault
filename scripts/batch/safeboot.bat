@echo off
:: maravento.com

:: script to boot PC in mode: safe with network/safe minimal/normal
:: FILE: safeboot.bat
:: for win 10/11
:: Run with Administrator Privileges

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
set "bl_suspended="
REM safe with network/safe minimal/normal mode
echo.
echo ==== Safe Boot Menu ====
echo 1. Safe Boot Minimal
echo 2. Safe Boot with Network
echo 3. Normal Boot
echo 4. Exit
set "choice="
set /p choice="Enter the number (1, 2, 3 or 4) [4]: "
echo.
if not defined choice (
    for /f "delims=" %%I in ('powershell -NoProfile -Command "Get-Date -Format 'yyyy-MM-dd HH:mm:ss'"') do echo %%I INFO: no option selected, exit -skip
    set "choice=4"
)

REM Validate user input and perform the selected action
if "%choice%"=="1" (
    goto safe
) else if "%choice%"=="2" (
    goto safenet
) else if "%choice%"=="3" (
    goto normal
) else (
    goto exit
)

:safe
call :check_bitlocker
if errorlevel 1 goto blfail
bcdedit /set {default} safeboot minimal
if errorlevel 1 goto bcdfail
goto reboot

:safenet
call :check_bitlocker
if errorlevel 1 goto blfail
bcdedit /set {default} safeboot network
if errorlevel 1 goto bcdfail
goto reboot

:normal
powershell -NoProfile -Command "$o = bcdedit /enum '{default}'; if ($LASTEXITCODE) { exit 1 }; if ($o -match '^safeboot ') { exit 0 }; exit 10"
if "%errorlevel%"=="10" goto already
if not "%errorlevel%"=="0" goto bcdfail
call :check_bitlocker
if errorlevel 1 goto blfail
bcdedit /deletevalue {default} safeboot
if errorlevel 1 goto bcdfail
goto reboot

:check_bitlocker
call :bl_query
if "%bl_status%"=="Off" exit /b 0
if not "%bl_status%"=="On" (
    echo ERROR: Cannot read the BitLocker status of %systemdrive%, nothing changed -abort 1>&2
    exit /b 1
)
echo.
echo WARNING: BitLocker is ON for %systemdrive%.
echo Changing the boot entry can trigger BitLocker Recovery on next boot.
set "bl_confirm="
set /p bl_confirm="Suspend BitLocker protection for one reboot? (y/n) [cancel]: "
if /i "!bl_confirm!"=="n" exit /b 0
if /i not "!bl_confirm!"=="y" (
    echo Cancelled, nothing changed
    exit /b 1
)
manage-bde -protectors -disable %systemdrive% -RebootCount 1 >nul 2>&1
if "%errorlevel%"=="0" set "bl_suspended=1"
call :bl_query
if not "%bl_status%"=="Off" (
    echo ERROR: Cannot suspend BitLocker on %systemdrive%, boot entry not changed -abort 1>&2
    call :bl_restore
    exit /b 1
)
exit /b 0

:bl_restore
if not defined bl_suspended exit /b 0
manage-bde -protectors -enable %systemdrive% >nul 2>&1
if "%errorlevel%"=="0" exit /b 0
for /f "delims=" %%t in ('powershell -NoProfile -Command "Get-Date -Format 'yyyy-MM-dd HH:mm:ss'"') do set "ts=%%t"
echo !ts! WARNING: BitLocker is still suspended on %systemdrive% -alert 1>&2
exit /b 1

:bl_query
set "bl_status="
for /f "usebackq delims=" %%S in (`powershell -NoProfile -Command "(Get-BitLockerVolume -MountPoint $env:SystemDrive).ProtectionStatus" 2^>nul`) do set "bl_status=%%S"
if "%bl_status%"=="Off" exit /b 0
if "%bl_status%"=="On" exit /b 0

set "bl_status="
for /f "usebackq delims=" %%S in (`powershell -NoProfile -Command "$o = manage-bde -status $env:SystemDrive; if ($LASTEXITCODE -ne 0) { exit 1 }; if ($o -match '^\s*(Protection Status|Estado de protecci.n)\s*:\s*(Protection Off|Protecci.n desactivada)\s*$') { 'Off' } elseif ($o -match '^\s*(Protection Status|Estado de protecci.n)\s*:\s*(Protection On|Protecci.n activada)\s*$') { 'On' }"`) do set "bl_status=%%S"
exit /b 0

:reboot
shutdown -r -f -t 4
if errorlevel 1 (
    for /f "delims=" %%t in ('powershell -NoProfile -Command "Get-Date -Format 'yyyy-MM-dd HH:mm:ss'"') do set "ts=%%t"
    echo !ts! ERROR: boot entry changed but reboot failed, reboot manually -abort 1>&2
    pause
    exit /b 1
)
exit /b 0

:already
for /f "delims=" %%t in ('powershell -NoProfile -Command "Get-Date -Format 'yyyy-MM-dd HH:mm:ss'"') do set "ts=%%t"
echo !ts! INFO: normal boot already configured -skip
pause
exit /b 0

:bcdfail
call :bl_restore
for /f "delims=" %%t in ('powershell -NoProfile -Command "Get-Date -Format 'yyyy-MM-dd HH:mm:ss'"') do set "ts=%%t"
echo !ts! ERROR: bcdedit failed, reboot cancelled -abort 1>&2
pause
exit /b 1

:blfail
pause
exit /b 1

:exit
echo Done
exit /b
