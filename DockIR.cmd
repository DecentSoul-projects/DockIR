@echo off
rem Opens the DockIR setup window.
start "" powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "%~dp0DockIR.ps1"
