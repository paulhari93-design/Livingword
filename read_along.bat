@echo off
title LivingWord - read-along player
cd /d "%~dp0"
echo Making the read-along player for the messages finished so far...
python tools\read_along.py
if errorlevel 1 (pause ^& exit /b 1)
start "" "%USERPROFILE%\Documents\VGR\Read Along.html"
