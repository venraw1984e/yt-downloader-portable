@echo off
chcp 65001 >nul
setlocal
set "APP_DIR=%~dp0"
set "PS_SCRIPT=%APP_DIR%yt_downloader_win.ps1"

if not exist "%PS_SCRIPT%" (
    echo File yt_downloader_win.ps1 tidak ditemukan di "%APP_DIR%".
    pause
    exit /b 1
)

powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File "%PS_SCRIPT%"
if errorlevel 1 (
    echo.
    echo Gagal membuka jendela GUI. Pastikan PowerShell tersedia di Windows ini.
    pause
)
