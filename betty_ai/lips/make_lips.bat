@echo off
rem Open Comms: makes the lip movement from your own game. Runs make_lips.ps1, a text file you can read first.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0make_lips.ps1"
pause
