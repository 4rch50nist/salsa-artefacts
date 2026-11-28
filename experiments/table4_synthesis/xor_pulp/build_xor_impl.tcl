set HERE [file normalize [file dirname [info script]]]
set REPO [file normalize [file join $HERE .. .. ..]]
set E1 [file join $REPO experiments itch_trace]
set PULP_ROOT [expr {[info exists ::env(PULP_ROOT)] ? $::env(PULP_ROOT) : [file join $HERE cluster_interconnect]}]
set BENDER [expr {[info exists ::env(SALSA_BENDER)] ? $::env(SALSA_BENDER) : "bender"}]
set PYTHON [expr {[info exists ::env(SALSA_PYTHON)] ? $::env(SALSA_PYTHON) : "python3"}]

set PROJECT_DIR "$HERE/xor_pulp_vivado"
set PROJECT_NAME "xor_pulp_vivado"

set PART "xc7z020clg400-3"

set EVENTS_FILE "$E1/out/events.csv"
set TRACE_FILE "$E1/out/trace.csv"

set USER_RTL_1 "$REPO/rtl/salsa_fenwick.sv"
set USER_RTL_2 "$HERE/xor_fen_top.sv"
set TESTBENCH "$E1/tb_salsa.sv"

puts ""
puts "===================================================================="
puts " HEADLESS PULP / XOR BUILD"
puts "===================================================================="

puts "REPO      : $REPO"
puts "PULP_ROOT : $PULP_ROOT"
proc find_tool {names} {
    foreach n $names {
        set p [auto_execok $n]
        if {$p ne ""} { return [lindex $p 0] }
    }
    puts ""
    puts "ERROR: tool not found on PATH: [join $names { or }]"
    error "Missing required tool"
}
set BENDER [expr {[file isfile $BENDER] ? $BENDER : [find_tool [list $BENDER]]}]
set PYTHON [expr {[file isfile $PYTHON] ? $PYTHON : [find_tool [list $PYTHON python3 python]]}]

puts "BENDER    : $BENDER"
puts "PYTHON    : $PYTHON"
puts "PART      : $PART"
puts ""

foreach f [list \
    $EVENTS_FILE \
    "$E1/events_to_trace.py" \
    $USER_RTL_1 \
    $USER_RTL_2 \
    $TESTBENCH \
] {
    if {![file exists $f]} {
        puts ""
        puts "ERROR: File does not exist:"
        puts "  $f"
        error "Missing required file"
    }
}

puts "All required files found."
puts ""

puts "===================================================================="
puts " 1. GENERATING TRACE.CSV"
puts "===================================================================="

cd [file join $E1 out]

set trace_cmd [list $PYTHON \
    "$E1/events_to_trace.py" \
    "$EVENTS_FILE" \
    "--limit" \
    "300000"]

puts "Running:"
puts "  $PYTHON events_to_trace.py events.csv --limit 300000"
puts ""

set trace_result [catch {
    exec {*}$trace_cmd 2>@1
} trace_output]

puts $trace_output

if {$trace_result != 0} {
    error "Trace generation failed."
}

if {![file exists $TRACE_FILE]} {
    error "trace.csv was not generated."
}

puts ""
puts "TRACE GENERATION SUCCESSFUL"
puts ""

puts "===================================================================="
puts " 2. RESOLVING PULP DEPENDENCIES"
puts "===================================================================="

cd $PULP_ROOT

set bender_update_result [catch {
    exec $BENDER update 2>@1
} bender_update_output]

puts $bender_update_output

if {$bender_update_result != 0} {
    puts ""
    puts "ERROR: Bender update failed."
    error "Bender dependency resolution failed."
}

puts ""
puts "BENDER DEPENDENCIES READY"
puts ""

puts "===================================================================="
puts " 3. GETTING PULP SOURCE LIST FROM BENDER"
puts "===================================================================="

cd $PULP_ROOT

set source_result [catch {
    exec $BENDER sources --flatten 2>@1
} source_output]

if {$source_result != 0} {
    puts $source_output
    error "Bender source extraction failed."
}

puts "Bender source manifest obtained."
puts ""

set vivado_script_result [catch {
    exec $BENDER script vivado 2>@1
} vivado_script]

if {$vivado_script_result != 0} {
    puts $vivado_script
    error "Bender Vivado script generation failed."
}

puts "Bender Vivado source script generated in memory."
puts ""

