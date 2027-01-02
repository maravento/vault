@echo off
:: maravento.com

:: Autorun Control
:: FILE: autorun.bat
:: For Windows 10/11

:: NOTE: In Windows 10/11, autorun.inf execution on removable/USB drives
:: is disabled by default at the system level, regardless of this registry value.
:: Disable enforces NoDriveTypeAutoRun=0xFF, in case a malware, app, or user
:: action has enabled Autorun. Enable removes only that 0xFF block, so Windows
:: applies its default; any other custom policy value is kept.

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

set "KEY=HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\Explorer"

:Menu
echo.
echo ==== AutoRun Control ====
echo 1. Enable AutoRun
echo 2. Disable AutoRun
echo 3. Exit
set "var="
set /p "var=Option [3]: "
echo.
if not defined var set "var=3"
if "%var%"=="1" goto :Enable
if "%var%"=="2" goto :Disable
if "%var%"=="3" goto :End
echo Invalid option -retry
pause
goto :Menu

:: Reads the current value; empty when the value does not exist
:ReadValue
set "VALUE="
for /f "tokens=3" %%V in ('reg query "%KEY%" /v NoDriveTypeAutoRun 2^>nul ^| find "NoDriveTypeAutoRun"') do set "VALUE=%%V"
exit /b 0

:Enable
call :ReadValue
if not defined VALUE (
    echo.
    echo AutoRun already uses the Windows default.
    goto :End
)
if /i not "%VALUE%"=="0xff" (
    echo.
    echo Custom policy found: NoDriveTypeAutoRun=%VALUE%. Kept unchanged.
    goto :End
)
reg delete "%KEY%" /v NoDriveTypeAutoRun /f >nul
if errorlevel 1 (
    echo.
    echo ERROR: cannot delete registry value -abort
    goto :End
)
echo.
echo AutoRun block removed. Windows default applies.
echo Restart your PC to apply the change.
goto :End

:Disable
call :ReadValue
if /i "%VALUE%"=="0xff" (
    echo.
    echo Autorun is already disabled.
    goto :End
)
reg add "%KEY%" /v NoDriveTypeAutoRun /t REG_DWORD /d 0xFF /f >nul
if errorlevel 1 (
    echo.
    echo ERROR: cannot write registry value -abort
    goto :End
)
echo.
echo Autorun disabled successfully.
echo Restart your PC to apply the change.
goto :End

:End
echo.
pause
exit /b
