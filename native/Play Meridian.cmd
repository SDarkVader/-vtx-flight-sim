@echo off
setlocal
cd /d "%~dp0" || exit /b 1
set "VTX_NATIVE_BUNDLE_ROOT=%~dp0"
set "VTX_NATIVE_DATA_ROOT=%~dp0..\Player Data\sessions"
set "VTX_DATA_ROOT="
set "VTX_RECORDING_PROFILE=compact"
if /i "%~1"=="engineering" (
  set "VTX_RECORDING_PROFILE=engineering"
  set "VTX_NATIVE_DATA_ROOT=%~dp0..\Engineering Data\sessions"
)
if /i "%~1"=="--verify" (
  set "VTX_NATIVE_DATA_ROOT=%TEMP%\meridian-verify\sessions"
  "VTX Native Flight.exe" --headless -- --scenario=meridian --control-smoke "--receipt=%TEMP%\meridian-control-smoke.json"
  exit /b
)
if not "%~1"=="" if /i not "%~1"=="engineering" exit /b 2
start "" "%~dp0VTX Native Flight.exe" -- --scenario=meridian
