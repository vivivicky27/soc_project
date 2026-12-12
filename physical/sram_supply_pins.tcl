proc finish_sram_power_routes {{right_edge 153.000}} {
    # Cross-connect the vertical VDDM stripes below the SRAM on M6.
    add_stripes -nets VDDM -layer M6 -direction horizontal \
        -area [list 9.000 14.000 $right_edge 16.000] -width 0.24 \
        -set_to_set_distance 12 -start_from bottom -start_offset 0.8
    edit_trim_routes -nets {VDD VSS VDDM}
}

proc split_sram_tie_loads {supplies} {
    # Synthesis maps the SRAM's tied-low inputs to a single driver. Cluster
    # those sinks so the local tie cells satisfy the library capacitance limit.
    set tie_cells {TIEHBWP20P90LVT TIELBWP20P90LVT}
    delete_tieoffs -cells TIELBWP20P90LVT
    set_db add_tieoffs_max_fanout 2
    set_db add_tieoffs_max_distance 5
    set_db add_tieoffs_cells $tie_cells
    add_tieoffs -lib_cell $tie_cells -keep_existing true -prefix SRAM_TIE
    place_eco -fix_placed_insts true
    foreach supply $supplies {
        connect_global_net $supply -type pg_pin -pin_base_name $supply -all
    }
    route_eco
    check_tieoffs > tieoffs.rpt
}

proc check_sram_signals {macro} {
    set nets {}
    foreach pin [get_db $macro .pins] {
        set signal [get_db $pin .net.name]
        if {$signal ne "" && $signal ni {VDD VSS VDDM}} {lappend nets $signal}
    }
    set nets [lsort -unique $nets]
    if {[llength $nets] == 0} {error "Missing routed SRAM signal nets"}
    check_connectivity -nets $nets -error 5000 -out_file sram_signals.rpt
}
