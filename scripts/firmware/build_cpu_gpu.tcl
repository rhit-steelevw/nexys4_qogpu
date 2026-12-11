# Combined NEORV32 + GPU build; Ada xbus_smoke image must already exist.
source [file join [file dirname [info script]] cpu_sources.tcl]
set out [file join $repo build bit cpu_gpu]
file mkdir $out
set image [file join $repo build firmware xbus_smoke neorv32_imem_image.vhd]
if {![file exists $image]} {error "Build xbus_smoke firmware first"}
if {[llength $argv] < 1} {error "Pass GPU source list from Makefile"}
read_vhdl -vhdl2008 -library neorv32 [cpu_sources $image]
foreach src $argv {read_vhdl -vhdl2008 [file join $repo $src]}
read_xdc [file join $repo constraints nexys_a7_cpu_gpu_100t.xdc]
set asset_image cube_init.txt
set asset_w 10
set upscale SCALE2X
if {[info exists ::env(ASSET_IMAGE)]} {set asset_image $::env(ASSET_IMAGE)}
if {[info exists ::env(ASSET_ADDR_W)]} {set asset_w $::env(ASSET_ADDR_W)}
if {[info exists ::env(UPSCALE)]} {set upscale $::env(UPSCALE)}
set init [file join $repo rtl data $asset_image]
set fd [open $init r]
set lines [llength [split [string trimright [read $fd] "\r\n"] "\n"]]
close $fd
if {$lines != 2**$asset_w} {error "Asset image depth does not match ASSET_ADDR_W"}
puts "CPU_GPU_CONFIG: image=$asset_image ASSET_ADDR_W=$asset_w UPSCALE=$upscale"
synth_design -top nexys_a7_cpu_gpu_top -part xc7a100tcsg324-1 -generic [list "INIT_FILE=$init" "ASSET_ADDR_W=$asset_w" "UPSCALE=$upscale"]
opt_design
place_design
route_design
write_checkpoint -force [file join $out routed.dcp]
report_timing_summary -file [file join $out timing.rpt]
report_utilization -file [file join $out utilization.rpt]
report_drc -file [file join $out drc.rpt]
set setup [get_property SLACK [get_timing_paths -delay_type max -max_paths 1]]
set hold [get_property SLACK [get_timing_paths -delay_type min -max_paths 1]]
puts "CPU_GPU_TIMING: setup=$setup hold=$hold"
if {$setup < 0 || $hold < 0} {error "CPU/GPU fails timing; bitstream not written"}
write_bitstream -force [file join $out nexys_a7_cpu_gpu_top.bit]
exit 0
