# Put each top-level supply pin inside an existing M5 stripe at the bottom
# of the 145 um SRAM floorplan. The VDDM stripe at x=78.1 also crosses SRAM.
proc add_sram_supply_pins {} {
    foreach {supply center_x} {VDD 18.100 VSS 18.800 VDDM 78.100} {
        create_physical_pin -name $supply -net $supply -layer M5 \
            -rect [list [expr {$center_x - 0.05}] 9.500 \
                        [expr {$center_x + 0.05}] 10.500]
    }
}

proc finish_sram_power_routes {} {
    # Cross-connect the vertical VDDM stripes below the SRAM on M6.
    add_stripes -nets VDDM -layer M6 -direction horizontal \
        -area {9.000 14.000 153.000 16.000} -width 0.24 \
        -set_to_set_distance 12 -start_from bottom -start_offset 0.8
    edit_trim_routes -nets {VDD VSS VDDM}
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
