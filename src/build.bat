@echo off
rem Builds llm_bridge.dll with Visual Studio or the free Build Tools ("Desktop development with C++").
cd /d "%~dp0"
set "VSWHERE=%ProgramFiles(x86)%\Microsoft Visual Studio\Installer\vswhere.exe"
for /f "usebackq delims=" %%i in (`"%VSWHERE%" -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath`) do set "VS=%%i"
if not defined VS echo Visual Studio Build Tools not found & exit /b 1
call "%VS%\VC\Auxiliary\Build\vcvars64.bat" >nul
lib /nologo /def:lua51_64.def /machine:x64 /out:lua51_64.lib || exit /b 1
cl /nologo /O2 /LD /W3 llm_bridge.c lua51_64.lib winhttp.lib user32.lib winmm.lib shell32.lib /Fe:llm_bridge.dll /link /NOLOGO || exit /b 1
