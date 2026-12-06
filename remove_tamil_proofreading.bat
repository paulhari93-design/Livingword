@echo off
title LivingWord - take Tamil messages out while they are proofread
cd /d "%~dp0"
rem Tamil taken out of the app (English stays). Their files wait in APP_Books\_Hold_Proofreading.
rem   63-1214, 64-0404: proofreading.
rem   55-0118, 61-0211, 62-1104E (4 Dec 2026): MessageHub's final correction not yet done.
rem   62-0513M, 61-1105, 64-0112, 63-0623E, 60-0925 (5 Dec 2026): Tamil incomplete (parts not
rem   translated); their files wait in APP_Books\_Hold_Incomplete until complete copies are found.
rem When ready: move the file back (Word files into APP_Books, MessageHub files into
rem APP_Books\Tamil_MessageHub), take its code off the line below, and run publish_books.bat.
call "%~dp0publish_books.bat" --remove-ta 63-1214 --remove-ta 64-0404 --remove-ta 55-0118 --remove-ta 61-0211 --remove-ta 62-1104E --remove-ta 62-0513M --remove-ta 61-1105 --remove-ta 64-0112 --remove-ta 63-0623E --remove-ta 60-0925
