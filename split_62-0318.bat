@echo off
rem 62-0318 is now two messages: 62-0318M (part 1) and 62-0318A (part 2).
rem This takes the old one-piece 62-0318 out of the app and publishes the two parts.
call "%~dp0publish_books.bat" --remove 62-0318