puts "===================================================================="
puts " 4. EXTRACTING PULP SOURCE FILES"
puts "===================================================================="

set pulp_files {}

foreach line [split $vivado_script "\n"] {

    if {[string match "set ROOT*" [string trim $line]]} {
        continue
    }

    if {[string first {$ROOT} $line] >= 0} {

        set matches [regexp -all -inline \
            {\$ROOT\\\./[^ \t\r\n\\]+(?:\\[^ \t\r\n\\]+)*} \
            $line]

        foreach m $matches {

            set rel [string range $m 7 end]

            set rel [string map {\\ /} $rel]

            if {[string match "./*" $rel]} {
                set rel [string range $rel 2 end]
            }

            set full "$PULP_ROOT/$rel"

            if {[file exists $full]} {
                lappend pulp_files $full
            }
        }
    }
}

set unique_pulp_files {}

foreach f $pulp_files {
    if {[lsearch -exact $unique_pulp_files $f] < 0} {
        lappend unique_pulp_files $f
    }
}

set pulp_files $unique_pulp_files

puts "PULP source files found: [llength $pulp_files]"

if {[llength $pulp_files] == 0} {
    error "Bender returned zero PULP source files."
}

puts ""

puts "===================================================================="
puts " 5. CREATING VIVADO PROJECT"
puts "===================================================================="

cd $HERE

if {[file exists $PROJECT_DIR]} {
    puts "Removing previous build:"
    puts "  $PROJECT_DIR"
    file delete -force $PROJECT_DIR
}

create_project \
    -force \
    $PROJECT_NAME \
    $PROJECT_DIR \
    -part $PART

puts ""
puts "Vivado project created."
puts ""

puts "===================================================================="
puts " 6. ADDING PULP SOURCES"
puts "===================================================================="

add_files \
    -norecurse \
    -fileset sources_1 \
    $pulp_files

puts "Added [llength $pulp_files] PULP source files."
puts ""

puts "===================================================================="
puts " 7. ADDING USER RTL"
puts "===================================================================="

add_files \
    -norecurse \
    -fileset sources_1 \
    [list \
        $USER_RTL_1 \
        $USER_RTL_2 \
        "$PULP_ROOT/rtl/tcdm_interconnect/xbar.sv" \
        "$PULP_ROOT/rtl/tcdm_interconnect/addr_dec_resp_mux.sv" \
    ]

puts "Added:"
puts "  salsa_fenwick.sv"
puts "  xor_fen_top.sv"
puts ""

puts "===================================================================="
puts " 8. ADDING TESTBENCH"
puts "===================================================================="

add_files \
    -norecurse \
    -fileset sim_1 \
    $TESTBENCH

puts "Added:"
puts "  tb_salsa.sv"
puts ""

puts "===================================================================="
puts " 9. CONFIGURING INCLUDE DIRECTORIES"
puts "===================================================================="

set INCLUDE_DIRS [list \
    "$PULP_ROOT/deps/common_cells/include" \
    "$PULP_ROOT/rtl/low_latency_interco" \
    "$PULP_ROOT/rtl/peripheral_interco" \
]

set_property include_dirs \
    $INCLUDE_DIRS \
    [get_filesets sources_1]

set_property include_dirs \
    $INCLUDE_DIRS \
    [get_filesets sim_1]

foreach d $INCLUDE_DIRS {
    puts "  $d"
}

puts ""

puts "===================================================================="
puts " 10. CONFIGURING VERILOG DEFINES"
puts "===================================================================="

set DEFINES [list \
    TARGET_FPGA \
    TARGET_SYNTHESIS \
    TARGET_VIVADO \
    TARGET_XILINX \
]

set_property verilog_define \
    $DEFINES \
    [get_filesets sources_1]

set_property verilog_define \
    [concat $DEFINES XOR] \
    [get_filesets sim_1]

foreach d $DEFINES {
    puts "  $d"
}

puts ""

puts "===================================================================="
puts " 11. CONFIGURING XSIM"
puts "===================================================================="

set simset [get_filesets sim_1]

set_property target_simulator XSim [current_project]

set_property top \
    tb_salsa \
    $simset

set_property top_lib \
    xil_defaultlib \
    $simset

set_property -name {xsim.simulate.runtime} \
    -value {all} \
    -objects $simset

set_property -name {xsim.simulate.xsim.more_options} \
    -value "-testplusarg TRACE_CSV=$TRACE_FILE" \
    -objects $simset

