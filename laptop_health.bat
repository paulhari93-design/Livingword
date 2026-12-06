@echo off
title LivingWord - laptop health
echo Shows the laptop health in your browser and keeps the PC awake. Close this window to stop.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0tools\laptop_health.ps1"
pause
