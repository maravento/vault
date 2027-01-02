@echo off
:: maravento.com

:: Thunderbird Email Profiles Backup
:: FILE: mtpbackup.bat
:: for win 10/11

setlocal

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

:: Source folder path
set "source_folder=%APPDATA%\Thunderbird\Profiles"

:: Enter the USB drive letter
echo.
echo Thunderbird Email Profiles Backup
echo.
set /p usb_letter=Enter the USB letter (example E):

:: One folder per computer and user: /MIR deletes what is not in the source
set "backup_folder=%usb_letter%:\Thunderbird_%COMPUTERNAME%_%USERNAME%"

echo Log File: %usb_letter%:\profiles_bk.txt

:: Check if USB drive is available
if exist "%usb_letter%:\" (
    echo USB drive is available at %usb_letter%:\

    REM Create the backup folder on the USB drive if it does not exist
    if not exist "%backup_folder%" (
        echo Creating backup folder on USB drive...
        mkdir "%backup_folder%"
        echo Backup folder created on USB drive
    ) else (
        echo Backup folder already exists on the USB drive
    )

    echo Running the backup...

    REM Copy Profiles folder to USB drive
    robocopy "%source_folder%" "%backup_folder%" /E /COPY:DAT /MIR /IS /IT /TEE /ETA /R:10 /W:5 /ZB /V /LOG:"%usb_letter%:\profiles_bk.txt"

    REM Check for errors during copying
    if errorlevel 8 (
        echo ERROR: cannot copy folder to USB drive -abort
    ) else (
        echo Folder successfully copied to "%backup_folder%"
        echo Check the profiles_bk.txt file on %usb_letter%:\
    )
) else (
    echo USB drive is not available in %usb_letter%:\
)

:end
endlocal
pause
exit /b 0
