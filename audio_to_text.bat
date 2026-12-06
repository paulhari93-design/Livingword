@echo off
title LivingWord - audio to text (read-along timings)
cd /d "%~dp0"
echo Listens to the English sermon audio and saves each word with its time.
echo You can close this window any time; run it again to continue where it stopped.
echo.
start "LivingWord - laptop health" powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0tools\laptop_health.ps1"
python -m pip install -q faster-whisper av numpy
where nvidia-smi >nul 2>&1
if not errorlevel 1 (
  echo NVIDIA graphics card found - installing its libraries once ^(about 1 GB^)...
  python -m pip install -q nvidia-cublas-cu12 "nvidia-cudnn-cu12==9.*"
)
python tools\audio_to_text.py %*
pause
