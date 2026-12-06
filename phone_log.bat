@echo off
title LivingWord - phone log for the audio
set ADB=%LOCALAPPDATA%\Android\Sdk\platform-tools\adb.exe
if not exist "%ADB%" set ADB=adb
set OUT=%USERPROFILE%\Documents\livingword_phone_log.txt
"%ADB%" logcat -c
echo.
echo  1. On the phone: open a message and press PLAY.
echo  2. Let it play 10 seconds, then press the phones HOME button.
echo  3. Wait 10 seconds, then come back here and press any key.
echo.
pause
"%ADB%" logcat -d -v time > "%OUT%"
echo Saved: %OUT%
echo Tell Claude it is ready.
pause
