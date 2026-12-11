# Shared by CPU simulation and board build.
set repo [file normalize [file join [file dirname [info script]] ../..]]
proc cpu_sources {image} {
  global repo
  set root [file join $repo third_party neorv32_ada]
  set fd [open [file join $root rtl file_list_core.f] r]
  set lines [split [read $fd] "\n"]
  close $fd
  set sources {}
  foreach line $lines {
    set line [string trim $line]
    if {$line eq "" || [string match "#*" $line]} {continue}
    set path [string map [list {$NEORV32_HOME} $root] $line]
    if {[file tail $path] eq "neorv32_imem_image.vhd"} {set path $image}
    lappend sources $path
  }
  return $sources
}
