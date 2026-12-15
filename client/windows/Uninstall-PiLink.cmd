@echo off
rem Double-click to remove the PiLink client (the WireGuard app stays).
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0install-pilink.ps1" -Uninstall
