@echo off
:: maravento.com

:: Force reset proxy and network interfaces
:: FILE: netreset.bat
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

:: It asks if you want to continue with the reset
echo.
echo NET RESET
echo.
set /p "choice=The network parameters will be reset. Do you wish to continue? [Y/N]: "

:: Check the user's response
if /i "%choice%"=="Y" (
    echo Procedure with the reset
) else (
    echo There is no selection. End of script
    exit /b
)

:: FixNet
echo.
set "keys=HKCU HKLM"
for %%k in (%keys%) do (
    echo Delete Keys...
    reg delete "%%k\Software\Microsoft\Windows\CurrentVersion\Internet Settings" /v ProxyServer /f 2>nul >nul
    reg delete "%%k\Software\Microsoft\Windows\CurrentVersion\Internet Settings" /v ProxyEnable /f 2>nul >nul
    reg delete "%%k\Software\Microsoft\Windows\CurrentVersion\Internet Settings" /v AutoConfigURL /f 2>nul >nul
    reg delete "%%k\Software\Microsoft\Windows\CurrentVersion\Internet Settings" /v MigrateProxy /f 2>nul >nul
    reg delete "%%k\Software\Microsoft\Windows\CurrentVersion\Internet Settings" /v AutoDetect /f 2>nul >nul
    reg delete "%%k\Software\Microsoft\Windows\CurrentVersion\Internet Settings" /v ProxyOverride /f 2>nul >nul
    reg delete "%%k\SYSTEM\ControlSet001\Services\iphlpsvc\Parameters\ProxyMgr" /va /f 2>nul >nul
    echo Add Proxy Key...
    reg add "HKCU\Software\Microsoft\Windows\CurrentVersion\Internet Settings" /v AutoDetect /t REG_DWORD /d 1 /f >nul
    reg add "HKCU\Software\Microsoft\Windows\CurrentVersion\Internet Settings" /v ProxyOverride /t REG_SZ /d "<local>" /f >nul
    reg add "HKCU\Software\Microsoft\Windows\CurrentVersion\Internet Settings" /v ProxyEnable /t REG_DWORD /d 0 /f >nul
    reg add "HKLM\Software\Policies\Microsoft\Windows\CurrentVersion\Internet Settings" /v ProxySettingsPerUser /t REG_DWORD /d 1 /f >nul
)

for /f "usebackq delims=" %%a in (`powershell -NoProfile -Command "Get-NetAdapter | Select-Object -ExpandProperty Name"`) do (
    set "interface=%%a"
    setlocal disabledelayedexpansion
    echo Configuring interface: %%a
    endlocal
    setlocal enabledelayedexpansion
    echo Reset IP...
    netsh interface ip set address name="!interface!" dhcp >nul
    echo Reset DNS...
    netsh interface ip set dnsservers name="!interface!" dhcp >nul
    echo Reset Proxy...
    netsh winhttp reset autoproxy >nul
    netsh winhttp import proxy source=ie >nul
    set http_proxy=
    set https_proxy=
    echo TCP Window Auto-Tuning Enable
    netsh int tcp set global autotuninglevel=normal >nul
    echo RSS Enable...
    netsh int tcp set global rss=enabled >nul
    echo Flush...
    ipconfig /flushdns >nul
    echo Reset winsock
    netsh winsock reset >nul
    echo Reset all...
    netsh int ip reset all 2>nul >nul
    echo GPU update
    gpupdate /force
    echo.
    endlocal
)

:: Restart
set "choice="
set /p "choice=Reboot is required. Do you wish to continue? [Y/N]: "

if /i "!choice!"=="Y" (
    echo Restart...
    shutdown /r /f /t 0
) else (
    echo Exit.
)
endlocal
