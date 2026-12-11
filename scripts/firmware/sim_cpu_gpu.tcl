source [file join [file dirname [info script]] cpu_sources.tcl]
if {[llength $argv] < 1} {error "Supply GPU source files from Makefile"}
set run [file join $repo build sim neorv32_gpu_xbus_tb]
file mkdir [file join $run data]
set asset_image cube_init.txt
set asset_w 10
if {[info exists ::env(ASSET_IMAGE)]} {set asset_image $::env(ASSET_IMAGE)}
if {[info exists ::env(ASSET_ADDR_W)]} {set asset_w $::env(ASSET_ADDR_W)}
file copy -force [file join $repo rtl data $asset_image] [file join $run data cube_init.txt]
cd $run
exec xvhdl.bat --2008 --work neorv32 {*}[cpu_sources [file join $repo build firmware xbus_smoke sim neorv32_imem_image.vhd]] > compile_cpu.log 2>@1
set sources {}
foreach path $argv {lappend sources [file join $repo $path]}
exec xvhdl.bat --2008 {*}$sources > compile_gpu.log 2>@1
set fd [open configured_tb.vhd w]
puts $fd "entity configured_tb is end; architecture sim of configured_tb is begin dut: entity work.neorv32_gpu_xbus_tb generic map (ASSET_ADDR_W => $asset_w); end;"
close $fd
exec xvhdl.bat --2008 configured_tb.vhd > compile_config.log 2>@1
exec xelab.bat -debug typical -s neorv32_gpu_xbus_sim work.configured_tb > elaborate.log 2>@1
catch {exec xsim.bat neorv32_gpu_xbus_sim -runall -log xsim.log > run.log 2>@1}
set f [open xsim.log r]; set log [read $f]; close $f
puts $log
if {[string first "neorv32_gpu_xbus_tb: ALL TESTS PASSED" $log] < 0} {exit 1}
exit 0
