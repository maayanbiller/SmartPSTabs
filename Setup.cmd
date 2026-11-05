@echo off
setlocal
title SmartPSTabs Automated Setup
color 0b

echo ======================================================================
echo    SmartPSTabs - Windows Terminal Cloud AI Tab Manager Setup
echo ======================================================================
echo.

powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Setup.ps1" %*

echo.
echo ======================================================================
echo Setup execution finished.
pause
