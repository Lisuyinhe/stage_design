@echo off
setlocal
cd /d "%~dp0"

where flutter >nul 2>nul
if errorlevel 1 (
  echo [ERROR] flutter was not found in PATH.
  echo Install Flutter 3.50.0 and add its bin directory to PATH, then try again.
  pause
  exit /b 1
)

echo Starting stage_design on Windows...
call flutter run -d windows
if errorlevel 1 (
  echo.
  echo [ERROR] Failed to start the Windows app. See the log above.
  pause
  exit /b 1
)

endlocal
