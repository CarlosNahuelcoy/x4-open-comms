@echo off
rem Open Comms: runs installer\install.ps1, a text file you can read first.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0installer\install.ps1" %*
pause
