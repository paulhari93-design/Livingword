@echo off
rem Saves all your LivingWord work to GitHub (Android app only).
rem Signing keys, passwords, built apps and the Windows folders are never uploaded.
cd /d "%~dp0"

rem Keep the Windows app out of git (added once)
findstr /x /c:"windows/" .gitignore >nul 2>&1 || echo windows/>> .gitignore
findstr /x /c:"windows_app/" .gitignore >nul 2>&1 || echo windows_app/>> .gitignore

git add -A
if errorlevel 1 goto failed

rem Stop if anything secret got in
git diff --cached --name-only | findstr /i /r "\.jks$ \.keystore$ key\.properties google-services\.json service-account\.json \.aab$ \.apk$" >nul
if not errorlevel 1 (
  echo.
  echo  STOP: a key / password / app file was about to be uploaded:
  git diff --cached --name-only | findstr /i /r "\.jks$ \.keystore$ key\.properties google-services\.json service-account\.json \.aab$ \.apk$"
  git reset -q
  echo  Nothing was saved. Tell Claude about this.
  pause
  exit /b 1
)

git diff --cached --quiet
if not errorlevel 1 (
  echo.
  echo  Nothing new to save - GitHub already has everything.
  pause
  exit /b 0
)

echo.
echo  Files being saved:
git --no-pager diff --cached --name-status
echo.
set "MSG="
set /p MSG=Describe this save (or just press Enter): 
if "%MSG%"=="" set "MSG=LivingWord update %date%"

git commit -q -m "%MSG%"
if errorlevel 1 goto failed
git push
if errorlevel 1 goto failed

echo.
echo  Saved to GitHub.
pause
exit /b 0

:failed
echo.
echo  Something went wrong (see the lines above). Nothing is lost - your files are still here.
pause
exit /b 1
