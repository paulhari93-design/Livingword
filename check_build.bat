@echo off
title LivingWord - check the build (for Claude)
cd /d "%~dp0"
set LOG=%USERPROFILE%\Documents\livingword_build_log.txt
echo Checking the app code and building a test copy (a few minutes)...
python tools\make_firebase_options.py "%USERPROFILE%\Documents\livingword_keys\google-services.json" > "%LOG%" 2>&1
call flutter pub get >> "%LOG%" 2>&1
call flutter analyze --no-fatal-infos --no-fatal-warnings >> "%LOG%" 2>&1
call flutter build apk --debug >> "%LOG%" 2>&1
if errorlevel 1 (echo BUILD FAILED >> "%LOG%") else (echo BUILD OK >> "%LOG%")
echo.
echo Done. Tell Claude: "check the build log".
pause
