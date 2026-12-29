@echo off
rem Open Comms: runs installer\install.ps1 -Uninstall
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0installer\install.ps1" -Uninstall %*
pause
