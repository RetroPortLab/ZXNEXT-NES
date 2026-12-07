@echo off
setlocal enabledelayedexpansion
rem NEXTNESLite (KS2): builds the NES core for the KS2 (board Issue 4,
rem XC7A15T) in a fresh Vivado, then copies the bitstream to any Next SD card
rem it finds (a drive with TBBLUE.FW), into \machines\nes as core2.bit (the
rem KS2's name; a KS3's core3.bit can sit beside it), with core.cfg and core.nxi.
rem This file is named for the version and is renamed with every one.
rem It also makes the release: release\NEXTNESLite_<version>\ (the files as
rem they go on the SD card) and release\ZXNEXT-NESLite v<version>.zip.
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

rem ---- the release name: VERSION in fw\main.c ("NEXTNESLite 0.1" -> NEXTNESLite_0.1);
rem ---- the first #define VERSION there is the Lite one (the other is NEXTNES's)
set REL=
for /f tokens^=2^ delims^=^" %%V in ('findstr /b /c:"#define VERSION " "..\fw\main.c"') do if not defined REL set "REL=%%V"
if not defined REL set "REL=NEXTNESLite"
set "REL=!REL: =_!"
rem the zip: ZXNEXT-NESLite v<version>.zip
set ZIP=
for /f "tokens=2 delims=_" %%V in ("!REL!") do set "ZIP=ZXNEXT-NESLite v%%V.zip"
if not defined ZIP set "ZIP=ZXNEXT-NESLite.zip"
echo Release: !REL!
set FAILED=

echo.
echo ===== NES Lite (KS2) =====
if exist "build_lite\nesnext_lite.bit" del "build_lite\nesnext_lite.bit"
call "!VIV!" -mode batch -nojournal -nolog -source build.tcl
if not exist "build_lite\nesnext_lite.bit" ( echo *** NES Lite FAILED *** & set "FAILED=!FAILED! NES-Lite" )
echo.
echo ----- how full the XC7A15T is (build_lite\utilization*.rpt) -----
if exist "build_lite\utilization.rpt" (
	findstr /c:"| Slice LUTs" /c:"| Block RAM Tile" "build_lite\utilization.rpt"
) else if exist "build_lite\utilization_synth.rpt" (
	echo after synthesis only:
	findstr /c:"| Slice LUTs" /c:"| Block RAM Tile" "build_lite\utilization_synth.rpt"
)

if exist "build_lite\nesnext_lite.bit" (
	echo.
	echo ===== release\!REL! =====
	if not exist "..\release\!REL!\machines\nes\" mkdir "..\release\!REL!\machines\nes"
	if not exist "..\release\!REL!\nes\" mkdir "..\release\!REL!\nes"
	copy /y "build_lite\nesnext_lite.bit" "..\release\!REL!\machines\nes\core2.bit" >nul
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
	if exist "build_lite\nesnext_lite.bit" (
		if not exist "%%L:\machines\nes\" mkdir "%%L:\machines\nes"
		copy /y "build_lite\nesnext_lite.bit" "%%L:\machines\nes\core2.bit" >nul && echo   machines\nes\core2.bit
		copy /y "..\sdcard\machines\nes\core.cfg" "%%L:\machines\nes\" >nul
		copy /y "..\sdcard\machines\nes\core.nxi" "%%L:\machines\nes\" >nul
		if not exist "%%L:\nes\" mkdir "%%L:\nes" && echo   made \nes: put your .nes files there
	)
)
if not defined FOUND echo No Next SD card found: copy vivado\build_lite\nesnext_lite.bit to \machines\nes\core2.bit by hand.
echo.
if defined FAILED ( echo FAILED:!FAILED!  -- tell Claude, and send vivado\build_lite\ reports if asked ) else echo Build OK: !REL!
pause
