@echo off
chcp 65001 >nul
if not exist "%~dp0duckcu-image.config.txt" (
  powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0init-config.ps1"
)
notepad.exe "%~dp0duckcu-image.config.txt"
