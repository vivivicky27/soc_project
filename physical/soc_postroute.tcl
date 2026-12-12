# Close the SoC against the routed clock tree under the course TT constraints.
proc repair_soc_postroute {macro supplies} {
    update_constraint_mode -name FUNC -reset_latency_files
    set_interactive_constraint_modes {FUNC}
    set_propagated_clock [get_clocks clk]
    set_interactive_constraint_modes {}
    if {[file isfile rc_model.bin]} {
        set_db extract_rc_model_file [file normalize rc_model.bin]
    }
    set_db opt_useful_skew false
    set_db opt_post_route_fix_clock_drv false

    # Give the SRAM select pins one local driver each. Place the remaining
    # constant drivers close to their loads with the regular fanout limit.
    set tie_high TIEHBWP20P90LVT
    set tie_cells [list $tie_high TIELBWP20P90LVT]
    set sram_selects [open sram_tie_pins.txt w]
    foreach name {{RTSEL[0]} {WTSEL[0]}} {
        puts $sram_selects "[get_db $macro .name]/$name"
    }
    close $sram_selects
    delete_tieoffs -cells $tie_cells
    set_db add_tieoffs_cells $tie_cells
    set_db add_tieoffs_max_distance 5
    set_db add_tieoffs_max_fanout 1
    add_tieoffs -lib_cell $tie_high -keep_existing true -prefix SOC_SRAM_TIE \
        -instance_pin sram_tie_pins.txt
    set_db add_tieoffs_max_fanout 2
    add_tieoffs -lib_cell $tie_cells -keep_existing true -prefix SOC_TIE
    place_eco -fix_placed_insts true
    connect_soc_power $supplies
    route_eco

    opt_design -post_route -drv -report_dir drv_reports
    set_db opt_hold_target_slack 0.010
    set_db opt_hold_allow_overlap false
    opt_design -post_route -hold -report_dir hold_eco_reports
    connect_soc_power $supplies

    check_place > placement.rpt
    report_clocks -view TT -description -source_insertion > clocks.rpt
    check_connectivity -nets $supplies -check_pg_ports -error 5000 -out_file pg_wells.rpt
    check_tieoffs -out_file tieoffs_detail.rpt > tieoffs.rpt
}

proc connect_soc_power {supplies} {
    foreach supply $supplies {
        connect_global_net $supply -type pg_pin -pin_base_name $supply -all
    }
}

proc repair_soc_filled_layout_inputs {supplies} {
    set_db add_tieoffs_cells {TIEHBWP20P90LVT TIELBWP20P90LVT}
    set_db add_tieoffs_max_fanout 2
    set_db add_tieoffs_max_distance 5
    check_tieoffs -out_file tieoffs_input.rpt > tieoffs_input.log
    set report [open tieoffs_input.rpt]
    set findings [read $report]
    close $report
    set tie_names {}
    foreach {match name} [regexp -all -inline {tie-cell instance (\S+) is greater than} $findings] {
        lappend tie_names $name
    }
    foreach name [lsort -unique $tie_names] {
        set inst [get_db insts ${name}*]
        if {[llength $inst] != 1 || [get_db $inst .name] ne $name} {
            error "The distant tie cell $name is not uniquely identified"
        }
        set cell [get_db $inst .base_cell.name]
        if {$cell ni {TIEHBWP20P90LVT TIELBWP20P90LVT}} {error "Unexpected tie master $cell"}
        set loads [get_db $inst .pins.net.loads.name]
        if {[llength $loads] == 0} {error "No loads on distant tie cell $name"}
        set targets [open tie_loads.txt w]
        puts $targets [join $loads \n]
        close $targets
        delete_tieoffs -prefix $name
        set_db add_tieoffs_max_fanout 1
        add_tieoffs -lib_cell $cell -keep_existing true -prefix LOCAL_$name -instance_pin tie_loads.txt
        set_db add_tieoffs_max_fanout 2
    }
    if {[llength $tie_names]} {
        place_eco -fix_placed_insts true
        connect_soc_power $supplies
        route_eco
    }
    route_eco -fix_drc
}

proc repair_remaining_soc_hold {} {
    report_timing -early -max_slack 0 -max_paths 200 -path_type summary > hold_remaining.rpt
    set report [open hold_remaining.rpt]
    set paths [read $report]
    close $report
    set endpoints {}
    foreach {match endpoint} [regexp -all -inline -line {^[ \t]+Endpoint: \([RF]\) (\S+)} $paths] {
        lappend endpoints $endpoint
    }
    if {[llength $endpoints]} {
        set pins [open hold_endpoints.txt w]
        puts $pins [join [lsort -unique $endpoints] \n]
        close $pins
        set_db opt_hold_target_slack 0.020
        opt_design -post_route -hold -include_pins hold_endpoints.txt -report_dir hold_eco_residual
        route_eco -fix_drc
    }
}
