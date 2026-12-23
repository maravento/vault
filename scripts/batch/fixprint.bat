@echo off
:: maravento.com

:: FixPrint
:: FILE: fixprint.bat
:: for win 10/11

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

setlocal

:check_os
for /f "tokens=3" %%i in ('reg query "HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion" /v CurrentMajorVersionNumber 2^>nul') do set MAJOR=%%i
if not defined MAJOR (
    echo OS Incompatible
    exit /b 1
)
if %MAJOR% LSS 10 (
   echo OS Incompatible
   exit /b 1
)
if NOT EXIST "%PROGRAMFILES(X86)%" (
   echo OS Incompatible
   exit /b 1
)

cls
echo.
echo FixPrint has started. Please wait...
echo.
echo Stopping the print spooler service...
net stop spooler >nul 2>&1

sc query spooler | find "STOPPED" >nul 2>&1
if errorlevel 1 (
    echo Spooler did not stop. Retrying...
    net stop spooler >nul 2>&1
    timeout /t 2 >nul
    sc query spooler | find "STOPPED" >nul 2>&1
    if errorlevel 1 (
        echo ERROR: Could not stop the print spooler service.
        echo Aborting to avoid deleting files in use.
        pause
        exit /b 1
    )
)

echo.
echo Deleting print jobs...
del /Q /F /S "%systemroot%\System32\Spool\Printers\*.*"

echo.
echo Setting spooler recovery options...
sc failure spooler reset= 240 actions= restart/60000/restart/60000/restart/60000 >nul 2>&1

echo.
echo Resetting spooler dependencies...
sc config spooler depend= RPCSS >nul 2>&1

echo.
echo Restoring service configuration...
sc config spooler start= auto >nul 2>&1
set "CONFIG_RC=%errorlevel%"

echo.
echo Starting the print spooler service...
net start spooler >nul 2>&1
sc query spooler | find "RUNNING" >nul 2>&1
if errorlevel 1 (
    echo ERROR: Could not start the print spooler service.
    pause
    exit /b 1
)
if not "%CONFIG_RC%"=="0" (
    echo ERROR: Could not set the print spooler to start automatically.
    pause
    exit /b 1
)

echo.
echo Print queue cleanup complete
echo.
pause
