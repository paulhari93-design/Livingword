@echo off
rem Sends the crash-report key of a release to Firebase Crashlytics, so crash reports show
rem the real names in the code (the app itself is built with its names scrambled).
rem   upload_crash_symbols.bat               -> the newest release's key
rem   upload_crash_symbols.bat <folder>      -> that key folder
rem The keys are kept in Documents\livingword_keys\symbols\<version> (never on GitHub).
setlocal
cd /d "%~dp0"
set "KEYDIR=%USERPROFILE%\Documents\livingword_keys"
set "SYMDIR=%~1"
if not "%SYMDIR%"=="" goto gotdir
for /f "delims=" %%d in ('dir /b /ad /o-d "%KEYDIR%\symbols" 2^>nul') do (
  set "SYMDIR=%KEYDIR%\symbols\%%d"
  goto gotdir
)
echo No crash-report key found in %KEYDIR%\symbols (build with build_release.bat first).
goto end
:gotdir
for /f "delims=" %%a in ('powershell -NoProfile -Command "(Get-Content -Raw '%KEYDIR%\google-services.json' | ConvertFrom-Json).client[0].client_info.mobilesdk_app_id"') do set "APPID=%%a"
if "%APPID%"=="" (
  echo Could not read the Firebase app id from %KEYDIR%\google-services.json
  goto end
)
set "GOOGLE_APPLICATION_CREDENTIALS=%KEYDIR%\service-account.json"
echo Sending the crash-report key "%SYMDIR%" to Firebase ...
where firebase >nul 2>nul
if not errorlevel 1 (
  call firebase crashlytics:symbols:upload --app=%APPID% "%SYMDIR%"
  goto done
)
where npx >nul 2>nul
if not errorlevel 1 (
  call npx -y firebase-tools crashlytics:symbols:upload --app=%APPID% "%SYMDIR%"
  goto done
)
echo.
echo The Firebase tool is not on this PC, so the key was not sent (the app is fine).
echo One time: install Node.js from https://nodejs.org , then run upload_crash_symbols.bat
echo The key stays saved in "%SYMDIR%".
goto end
:done
if errorlevel 1 (
  echo The key could not be sent. Send a screenshot of this window to Claude.
) else (
  echo Done: crash reports of this release will show the real names.
)
:end
if /i not "%~2"=="nopause" pause
endlocal
