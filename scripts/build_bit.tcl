# Build the Nexys A7 bitstream, non-project mode (RQ-103)
# To use:
#   vivado -mode batch -nojournal -nolog -notrace -source scripts/build_bit.tcl \
#       -tclargs <top> <part> <xdc> <src_1.vhd> [<src_2.vhd> ...]
# Sources are read as VHDL-2008 in the order given.
# CHANGED: files under third_party/neorv32/ are read into library "neorv32"
#          (nexys_a7_top says "library neorv32"); everything else goes to "work".
# Outputs go to build/bit/: <top>.bit, timing and utilization reports.
# Exits 1 if routed timing fails (WNS < 0 or WHS < 0), so `make bit` fails loudly.

if {[llength $argv] < 4} {
    puts "usage: -tclargs <top> <part> <xdc> <src.vhd> ..."
    exit 2
}
lassign $argv top part xdc
set repo [file normalize [file join [file dirname [info script]] ..]]
set out  [file join $repo build bit]
file mkdir $out

# (keep this prefix in step with NEORV32_DIR in the Makefile)
foreach f [lrange $argv 3 end] {
    if {[string match "third_party/neorv32/*" $f]} {
        read_vhdl -vhdl2008 -library neorv32 [file join $repo $f]
    } else {
        read_vhdl -vhdl2008 [file join $repo $f]
    }
}
read_xdc [file join $repo $xdc]

# (Integration 3): asset ROM image for asset_memory, absolute path. A relative
# path would be resolved from Vivado's run directory, not from rtl/.
# Keep the repository path free of spaces.
# ASSET_IMAGE=<file in rtl/data> picks another image (for example a 64x64 one);
# ASSET_ADDR_W must then match its line count (2**W).
set image cube_init.txt
if {[info exists ::env(ASSET_IMAGE)]} { set image $::env(ASSET_IMAGE) }
set init_file [file join $repo rtl data $image]
if {![file exists $init_file]} {
    puts "build_bit: missing $init_file"
    exit 2
}
set generics [list -generic "INIT_FILE=$init_file"]
set name $top
if {[info exists ::env(E5_MODE)]} {
    lappend generics -generic "E5_MODE=$::env(E5_MODE)"
    append name _[string tolower $::env(E5_MODE)]
}
if {[info exists ::env(UPSCALE)]} {
    lappend generics -generic "UPSCALE=$::env(UPSCALE)"
    append name _[string tolower $::env(UPSCALE)]
}
set asset_w 10
if {[info exists ::env(ASSET_ADDR_W)]} {
    set asset_w $::env(ASSET_ADDR_W)
    lappend generics -generic "ASSET_ADDR_W=$asset_w"
    append name _w$asset_w
}
set fh [open $init_file r]
set lines [llength [split [string trimright [read $fh] "\r\n"] "\n"]]
close $fh
if {$lines != 2 ** $asset_w} {
    puts "build_bit: $image has $lines lines, ASSET_ADDR_W=$asset_w needs [expr {2 ** $asset_w}]"
    exit 2
}
synth_design -top $top -part $part {*}$generics
report_utilization -file [file join $out ${name}_util_synth.rpt]

opt_design
place_design
route_design

report_timing_summary -file [file join $out ${name}_timing.rpt]
report_utilization    -file [file join $out ${name}_util.rpt]
report_drc            -file [file join $out ${name}_drc.rpt]

set wns [get_property SLACK [get_timing_paths -max_paths 1 -nworst 1 -setup]]
# NEW: hold slack as well, the CPU and the GPU now share one 100 MHz clock
set whs [get_property SLACK [get_timing_paths -max_paths 1 -nworst 1 -hold]]
# CHANGED: fail on either
if {$wns < 0 || $whs < 0} {
    puts "TIMING FAILED: WNS = $wns, WHS = $whs"
    exit 1
}

write_bitstream -force [file join $out ${name}.bit]
puts "build_bit: wrote [file join $out ${name}.bit]"
exit 0
