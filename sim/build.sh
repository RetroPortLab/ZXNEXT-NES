#!/bin/bash
# Build and run the NESNext Verilator simulation with the test game (make_testrom.py).
#   sim/build.sh [ms]
#   CFG="palette=3" sim/build.sh     extra lines for /nes/nesnext.cfg
#   NES=file.nes sim/build.sh        another game as /nes/sim.nes
set -e
cd "$(dirname "$0")"
ROOT=..
BD=build
VR=$(python3 -c "import verilator,os;print(os.path.dirname(verilator.__file__))" 2>/dev/null || true)
VERILATOR=${VERILATOR:-$( [ -n "$VR" ] && echo "$VR/bin/verilator" || echo verilator )}
[ -n "$VR" ] && export VERILATOR_ROOT=$VR
mkdir -p $BD/files
make -s -C $ROOT/fw B=build_sim EXTRA=-DSIM LITE=${LITE:-1}
python3 make_testrom.py $BD/files/sim.nes >/dev/null
[ -n "$NES" ] && cp "$NES" $BD/files/sim.nes
printf '%s\n' "$CFG" | tr ';' '\n' > $BD/files/nesnext.cfg
if [ ! -x $BD/mkimg ]; then
  mkdir -p $BD/hostfat
  cp $ROOT/fw/fatfs/{ff.c,ff.h,diskio.h,ffunicode.c,ffconf.h} $BD/hostfat/
  sed -i 's/^#define FF_USE_MKFS\t\t0/#define FF_USE_MKFS\t\t1/; s/^#define FF_FS_TINY\t\t1/#define FF_FS_TINY\t\t0/' $BD/hostfat/ffconf.h
  gcc -O1 -I$BD/hostfat -o $BD/mkimg mkimg.c $BD/hostfat/ff.c $BD/hostfat/ffunicode.c
fi
F=$BD/files
./$BD/mkimg $BD/sd.img ${IMGMB:-64} /nes/sim.nes=$F/sim.nes /nes/nesnext.cfg=$F/nesnext.cfg >/dev/null
if [ ! -f $BD/t65.v ] || [ -n "$(find $ROOT/rtl/T65 $ROOT/tools/t65_verilog.sh -newer $BD/t65.v)" ]; then $ROOT/tools/t65_verilog.sh $BD/t65.v 2>/dev/null; fi
RTL="$ROOT/rtl/nes.v $ROOT/rtl/ppu.sv $ROOT/rtl/apu.sv $ROOT/rtl/cart.sv $ROOT/rtl/compat.v $ROOT/rtl/dsp.v $ROOT/rtl/EEPROM_24C0x.sv \
     $ROOT/rtl/GameLoader.sv $ROOT/rtl/dpram.v $(ls $ROOT/rtl/mappers/*.sv $ROOT/rtl/mappers/*.v) $BD/t65.v eseopll_stub.v"
NEXT="$ROOT/next/nesnext_core.v $ROOT/next/video_nes.v $ROOT/next/sram_nes.v $ROOT/next/hps_emu.v $ROOT/next/next_io.v \
      $ROOT/next/host_soc.v $ROOT/next/picorv32.v $ROOT/next/osd.v \
      $ROOT/next/hdmi/packet_assembler.sv $ROOT/next/hdmi/packet_picker.sv $ROOT/next/hdmi/audio_clock_regeneration_packet.sv \
      $ROOT/next/hdmi/audio_sample_packet.sv $ROOT/next/hdmi/audio_info_frame.sv \
      $ROOT/next/hdmi/auxiliary_video_information_info_frame.sv $ROOT/next/hdmi/source_product_description_info_frame.sv \
      $ROOT/next/hdmi/tmds_channel.sv $ROOT/next/hdmi/hdmi_tx.sv"
$VERILATOR --cc --exe --build -j 8 -O3 --top-module tb -Mdir $BD/obj -DSIM $( [ "${LITE:-1}" = 1 ] && echo -DNES_LITE ) \
  -Wno-fatal -Wno-lint -Wno-style -Wno-WIDTH -Wno-MULTIDRIVEN -Wno-UNOPTFLAT -Wno-TIMESCALEMOD \
  -Wno-INITIALDLY -Wno-CASEINCOMPLETE -Wno-SYMRSVDWORD -Wno-PINMISSING -Wno-IMPLICIT \
  --no-timing --no-assert --x-assign unique --x-initial unique \
  tb.sv $NEXT $RTL main.cpp -CFLAGS -O2 -MAKEFLAGS CFG_CXXFLAGS_PCH_I=-include > $BD/verilator.log 2>&1 || { grep -i error $BD/verilator.log | head -30; tail -30 $BD/verilator.log; exit 1; }
cp $ROOT/fw/build_sim/fw.hex $ROOT/next/nes_palettes.hex $ROOT/rtl/nsf.hex $ROOT/rtl/apu_mix.hex $BD/
[ -n "$NORUN" ] && exit 0
cd $BD && ./obj/Vtb sd.img ${1:-300}
