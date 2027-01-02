@echo off
:: maravento.com

:: Script to SMB Config
:: FILE: smbconf.bat
:: for win 10/11

:: Description:
:: Activate or Deactivate SMB1 protocol
:: SMB signing
:: Disables mandatory SMB signing and enables insecure guest access in the Windows SMB client

:: How To Run:
:: For Windows 10/11: Double click and accept privileges
:: In case it fail do the following:
:: 1. Open "Windows PowerShell" as "Administrator".
:: 2. Run the following command to allow script execution:
::		Set-ExecutionPolicy Unrestricted -Scope CurrentUser -Force
:: 3. Now run `smbconf.bat` with Double click and accept privileges
:: 4. Once the script has finished, restore the execution policy to a more secure setting by running:
:: 		Set-ExecutionPolicy Restricted -Scope CurrentUser -Force

setlocal enabledelayedexpansion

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

:: chcp 65001 >nul

echo.
echo ==== SMB Configuration Menu ====
echo 1. Activate SMB signing
echo 2. Restore Default SMB signing
echo 3. Disable SMB Signing and Enable Insecure Guest Access
echo 4. Activate SMB1
echo 5. Deactivate SMB1
echo 6. Exit
set "choice="
set /p choice="Enter the number (1, 2, 3, 4, 5 or 6) [6]: "
echo.
if not defined choice (
    for /f "delims=" %%I in ('powershell -NoProfile -Command "Get-Date -Format 'yyyy-MM-dd HH:mm:ss'"') do echo %%I INFO: no option selected, exit -skip
    set "choice=6"
)

REM Validate user input and perform the selected action

if "%choice%"=="1" goto :1
if "%choice%"=="2" goto :2
if "%choice%"=="3" goto :3
if "%choice%"=="4" goto :4
if "%choice%"=="5" goto :5
if "%choice%"=="6" goto end
goto :invalid

:1
REM Activate SMB signing
call :set_signing 1
if errorlevel 1 goto smbfail
echo SMB signing completed
echo Reboot to apply changes
goto end

:2
REM Without these values Windows applies its own default
call :delete_value LanmanWorkstation RequireSecuritySignature
if errorlevel 1 goto smbfail
call :delete_value LanmanServer RequireSecuritySignature
if errorlevel 1 goto smbfail
call :delete_value LanmanServer EnableSecuritySignature
if errorlevel 1 goto smbfail
echo SMB signing restored
echo Reboot to apply changes
goto end

:set_signing
reg add "HKLM\System\CurrentControlSet\services\LanmanWorkstation\Parameters" /v "RequireSecuritySignature" /t REG_DWORD /d %1 /f >nul 2>&1
if errorlevel 1 exit /b 1
reg add "HKLM\System\CurrentControlSet\services\LanmanServer\Parameters" /v "RequireSecuritySignature" /t REG_DWORD /d %1 /f >nul 2>&1
if errorlevel 1 exit /b 1
reg add "HKLM\System\CurrentControlSet\services\LanmanServer\Parameters" /v "EnableSecuritySignature" /t REG_DWORD /d %1 /f >nul 2>&1
if errorlevel 1 exit /b 1
exit /b 0

:delete_value
REM Fails only if the value still exists; one already absent is fine
reg delete "HKLM\System\CurrentControlSet\services\%1\Parameters" /v "%2" /f >nul 2>&1
reg query "HKLM\System\CurrentControlSet\services\%1\Parameters" /v "%2" >nul 2>&1
if errorlevel 1 exit /b 0
exit /b 1

:3
REM disables mandatory SMB signing and enables insecure guest access in the Windows SMB client
powershell -NoProfile -ExecutionPolicy Bypass -Command "Set-SmbClientConfiguration -RequireSecuritySignature $false -EnableInsecureGuestLogons $true -Confirm:$false -ErrorAction Stop"
if errorlevel 1 goto smbfail
echo Successful setup
echo Reboot to apply changes
goto end

:smbfail
echo ERROR: cannot apply all SMB changes -abort
goto end

:4
set "smb1_action=Enable"
goto RestartSMBService

:5
set "smb1_action=Disable"

:RestartSMBService
powershell -NoProfile -ExecutionPolicy Bypass -Command "%smb1_action%-WindowsOptionalFeature -Online -FeatureName SMB1Protocol -NoRestart -ErrorAction Stop" >nul
if errorlevel 1 (
    echo ERROR: cannot change SMB1 -abort
    goto end
)
REM Pause before restarting the "Server" service
timeout /t 5 >nul
REM LanmanServer
for /l %%i in (1,1,3) do (
    echo Attempt %%i
    net stop LanmanServer /y >nul 2>&1
    net start LanmanServer >nul 2>&1
    REM check service
    powershell -ExecutionPolicy Bypass -Command "if ((Get-Service -Name LanmanServer).Status -eq 'Running') { exit 0 } else { exit 1 }"
    if !errorlevel! equ 0 (
        echo LanmanServer service restarted successfully
        goto cleanup
    ) else (
        powershell -ExecutionPolicy Bypass -Command "Restart-Service -Name LanmanServer -Force" >nul 2>&1
        REM check restart
        powershell -ExecutionPolicy Bypass -Command "if ((Get-Service -Name LanmanServer).Status -eq 'Running') { exit 0 } else { exit 1 }"
        if !errorlevel! equ 0 (
            echo LanmanServer service restarted successfully
            goto cleanup
        )
    )
)
echo Failed to restart LanmanServer service. Please restart the service manually
:cleanup
echo SMB1 completed
echo Reboot to apply changes
goto end

:invalid
REM Invalid choice
echo Invalid choice. Exiting...
timeout /t 1 >nul
exit /b

:end
echo Press any key to exit.
pause >nul
exit /b
