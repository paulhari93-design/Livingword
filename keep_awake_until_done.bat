@echo off
title LivingWord - keep awake until publishing is done
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0tools\keep_awake_until_done.ps1"
pause
