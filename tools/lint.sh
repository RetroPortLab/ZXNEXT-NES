#!/bin/bash
# Verilator lint of the NESNext core (tools/lint.sh [top])
cd "$(dirname "$0")/.."
VR=$(python3 -c "import verilator,os;print(os.path.dirname(verilator.__file__))" 2>/dev/null || true)
[ -n "$VR" ] && export VERILATOR_ROOT=$VR
V=${VERILATOR:-$( [ -n "$VR" ] && echo "$VR/bin/verilator" || echo verilator )}
[ -f sim/build/t65.v ] || tools/t65_verilog.sh sim/build/t65.v >/dev/null
RTL="rtl/nes.v rtl/ppu.sv rtl/apu.sv rtl/cart.sv rtl/compat.v rtl/dsp.v rtl/EEPROM_24C0x.sv rtl/GameLoader.sv rtl/dpram.v $(ls rtl/mappers/*.sv rtl/mappers/*.v) sim/build/t65.v sim/eseopll_stub.v"
NEXT="next/nesnext_core.v next/sram_nes.v next/hps_emu.v next/host_soc.v next/picorv32.v next/next_io.v next/video_nes.v next/osd.v $(ls next/hdmi/*.sv)"
$V --lint-only --error-limit 100000 -DSIM --top-module ${1:-nesnext_core} -Wno-fatal -Wno-lint -Wno-style -Wno-WIDTH -Wno-MULTIDRIVEN -Wno-UNOPTFLAT \
  -Wno-TIMESCALEMOD -Wno-INITIALDLY -Wno-CASEINCOMPLETE -Wno-SYMRSVDWORD -Wno-PINMISSING -Wno-IMPLICIT $NEXT $RTL 2>&1 | grep -i "%error\|PINNOTFOUND"
true
