# NEXTNESLite Vivado build (non-project mode): the NES core for the KS2
# (board Issue 4, XC7A15T, speed grade 1), with NES_LITE defined.
#
#   Vivado Tcl Shell:   cd C:/RetroPortLab/NextCores/NEXTNES/nextnes_lite/vivado
#                       source build.tcl
#   Command Prompt:     vivado -mode batch -source build.tcl
#
# Output: build_lite/nesnext_lite.bit (core2.bit on the SD card).  The menu
# firmware comes ready-built (fw/fw.hex, made with make LITE=1); a newer
# fw/build/fw.hex from your own build is used instead.

set start_dir [pwd]
catch {close_design -quiet}
catch {close_project -quiet}
set part xc7a15tcsg324-1
set root [file normalize [file dirname [info script]]/..]
set out  [file normalize [file dirname [info script]]/build_lite]
set name nesnext_lite
puts "NEXTNESLite: NES build for the KS2"
file mkdir $out

# ---- the Next's cores screen shows the name in core.cfg: keep the firmware
# version (fw/main.c) on the end of it
set fh [open $root/fw/main.c r]; set fwsrc [read $fh]; close $fh
if {[regexp {#define VERSION "NEXTNESLite ([0-9.]+)"} $fwsrc -> fwver]} {
	set cfgfile $root/sdcard/machines/nes/core.cfg
	set fh [open $cfgfile r]; fconfigure $fh -translation binary; set cfgtxt [read $fh]; close $fh
	if {[regexp -line {^name=([^\r\n]*)} $cfgtxt -> corename]} {
		regsub {\s+[0-9]+(\.[0-9]+)+\s*$} $corename "" corename
		regsub -line {^name=[^\r\n]*} $cfgtxt "name=$corename $fwver" newtxt
		if {$newtxt ne $cfgtxt} {
			set fh [open $cfgfile w]; fconfigure $fh -translation binary; puts -nonewline $fh $newtxt; close $fh
		}
		puts "core.cfg: name=$corename $fwver"
	}
}

# ---- sources: the NES (MiST's NES core: Verilog/SystemVerilog, the T65 CPU and the VRC7's sound in VHDL)
set rtl $root/rtl
read_vhdl [list $rtl/T65/T65_Pack.vhd $rtl/T65/T65_ALU.vhd $rtl/T65/T65_MCode.vhd $rtl/T65/T65.vhd]
# (the VRC7's sound, rtl/OPLL, is not in the Lite build)
# (MiST's dsp.v and compat.v are unused: Spartan-6 DSP48A1 and look-alike Xilinx primitives)
read_verilog [list $rtl/nes.v $rtl/dpram.v]
read_verilog -sv [concat [list $rtl/mappers/iir_filter.v $rtl/ppu.sv $rtl/apu.sv $rtl/cart.sv $rtl/EEPROM_24C0x.sv $rtl/GameLoader.sv] [glob $rtl/mappers/*.sv]]

# ---- the Next side
read_verilog [list \
	$root/next/nesnext_top.v \
	$root/next/nesnext_core.v \
	$root/next/clocks_nes.v \
	$root/next/sram_nes.v \
	$root/next/hps_emu.v \
	$root/next/next_io.v \
	$root/next/host_soc.v \
	$root/next/picorv32.v \
	$root/next/osd.v ]
read_verilog -sv [glob $root/next/hdmi/*.sv]
read_verilog -sv $root/next/video_nes.v

# the firmware ($readmemh, relative to the run directory)
set fwhex $root/fw/fw.hex
if {[file exists $root/fw/build/fw.hex] && [file mtime $root/fw/build/fw.hex] > [file mtime $fwhex]} {
	set fwhex $root/fw/build/fw.hex
}
puts "firmware: $fwhex"
file copy -force $fwhex $out/fw.hex
read_mem [list $out/fw.hex]
# the palettes (next/video_nes.v) and the APU's mixing table (rtl/apu.sv); no NSF player in the Lite build
file copy -force $root/next/nes_palettes.hex $out/
file copy -force $root/rtl/apu_mix.hex $out/
read_mem [list $out/nes_palettes.hex $out/apu_mix.hex]

read_xdc $root/vivado/nesnext_ks2.xdc

cd $out

# ---- synthesis
synth_design -top nesnext_top -part $part -flatten_hierarchy rebuilt -directive Default -verilog_define NES_LITE
write_checkpoint -force $out/post_synth.dcp
report_utilization -file $out/utilization_synth.rpt
report_utilization -hierarchical -hierarchical_depth 4 -file $out/utilization_synth_hier.rpt

# ---- implementation
# (NEXTNESLite 0.4: the XC7A15T-1 is slow and 90 % full, so placement and
# routing work harder for timing; 0.3 missed one CPU-to-SRAM path by 24 ps)
opt_design
place_design -directive ExtraTimingOpt
phys_opt_design -directive AggressiveExplore
route_design -directive Explore
if {[get_property SLACK [get_timing_paths -max_paths 1 -nworst 1 -setup]] < 0} {
	phys_opt_design -directive AggressiveExplore
}
write_checkpoint -force $out/post_route.dcp
report_utilization    -file $out/utilization.rpt
report_utilization -hierarchical -hierarchical_depth 4 -file $out/utilization_hier.rpt
report_timing_summary -file $out/timing.rpt -max_paths 20
report_clock_interaction -file $out/clocks.rpt
report_drc            -file $out/drc.rpt

set wns [get_property SLACK [get_timing_paths -max_paths 1 -nworst 1 -setup]]
puts "NEXTNESLite: worst setup slack $wns ns"
if {$wns < 0} { puts "WARNING: timing not met, see build_lite/timing.rpt" }

# ---- bitstream
set_property BITSTREAM.GENERAL.COMPRESS TRUE [current_design]
write_bitstream -force $out/$name.bit
puts "NEXTNESLite: wrote $out/$name.bit"
close_design -quiet

cd $start_dir
