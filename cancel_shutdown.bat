@echo off
title LivingWord - cancel shutdown
shutdown /a
if errorlevel 1 (echo No shutdown was waiting.) else (echo Shutdown cancelled. Check that the laptop vents are clear.)
pause
