@echo off
setlocal EnableExtensions
title NextGen Local Lab Setup
color 0B
echo.
echo ==================================================
echo             NextGen DevSecOps AI
echo                Local Lab Setup
echo ==================================================
echo.
set "ROOT=%LOCALAPPDATA%\NextGen\LocalLabRunner"
set "SETUP=%ROOT%\NextGen-LocalLab-Setup.ps1"
if not exist "%ROOT%" mkdir "%ROOT%"
if errorlevel 1 goto :failed
echo [1/2] Downloading the verified Local Lab setup...
powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -Command "$ErrorActionPreference='Stop'; [Net.ServicePointManager]::SecurityProtocol=[Net.SecurityProtocolType]::Tls12; $u='https://nextgendevsecops.in/deploy/local-lab-windows-runner/NextGen-LocalLab-Setup.ps1'; $p=$env:LOCALAPPDATA+'\NextGen\LocalLabRunner\NextGen-LocalLab-Setup.ps1'; Invoke-WebRequest -Uri $u -OutFile $p -UseBasicParsing -TimeoutSec 300; if(!(Test-Path -LiteralPath $p) -or (Get-Item -LiteralPath $p).Length -lt 1000){throw 'Downloaded setup file is missing or incomplete.'}"
if errorlevel 1 goto :failed
echo.
echo [2/2] Starting Local Lab setup...
echo.
powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -NoExit -File "%SETUP%"
set "RC=%ERRORLEVEL%"
echo.
if not "%RC%"=="0" (
  echo Local Lab setup stopped with exit code %RC%.
  echo Share the error shown above with your administrator.
) else (
  echo Local Lab setup window has ended.
)
echo.
pause
exit /b %RC%
:failed
echo.
echo SETUP LAUNCH FAILED.
echo Check your internet connection and try again.
echo.
pause
exit /b 1
