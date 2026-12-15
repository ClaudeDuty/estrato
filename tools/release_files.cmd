@echo off
rem Copies what the Release builds need next to them in release\: the
rem translations (src\languages\*.po) and sqlite3.dll (kept in bin\, not
rem committed). Run by the Release build mode of estrato.lpi and
rem estrato_cli.lpi after linking.
setlocal
set "ROOT=%~dp0.."
if not exist "%ROOT%\release" mkdir "%ROOT%\release"
xcopy /y /i /q "%ROOT%\src\languages\*.po" "%ROOT%\release\languages" >nul
if exist "%ROOT%\bin\sqlite3.dll" (
  copy /y "%ROOT%\bin\sqlite3.dll" "%ROOT%\release\" >nul
) else (
  echo release_files: bin\sqlite3.dll not found; copy it to release\ by hand.
)
endlocal
