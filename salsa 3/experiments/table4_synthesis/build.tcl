set args_in [expr {[info exists argv] ? $argv : {}}]
lassign [concat $args_in [lrange {salsa_fen_pull_top 3.0 16 12 0 default} [llength $args_in] end]] top period W K verify strategy

set part xc7z020clg400-3
set rpt  reports
file mkdir $rpt

proc fmt {v {d 3}} {
    if {[string is double -strict $v]} { return [format "%.${d}f" $v] }
    return $v
}

proc write_xdc {path period} {
    set in  "\[get_ports -filter {DIRECTION == IN && NAME != clk}\]"
    set out "\[get_ports -filter {DIRECTION == OUT}\]"
    set fh [open $path w]
    puts $fh "create_clock -period $period -name clk \[get_ports clk\]"
    puts $fh "set_input_delay -clock clk -max [expr {$period * 0.1}] $in"
    puts $fh "set_input_delay -clock clk -min 0.3 $in"
    puts $fh "set_output_delay -clock clk [expr {$period * 0.1}] $out"
    close $fh
}

proc implement {top part period W K tag rpt strategy} {
    close_project -quiet
    create_project -in_memory -part $part
    set_property target_language Verilog [current_project]
    set rtl [file normalize [file join [file dirname [info script]] .. .. rtl]]
    read_verilog -sv [file join $rtl salsa_fenwick.sv]
    read_verilog -sv [file join $rtl salsa_fenwick_pull.sv]
    write_xdc $rpt/${tag}_clk.xdc $period
    read_xdc -mode out_of_context $rpt/${tag}_clk.xdc

    synth_design -top $top -part $part -mode out_of_context \
        -flatten_hierarchy rebuilt -generic W=$W -generic K=$K
    report_utilization -file $rpt/${tag}_synth_util.rpt

    if {$strategy eq "default"} {
        opt_design
        place_design
        phys_opt_design
        route_design
    } else {
        opt_design -directive Explore
        set_clock_uncertainty -setup 0.1 [get_clocks clk]
        place_design -directive $strategy
        phys_opt_design -directive AggressiveExplore
        set_clock_uncertainty -setup 0.0 [get_clocks clk]
        route_design -directive AggressiveExplore
        phys_opt_design -directive AggressiveExplore
    }

    report_utilization -file $rpt/${tag}_util.rpt
    report_utilization -hierarchical -file $rpt/${tag}_util_hier.rpt
    report_timing_summary -max_paths 10 -file $rpt/${tag}_timing.rpt
    report_power -file $rpt/${tag}_power.rpt
}

proc design_timing {} {
    set lines [split [report_timing_summary -no_detailed_paths -return_string] "\n"]
    set hdr [lsearch -regexp $lines {^\s*WNS\(ns\)\s+TNS\(ns\)}]
    if {$hdr < 0} { error "Design Timing Summary not found" }
    lassign [regexp -all -inline {\S+} [lindex $lines [expr {$hdr + 2}]]] wns tns - - whs ths
    return [list $wns $tns $whs $ths]
}

proc reg_slack {type} {
    set regs  [all_registers]
    set paths [get_timing_paths -quiet -delay_type $type -from $regs -to $regs \
                   -max_paths 100000 -nworst 1 -unique_pins]
    if {[llength $paths] == 0} { return [list inf 0.0] }
    set total 0.0
    foreach p $paths {
        set s [get_property SLACK $p]
        if {$s ne "" && $s < 0} { set total [expr {$total + $s}] }
    }
    return [list [get_property SLACK [lindex $paths 0]] $total]
}

proc cells {filter} {
    return [llength [get_cells -hier -quiet -filter $filter]]
}

proc slice_luts {} {
    foreach line [split [report_utilization -return_string] "\n"] {
        if {[regexp {^\|\s*Slice LUTs\*?\s*\|\s*([0-9]+)} $line -> n]} { return $n }
    }
    return 0
}