puts "Simulation top: tb_xor_itch"
puts "Trace plusarg : TRACE_CSV=trace.csv"
puts ""

puts "===================================================================="
puts " 12. UPDATING COMPILE ORDER"
puts "===================================================================="

update_compile_order -fileset sources_1
update_compile_order -fileset sim_1

puts "Compile order updated."
puts ""

puts "===================================================================="
puts " 13. LAUNCHING XSIM"
puts "===================================================================="

launch_simulation \
    -mode behavioral \
    -simset sim_1

puts ""
puts "XSIM launched."
puts ""

puts "===================================================================="
puts " 16. RUNNING SIMULATION"
puts "===================================================================="

run -all

puts ""
puts "SIMULATION FINISHED."
puts ""

puts "===================================================================="
puts " 17. CLOSING SIMULATION"
puts "===================================================================="

catch {close_sim}

puts "Simulation closed."
puts ""

puts "===================================================================="
puts " 18. CONFIGURING OOC FLOW"
puts "===================================================================="

set CLOCK_PERIOD 8.0

puts "OOC configuration:"
puts "  Top module : xor_fen_top"
puts "  Part       : $PART"
puts "  Clock port : clk_i"
puts "  Clock      : $CLOCK_PERIOD ns"
puts "  Target     : [expr {1000.0 / $CLOCK_PERIOD}] MHz"
puts ""

puts "===================================================================="
puts " 19. UPDATING PROJECT SOURCES"
puts "===================================================================="

update_compile_order -fileset sources_1

puts "Project source compile order updated."
puts ""

puts "===================================================================="
puts " 20. CREATING OOC BLOCK FILESET"
puts "===================================================================="

set OOC_FILESET "xor_fen_top_ooc"

if {[llength [get_filesets -quiet $OOC_FILESET]] != 0} {
    puts "Removing existing OOC fileset: $OOC_FILESET"
    delete_fileset [get_filesets $OOC_FILESET]
}

create_fileset \
    -blockset \
    -define_from xor_fen_top \
    $OOC_FILESET

puts "OOC block fileset created:"
puts "  $OOC_FILESET"
puts ""

puts "===================================================================="
puts " 21. CREATING OOC CLOCK CONSTRAINT"
puts "===================================================================="

set OOC_XDC "$PROJECT_DIR/reports/xor_fen_top_ooc.xdc"

file mkdir "$PROJECT_DIR/reports"

set fp [::open $OOC_XDC "w"]

puts $fp "create_clock -name clk -period $CLOCK_PERIOD \[get_ports clk\]"

close $fp

puts "OOC XDC created:"
puts "  $OOC_XDC"
puts ""

puts "===================================================================="
puts " 22. ADDING OOC CONSTRAINTS"
puts "===================================================================="

add_files \
    -fileset $OOC_FILESET \
    -norecurse \
    $OOC_XDC

set_property USED_IN {synthesis implementation out_of_context} \
    [get_files $OOC_XDC]

puts "OOC clock constraint registered."
puts ""

puts "===================================================================="
puts " 23. UPDATING OOC COMPILE ORDER"
puts "===================================================================="

update_compile_order \
    -fileset $OOC_FILESET

puts "OOC compile order updated."
puts ""

puts "OOC source files:"
foreach f [get_files -of_objects [get_filesets $OOC_FILESET]] {
    puts "  $f"
}
puts ""

puts "===================================================================="
puts " 24. LOCATING OOC RUNS"
puts "===================================================================="

puts "Available runs:"
foreach r [get_runs *] {
    puts "  [get_property NAME $r]"
}

puts ""

set OOC_SYNTH_RUN ""
set OOC_IMPL_RUN ""

foreach r [get_runs] {

    set rn [get_property NAME $r]

    if {[string match "*xor_fen_top_ooc*synth*" $rn]} {
        set OOC_SYNTH_RUN $rn
    }

    if {[string match "*xor_fen_top_ooc*impl*" $rn]} {
        set OOC_IMPL_RUN $rn
    }
}

puts "OOC synthesis run:"
puts "  $OOC_SYNTH_RUN"

puts "OOC implementation run:"
puts "  $OOC_IMPL_RUN"

puts ""

if {$OOC_SYNTH_RUN eq ""} {
    error "Could not find OOC synthesis run for $OOC_FILESET"
}

if {$OOC_IMPL_RUN eq ""} {
    error "Could not find OOC implementation run for $OOC_FILESET"
}

