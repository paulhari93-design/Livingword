@echo off
title LivingWord - Tamil read-along player
cd /d "%~dp0"
echo Making the Tamil read-along player for the Tamil messages finished so far...
python tools\read_along.py --ta
if errorlevel 1 (pause ^& exit /b 1)
start "" "%USERPROFILE%\Documents\VGR\Read Along Tamil.html"
