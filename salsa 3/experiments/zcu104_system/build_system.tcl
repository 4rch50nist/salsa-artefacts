set HERE [file normalize [file dirname [info script]]]
set VARIANT [expr {[llength $argv] > 0 ? [lindex $argv 0] : "nu2"}]
set JOBS [expr {[info exists ::env(JOBS)] ? $::env(JOBS) : 8}]
set OUT [file join $HERE $VARIANT out rebuild]
if {$VARIANT eq "nu2"} {
    set FRONT [file join $HERE .. nu2_frontend salsa_fenwick_pull_nu2.sv]
} elseif {$VARIANT eq "popcount"} {
    set FRONT [file join $HERE popcount salsa_fenwick_pull_popcount.sv]
} else {
    error "variant must be nu2 or popcount"
}
file mkdir $OUT

create_project -force zcu104_salsa [file join $OUT proj] -part xczu7ev-ffvc1156-2-e
set_property board_part xilinx.com:zcu104:part0:1.1 [current_project]
add_files -norecurse [list [file join $HERE $VARIANT salsa.sv] $FRONT]
set_property file_type SystemVerilog [get_files -filter {NAME =~ *.sv}]
update_compile_order -fileset sources_1

source [file join $HERE block_design.tcl]
set bd [get_files dma_loopback.bd]
generate_target all $bd
set wrapper [make_wrapper -files $bd -top]
add_files -norecurse $wrapper
set_property top dma_loopback_wrapper [current_fileset]
update_compile_order -fileset sources_1

launch_runs impl_1 -to_step write_bitstream -jobs $JOBS
wait_on_run impl_1
open_run impl_1

report_timing_summary -max_paths 10 -file [file join $OUT timing_summary.rpt]
report_utilization -file [file join $OUT utilization.rpt]
report_utilization -hierarchical -file [file join $OUT utilization_hier.rpt]
report_power -file [file join $OUT power.rpt]
report_clocks -file [file join $OUT clocks.rpt]

file copy -force [lindex [glob [file join $OUT proj zcu104_salsa.runs impl_1 *.bit]] 0] [file join $OUT salsa.bit]
file copy -force [lindex [glob -nocomplain [file join $OUT proj zcu104_salsa.gen sources_1 bd dma_loopback hw_handoff *.hwh]] 0] [file join $OUT salsa.hwh]
