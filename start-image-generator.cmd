@echo off
setlocal
chcp 65001 >nul
cd /d "%~dp0"
title DuckCU Image Generator

powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0duckcu-image-launcher.ps1"
if errorlevel 1 (
  echo.
  echo Launcher failed. Press any key to close.
  pause >nul
)
