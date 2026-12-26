@echo off
setlocal
cd /d "%~dp0"
if not exist ".venv\Scripts\python.exe" goto setup
if not exist "build\windows\x64\runner\Release\lidarscan.exe" goto setup
start "" "build\windows\x64\runner\Release\lidarscan.exe"
exit /b 0
:setup
echo Run Setup Windows.cmd first.
pause
exit /b 1
