source [file join [file dirname [info script]] cpu_sources.tcl]
set run [file join $repo build sim neorv32_boot_tb]
file mkdir $run
cd $run
set srcs [cpu_sources [file join $repo build firmware sim neorv32_imem_image.vhd]]
exec xvhdl.bat --2008 --work neorv32 {*}$srcs > compile_cpu.log 2>@1
exec xvhdl.bat --2008 [file join $repo rtl board neorv32_heartbeat.vhd] [file join $repo tb neorv32_boot_tb.vhd] > compile_tb.log 2>@1
exec xelab.bat -debug typical -s neorv32_boot_sim work.neorv32_boot_tb > elaborate.log 2>@1
catch {exec xsim.bat neorv32_boot_sim -runall -log xsim.log > run.log 2>@1} result
set f [open xsim.log r]
set log [read $f]
close $f
puts $log
if {[string first "neorv32_boot_tb: ALL TESTS PASSED" $log] < 0 ||
    [regexp -nocase {fatal:|failure:} $log]} {exit 1}
exit 0