proc power {} {
    set out [dict create total 0.0 dynamic 0.0 static 0.0]
    set rows {total "Total On-Chip Power (W)" dynamic "Dynamic (W)" static "Device Static (W)"}
    foreach line [split [report_power -return_string] "\n"] {
        foreach {key label} $rows {
            if {[string first $label $line] < 0} { continue }
            set v [string trim [lindex [split $line |] 2]]
            if {[string is double -strict $v]} { dict set out $key $v }
        }
    }
    return $out
}

proc measure {period} {
    lassign [design_timing] wns tns whs ths
    lassign [reg_slack max] wns_rr tns_rr
    lassign [reg_slack min] whs_rr ths_rr
    set delay [expr {$period - $wns_rr}]
    set p [power]
    return [dict create \
        period $period status [expr {$wns >= 0 && $tns >= 0 ? "MET" : "VIOLATED"}] \
        wns $wns tns $tns whs $whs ths $ths \
        wns_rr $wns_rr tns_rr $tns_rr whs_rr $whs_rr ths_rr $ths_rr \
        delay $delay fmax [expr {1000.0 / $delay}] \
        lut [cells {PRIMITIVE_GROUP == LUT}] slice_luts [slice_luts] ff [cells {PRIMITIVE_GROUP == FLOP_LATCH}] \
        bram [cells {PRIMITIVE_TYPE =~ RAMB*}] dsp [cells {PRIMITIVE_TYPE =~ DSP48*}] \
        p_total [dict get $p total] p_dyn [dict get $p dynamic] p_static [dict get $p static]]
}

proc summary {top part W K r} {
    dict with r {}
    return [join [list \
        "============================================================" \
        "SALSA front-end  $top  ($part)  W=$W  K=$K" \
        "============================================================" \
        "Clock period      : [fmt $period] ns" \
        "Timing            : $status" \
        "  overall         : WNS [fmt $wns]  TNS [fmt $tns]  WHS [fmt $whs]  THS [fmt $ths]" \
        "  reg-to-reg      : WNS [fmt $wns_rr]  TNS [fmt $tns_rr]  WHS [fmt $whs_rr]  THS [fmt $ths_rr]" \
        "Critical delay    : [fmt $delay] ns" \
        "Fmax              : [fmt $fmax 1] MHz" \
        "Resources         : LUT $lut (slice LUTs $slice_luts)  FF $ff  BRAM $bram  DSP $dsp" \
        "Power (vectorless): total [fmt $p_total] W  dynamic [fmt $p_dyn] W  static [fmt $p_static] W" \
        "============================================================"] "\n"]
}

proc record {rpt top part W K r label} {
    set text [summary $top $part $W $K $r]
    puts "\n$text\n"
    set fh [open $rpt/summary.txt a]
    puts $fh "$label\n$text\n"
    close $fh

    set csv $rpt/summary.csv
    set new [expr {![file exists $csv]}]
    set fh [open $csv a]
    if {$new} {
        puts $fh "run,top,W,K,period_ns,status,wns,tns,whs,ths,wns_rr,whs_rr,delay_ns,fmax_mhz,lut,slice_luts,ff,bram,dsp,p_total,p_dyn,p_static"
    }
    dict with r {}
    puts $fh [join [list $label $top $W $K [fmt $period] $status [fmt $wns] [fmt $tns] [fmt $whs] [fmt $ths] \
        [fmt $wns_rr] [fmt $whs_rr] [fmt $delay] [fmt $fmax 1] $lut $slice_luts $ff $bram $dsp \
        [fmt $p_total] [fmt $p_dyn] [fmt $p_static]] ,]
    close $fh
}

implement $top $part $period $W $K $top $rpt $strategy
set r [measure $period]
record $rpt $top $part $W $K $r "estimate-$strategy"

if {$verify} {
    set vperiod [expr {ceil([dict get $r delay] * 1000.0) / 1000.0}]
    implement $top $part $vperiod $W $K ${top}_verify $rpt $strategy
    set v [measure $vperiod]
    record $rpt $top $part $W $K $v "verify-$strategy"
    puts "Fmax check at [fmt $vperiod] ns ([fmt [expr {1000.0 / $vperiod}] 1] MHz): [dict get $v status]"
}
