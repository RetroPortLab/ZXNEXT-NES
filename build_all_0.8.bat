@echo off
setlocal enabledelayedexpansion
rem NEXTNES (KS3): builds the NES core in a fresh Vivado, then copies the
rem bitstream to any Next SD card it finds (a drive with TBBLUE.FW), into
rem \machines\nes (made if missing), with its core.cfg and core.nxi.
rem This file is named for the version (build_all_0.7.bat now) and is renamed
rem with every one.
rem It also makes a release named after the version in fw\main.c:
rem release\NEXTNES_0.6\ (the files as they go on the SD card) and
rem release\NEXTNES_0.6.zip.
rem Made by Claude for Mike's Retro Port Lab builds.
cd /d "%~dp0vivado"

rem ---- find Vivado (PATH first, then the usual install folders)
set VIV=
where vivado.bat >nul 2>&1 && set VIV=vivado
if not defined VIV for /d %%D in (D:\AMDDesignTools\* C:\AMDDesignTools\* E:\AMDDesignTools\* C:\Xilinx\Vivado\* D:\Xilinx\Vivado\* C:\Xilinx\* D:\Xilinx\*) do (
	if exist "%%D\Vivado\bin\vivado.bat" set "VIV=%%D\Vivado\bin\vivado.bat"
	if exist "%%D\bin\vivado.bat" set "VIV=%%D\bin\vivado.bat"
)
if not defined VIV (
	echo Vivado not found. Run this from a Vivado command prompt, or add its bin folder to PATH.
	pause & exit /b 1
)
echo Vivado: !VIV!

rem ---- the release name: VERSION in fw\main.c ("NEXTNES 0.6" -> NEXTNES_0.6)
set REL=
for /f tokens^=2^ delims^=^" %%V in ('findstr /c:"#define VERSION " "..\fw\main.c"') do set "REL=%%V"
if not defined REL set "REL=NEXTNES"
set "REL=!REL: =_!"
rem the zip: ZXNEXT-NES v<version>.zip ("NEXTNES_0.8" -> ZXNEXT-NES v0.8.zip)
set ZIP=
for /f "tokens=2 delims=_" %%V in ("!REL!") do set "ZIP=ZXNEXT-NES v%%V.zip"
if not defined ZIP set "ZIP=ZXNEXT-NES.zip"
echo Release: !REL!
set FAILED=

echo.
echo ===== NES =====
if exist "build\nesnext.bit" del "build\nesnext.bit"
call "!VIV!" -mode batch -nojournal -nolog -source build.tcl
if not exist "build\nesnext.bit" ( echo *** NES FAILED *** & set "FAILED=!FAILED! NES" )

if exist "build\nesnext.bit" (
	echo.
	echo ===== release\!REL! =====
	if not exist "..\release\!REL!\machines\nes\" mkdir "..\release\!REL!\machines\nes"
	if not exist "..\release\!REL!\nes\" mkdir "..\release\!REL!\nes"
	copy /y "build\nesnext.bit" "..\release\!REL!\machines\nes\core3.bit" >nul
	copy /y "..\sdcard\machines\nes\core.cfg" "..\release\!REL!\machines\nes\" >nul
	copy /y "..\sdcard\machines\nes\core.nxi" "..\release\!REL!\machines\nes\" >nul
	copy /y "..\sdcard\nes\readme.txt" "..\release\!REL!\nes\" >nul
	copy /y "..\README.md" "..\release\!REL!\" >nul
	if exist "..\release\!ZIP!" del "..\release\!ZIP!"
	powershell -NoProfile -Command "Compress-Archive -Path '..\release\!REL!\*' -DestinationPath '..\release\!ZIP!' -Force" && echo   release\!ZIP!
)

echo.
echo ===== copying to SD cards =====
set FOUND=
for %%L in (D E F G H I J K L M N O P Q R S T U V W X Y Z) do if exist "%%L:\TBBLUE.FW" (
	set FOUND=1
	echo SD card on %%L:
	if exist "build\nesnext.bit" (
		if not exist "%%L:\machines\nes\" mkdir "%%L:\machines\nes"
		copy /y "build\nesnext.bit" "%%L:\machines\nes\core3.bit" >nul && echo   machines\nes\core3.bit
		copy /y "..\sdcard\machines\nes\core.cfg" "%%L:\machines\nes\" >nul
		copy /y "..\sdcard\machines\nes\core.nxi" "%%L:\machines\nes\" >nul
		if not exist "%%L:\nes\" mkdir "%%L:\nes" && echo   made \nes: put your .nes, .fds and .nsf files there
	)
)
if not defined FOUND echo No Next SD card found: copy vivado\build\nesnext.bit to \machines\nes\core3.bit by hand.
echo.
if defined FAILED ( echo FAILED:!FAILED!  -- tell Claude, and send vivado\build\ reports if asked ) else echo Build OK: !REL!
pause
