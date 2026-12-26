@echo off
setlocal
cd /d "%~dp0"
if not exist ".venv\Scripts\python.exe" (
  py -3.11 -m venv .venv || goto failed
)
".venv\Scripts\python.exe" -m pip install --only-binary=:all: -r processor\requirements.txt || goto failed
call flutter pub get || goto failed
call flutter build windows --release || goto failed
echo LidarScan is ready. Open Start LidarScan.cmd.
pause
exit /b 0
:failed
echo Setup stopped. Check Python 3.11, Flutter and flutter doctor.
pause
exit /b 1
