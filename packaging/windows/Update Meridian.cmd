@echo off
setlocal EnableExtensions DisableDelayedExpansion
if "%~1"=="" goto help
if /i "%~1"=="rollback" goto rollback
if /i "%~1"=="import-apex" goto import
if /i "%~1"=="recover" goto recover
"%~dp0maintenance\python.exe" -B "%~dp0r10_update.py" apply "%~f1"
exit /b %errorlevel%
:import
"%~dp0maintenance\python.exe" -B "%~dp0r10_update.py" import-apex
exit /b %errorlevel%
:recover
"%~dp0maintenance\python.exe" -B "%~dp0r10_update.py" recover
exit /b %errorlevel%
:rollback
"%~dp0maintenance\python.exe" -B "%~dp0r10_update.py" rollback
exit /b %errorlevel%
:help
echo Drop a .vtxpatch file on this launcher, or type rollback or recover.
choice /c RCE /m "Rollback, recover or exit"
if errorlevel 3 exit /b 0
if errorlevel 2 goto recover
goto rollback
