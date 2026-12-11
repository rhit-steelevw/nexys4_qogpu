source [file join [file dirname [info script]] cpu_sources.tcl]
set out [file join $repo build bit cpu]
file mkdir $out
read_vhdl -vhdl2008 -library neorv32 [cpu_sources [file join $repo build firmware neorv32_imem_image.vhd]]
read_vhdl -vhdl2008 [list [file join $repo rtl board neorv32_heartbeat.vhd] [file join $repo rtl board neorv32_heartbeat_top.vhd]]
read_xdc [file join $repo constraints neorv32_heartbeat_100t.xdc]
synth_design -top neorv32_heartbeat_top -part xc7a100tcsg324-1
opt_design
place_design
route_design
report_timing_summary -file [file join $out timing.rpt]
report_utilization -file [file join $out utilization.rpt]
report_drc -file [file join $out drc.rpt]
set setup [get_property SLACK [get_timing_paths -delay_type max -max_paths 1]]
set hold [get_property SLACK [get_timing_paths -delay_type min -max_paths 1]]
puts "CPU_TIMING: setup=$setup hold=$hold"
if {$setup < 0 || $hold < 0} {error "CPU design fails timing"}
write_bitstream -force [file join $out neorv32_heartbeat_top.bit]
exit 0
