@echo off
rem Runs a leak-check build (a FastMM4 full debug exe) and fails when the program fails or
rem FastMM logged anything beyond the known Indy globals in expected.txt.
rem   leaks\run.bat build\CastaliaTestsLeaks.exe [arguments]
set "LOG=%~dpn1_MemoryManager_EventLog.txt"
if exist "%LOG%" del "%LOG%"
%*
set RC=%ERRORLEVEL%
if exist "%LOG%" (
  powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0check.ps1" "%LOG%" "%~dp0expected.txt"
  if errorlevel 1 exit /b 1
)
exit /b %RC%
