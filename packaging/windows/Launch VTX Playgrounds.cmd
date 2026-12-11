@echo off
setlocal
title VTX - Vaderland Playgrounds
if not defined LOCALAPPDATA (
  echo Windows local application data could not be found.
  exit /b 1
)
set "VTX_GAME_DATA=%LOCALAPPDATA%\VTX\original-game-road-v1"
"%~dp0runtime\python.exe" -B "%~dp0game\scripts\launch_unified.py" %* --desktop --road-game playgrounds --port 55944 --data-root "%VTX_GAME_DATA%\playgrounds" --desktop-profile "%VTX_GAME_DATA%\edge"
set "VTX_GAME_RESULT=%ERRORLEVEL%"
if not "%VTX_GAME_RESULT%"=="0" if "%~1"=="" pause
exit /b %VTX_GAME_RESULT%
