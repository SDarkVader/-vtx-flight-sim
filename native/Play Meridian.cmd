@echo off
setlocal EnableExtensions DisableDelayedExpansion
cd /d "%~dp0" || exit /b 1
if exist "%~dp0.updating" (
  echo Interrupted update or maintenance in progress. Run Update Meridian.cmd recover.
  exit /b 1
)
if not exist "%~dp0VTX Native Flight.exe" exit /b 1
if not exist "%~dp0game\launch_backend.py" exit /b 1
if not exist "%~dp0runtime\pythonw.exe" if not exist "%~dp0runtime\python.exe" exit /b 1
if not "%~2"=="" exit /b 2
rem The exporter stamps the revision. A portable folder owns its siblings.
set "MERIDIAN_BUILD=portable"
set "MERIDIAN_HOME=%~dp0.."
if /i "%~dp0"=="%LOCALAPPDATA%\VTX\Applications\Meridian-%MERIDIAN_BUILD%\" (
  if not defined LOCALAPPDATA exit /b 1
  set "MERIDIAN_HOME=%LOCALAPPDATA%\VTX\Meridian\%MERIDIAN_BUILD%"
) else if exist "%~dp0Uninstall.exe" (
  rem A moved installation must never fall back to a shared parent.
  exit /b 1
)
set "VTX_NATIVE_BUNDLE_ROOT=%~dp0"
set "VTX_NATIVE_DATA_ROOT=%MERIDIAN_HOME%\Player Data\sessions"
set "VTX_DATA_ROOT="
set "VTX_PLAYER_SAVE="
set "VTX_RECORDING_PROFILE=compact"
if /i "%~1"=="engineering" (
  set "VTX_RECORDING_PROFILE=engineering"
  set "VTX_NATIVE_DATA_ROOT=%MERIDIAN_HOME%\Engineering Data\sessions"
)
if /i "%~1"=="--verify" (
  if not defined TEMP exit /b 1
  set "APPDATA=%TEMP%\meridian-verify\%MERIDIAN_BUILD%\Roaming"
  set "LOCALAPPDATA=%TEMP%\meridian-verify\%MERIDIAN_BUILD%\Local"
  set "VTX_NATIVE_DATA_ROOT=%TEMP%\meridian-verify\%MERIDIAN_BUILD%\sessions"
  "%~dp0VTX Native Flight.exe" --headless -- --scenario=meridian --control-smoke "--receipt=%TEMP%\meridian-control-smoke.json"
  exit /b
)
if not "%~1"=="" if /i not "%~1"=="engineering" exit /b 2
start "" "%~dp0VTX Native Flight.exe" -- --scenario=meridian
