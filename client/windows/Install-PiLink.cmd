@echo off
rem Double-click to install the PiLink stealth VPN client. Guide: docs\windows.md
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0install-pilink.ps1" %*