puts "===================================================================="
puts " 26. RUNNING OOC SYNTHESIS"
puts "===================================================================="

reset_run $OOC_SYNTH_RUN

launch_runs $OOC_SYNTH_RUN \
    -jobs 2

wait_on_run $OOC_SYNTH_RUN

set SYNTH_STATUS [get_property STATUS [get_runs $OOC_SYNTH_RUN]]

puts ""
puts "OOC synthesis status:"
puts "  $SYNTH_STATUS"
puts ""

if {![string match "*Complete*" $SYNTH_STATUS]} {
    error "OOC synthesis failed. Check the synthesis run log."
}

puts "OOC SYNTHESIS COMPLETED."
puts ""

puts "===================================================================="
puts " 27. OPENING OOC SYNTHESIS DESIGN"
puts "===================================================================="

open_run $OOC_SYNTH_RUN

puts "OOC synthesized design opened."
puts ""

puts "===================================================================="
puts " 28. GENERATING OOC SYNTHESIS REPORTS"
puts "===================================================================="

report_utilization \
    -file "$PROJECT_DIR/reports/ooc_synth_utilization.rpt"

report_timing_summary \
    -file "$PROJECT_DIR/reports/ooc_synth_timing_summary.rpt"

report_timing \
    -max_paths 20 \
    -sort_by slack \
    -file "$PROJECT_DIR/reports/ooc_synth_timing_paths.rpt"

puts "OOC synthesis reports generated."
puts ""

close_design

puts "OOC synthesis design closed."
puts ""

puts "===================================================================="
puts " 30. RUNNING OOC IMPLEMENTATION"
puts "===================================================================="

reset_run $OOC_IMPL_RUN

launch_runs $OOC_IMPL_RUN \
    -jobs 2

wait_on_run $OOC_IMPL_RUN

set IMPL_STATUS [get_property STATUS [get_runs $OOC_IMPL_RUN]]

puts ""
puts "OOC implementation status:"
puts "  $IMPL_STATUS"
puts ""

if {![string match "*Complete*" $IMPL_STATUS]} {
    error "OOC implementation failed. Check the implementation run log."
}

puts "OOC IMPLEMENTATION COMPLETED."
puts ""

puts "===================================================================="
puts " 31. OPENING OOC IMPLEMENTED DESIGN"
puts "===================================================================="

open_run $OOC_IMPL_RUN

puts "OOC implemented design opened."
puts ""

puts "===================================================================="
puts " 32. SAVING IMPLEMENTED CHECKPOINT"
puts "===================================================================="

write_checkpoint -force \
    "$PROJECT_DIR/reports/xor_fen_top_impl_ooc.dcp"

puts "Implemented OOC checkpoint written."
puts ""

puts "===================================================================="
puts " 33. GENERATING FINAL OOC REPORTS"
puts "===================================================================="

report_timing_summary \
    -file "$PROJECT_DIR/reports/ooc_impl_timing_summary.rpt"

report_timing \
    -max_paths 20 \
    -sort_by slack \
    -file "$PROJECT_DIR/reports/ooc_impl_timing_paths.rpt"

report_utilization \
    -file "$PROJECT_DIR/reports/ooc_impl_utilization.rpt"

report_drc \
    -file "$PROJECT_DIR/reports/ooc_impl_drc.rpt"

report_high_fanout_nets \
    -max_nets 100 \
    -file "$PROJECT_DIR/reports/ooc_impl_high_fanout.rpt"

puts ""
puts "Final OOC reports generated."
puts ""

puts "===================================================================="
puts " 34. FINAL OOC TIMING"
puts "===================================================================="

report_timing_summary

puts ""
puts "===================================================================="
puts " OOC IMPLEMENTATION SUCCESS"
puts "===================================================================="

puts ""
puts "Top module:"
puts "  xor_fen_top"

puts ""
puts "Part:"
puts "  $PART"

puts ""
puts "Clock:"
puts "  $CLOCK_PERIOD ns"

puts ""
puts "Target frequency:"
puts "  [expr {1000.0 / $CLOCK_PERIOD}] MHz"

puts ""
puts "OOC synthesis run:"
puts "  $OOC_SYNTH_RUN"

puts ""
puts "OOC implementation run:"
puts "  $OOC_IMPL_RUN"

puts ""
puts "Reports:"
puts "  $PROJECT_DIR/reports/"

puts ""
puts "===================================================================="

close_design
close_project

exit
