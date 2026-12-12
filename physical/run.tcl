# Invoke from an isolated build directory with BUTTERFLY_NETLIST set.
proc add_aligned_power_mesh {core} {
    # Match the M4 stripe phase to the VDD and VSS standard-cell rails.
    # The first VDD stripe is centered at y=20.556 um. A 17.28 um pitch
    # is 15 same-net rail pitches and the VSS stripe is offset by 1.728 um.
    add_stripes -nets {VDD VSS} -layer M4 -direction horizontal -area $core \
        -width 0.36 -spacing 1.368 -set_to_set_distance 17.28 \
        -start_from bottom -start_offset 11.40
    # Contain the 0.216 um stacked-via enclosure without moving the stripe centers.
    add_stripes -nets {VDD VSS} -layer M5 -direction vertical -area $core \
        -width 0.24 -spacing 0.46 -set_to_set_distance 18 \
        -start_from left -start_offset 8.98
}

proc add_power_ports {supplies} {
    set stripe_centers {VDD 18.100 VSS 18.800 VDDM 78.100}
    foreach supply $supplies {
        set center [dict get $stripe_centers $supply]
        create_physical_pin -name $supply -net $supply -layer M5 \
            -rect [list [expr {$center - 0.05}] 9.500 [expr {$center + 0.05}] 10.500]
    }
}

proc implement {} {
    global pdk_root constraints
    set script_dir [file dirname [file normalize [info script]]]
    set constraints [file join [file dirname $script_dir] synth constraints.sdc]
    set pdk_root /ip/tsmc/tsmc16adfp
    set collateral $pdk_root/source/DAFP0203001_2_X/Executable_Package/Collaterals
    set apr $collateral/Tech/APR/N16ADFP_APR_Innovus
    set cells $collateral/IP/stdcell/N16ADFP_StdCell
    set with_sram [info exists ::env(BUTTERFLY_SRAM)]
    set with_soc [info exists ::env(BUTTERFLY_SOC)]
    if {$with_soc && !$with_sram} {error "The SoC floorplan requires the SRAM library"}
    set lefs [list $apr/N16ADFP_APR_Innovus_11M.10a.tlef $cells/LEF/lef/N16ADFP_StdCell.lef]
    set stream_libraries [list $pdk_root/stdcell/GDS/N16ADFP_StdCell.gds]
    set core_size {70 70 9 9 9 9}
    if {$with_sram} {
        lappend lefs $pdk_root/sram/LEF/N16ADFP_SRAM_100a.lef
        lappend stream_libraries $pdk_root/sram/GDS/N16ADFP_SRAM_100a.gds
        set core_size {145 145 9 9 9 9}
        if {$with_soc} {set core_size {180 180 9 9 9 9}}
    }

    set_multi_cpu_usage -local_cpu [expr {$with_soc ? 4 : 1}]
    read_mmmc [file join $script_dir mmmc.tcl]
    read_physical -lef $lefs
    read_netlist $::env(BUTTERFLY_NETLIST)
    init_design
    if {$with_soc && [get_db current_design .name] ne "crypto_soc_top"} {
        error "Expected crypto_soc_top for the SoC floorplan"
    }
    set aligned_power [expr {$with_sram || [get_db current_design .name] eq "butterfly_e2_hy3281"}]
    create_floorplan -core_size $core_size -core_margins_by die -match_to_site
    set core [get_db current_design .core_bbox]
    if {$with_soc} {
        lassign [lindex $core 0] core_left core_bottom core_right core_top
        puts "Crypto SoC core: $core"
    }
    if {$with_sram} {
        set macro [get_db insts -if {.base_cell.name == TS1N16ADFPCLLLVTA512X45M4SWSHOD}]
        if {[llength $macro] != 1} {error "Expected one physical SRAM macro"}
        set_db $macro .location {75.060 28.032}
        set_db $macro .place_status fixed
    }
    foreach {attribute value} {
        right_top_edge FILL4BWP20P90
        right_bottom_edge FILL4BWP20P90
        left_edge BOUNDARY_LEFTBWP20P90
        right_edge BOUNDARY_RIGHTBWP20P90
        left_top_corner BOUNDARY_PCORNERBWP20P90
        right_top_corner BOUNDARY_PCORNERBWP20P90
        left_bottom_corner BOUNDARY_NCORNERBWP20P90
        right_bottom_corner BOUNDARY_NCORNERBWP20P90
        top_edge BOUNDARY_PROW1BWP20P90
        bottom_edge BOUNDARY_NROW1BWP20P90
        boundary_tap true
    } {
        set_db add_endcaps_$attribute $value
    }
    set_db add_well_taps_rule 15
    set_db add_well_taps_top_tap_cell BOUNDARY_PTAPBWP20P90
    set_db add_well_taps_bottom_tap_cell BOUNDARY_NTAPBWP20P90
    add_endcaps -prefix ENDCAP
    add_well_taps -cell TAPCELLBWP20P90 -cell_interval 60 -checker_board -prefix WELLTAP

    set left {}
    set right {}
    foreach pin [lsort -dictionary [get_db ports .name]] {
        if {[regexp {^(u\[|v\[|out_valid$|in_ready$|mem_rsp$|mem_error$|mem_rdata\[)} $pin]} {
            lappend right $pin
        } else {
            lappend left $pin
        }
    }
    if {[llength $left]} {
        edit_pin -pin $left -side Left -layer M3 -spread_type side -spread_direction clockwise -fix_overlap 1
    }
    if {[llength $right]} {
        edit_pin -pin $right -side Right -layer M3 -spread_type side -spread_direction clockwise -fix_overlap 1
    }
    legalize_pins
    check_pin_assignment -out_file pins.rpt

    set supplies {VDD VSS}
    if {$with_sram} {lappend supplies VDDM}
    foreach supply $supplies {
        if {![llength [get_db nets $supply]]} {
            create_net -name $supply [dict get {VDD -power VSS -ground VDDM -power} $supply]
        }
        connect_global_net $supply -type pg_pin -pin_base_name $supply -all
    }
    if {$aligned_power} {
        add_aligned_power_mesh $core
    } else {
        add_stripes -nets {VDD VSS} -layer M4 -direction horizontal -area $core -width 0.20 -spacing 0.50 -set_to_set_distance 18 -start_from bottom -start_offset 9
        add_stripes -nets {VDD VSS} -layer M5 -direction vertical -area $core -width 0.20 -spacing 0.50 -set_to_set_distance 18 -start_from left -start_offset 9
    }
    if {$with_sram} {
        add_stripes -nets VDDM -layer M5 -direction vertical -area $core \
            -width 0.20 -set_to_set_distance 18 -start_from left -start_offset 15
        # This stripe crosses the SRAM's VDD M4 ports near its right edge.
        # The SRAM ports connect directly to M5. Limit standard-cell power
        # routing to the stripes on M1–M5 to avoid M6 jogs over those ports.
        set macro_vdd_area {114.88 8.976 115.20 153.99}
        if {$with_soc} {
            set macro_vdd_area [list 114.88 $core_bottom 115.20 $core_top]
        }
        add_stripes -nets VDD -layer M5 -direction vertical \
            -area $macro_vdd_area -width 0.24 \
            -set_to_set_distance 18 -start_from left -start_offset 0
        route_special -connect core_pin -nets {VDD VSS} -core_pin_target stripe \
            -layer_change_range {M1 M5} -crossover_via_layer_range {M1 M5} \
            -target_via_layer_range {M1 M5} -allow_jogging 0
    } else {
        route_special -connect corePin -nets $supplies
    }

    # The fallback runs floorplan-mode placement and legalization separately
    # on hosts that cannot allocate memory for pre-route timing during placement.
    if {[info exists ::env(BUTTERFLY_FLOORPLAN_PLACE)]} {
        set_db place_design_floorplan_mode true
        place_design -no_pre_place_opt
        set_db place_design_floorplan_mode false
        place_detail
    } else {
        place_design -no_pre_place_opt
    }
    set_db cts_use_inverters true
    if {$with_soc} {set_db cts_update_clock_latency false}
    clock_design
    foreach supply $supplies {
        connect_global_net $supply -type pg_pin -pin_base_name $supply -all
    }
    set_db timing_analysis_type ocv
    set_db timing_analysis_cppr both
    set_db route_design_with_timing_driven false
    route_design
    if {$aligned_power} {
        add_power_ports $supplies
        if {$with_sram} {
            source [file join $script_dir sram_supply_pins.tcl]
            if {$with_soc} {
                finish_sram_power_routes $core_right
                write_db pre_eco
                source [file join $script_dir soc_postroute.tcl]
                repair_soc_postroute $macro $supplies
            } else {
                finish_sram_power_routes
                split_sram_tie_loads $supplies
            }
            check_sram_signals $macro
        } else {
            edit_trim_routes -nets $supplies
        }
        check_connectivity -nets $supplies -check_pg_ports -ignore_soft_pg_connects \
            -error 5000 -out_file pg_routed.rpt
        check_connectivity -type regular -error 5000 -out_file signals_routed.rpt
    }
    write_def -floorplan -netlist -routing routed.def
    write_netlist routed.v
    write_netlist routed_pg.v -phys -export_top_pg_nets
    write_stream routed.gds -map_file $apr/N16ADFP_APR_Innovus_Gdsout_11M.10a.map -merge $stream_libraries -unit 1000 -mode ALL
    if {$aligned_power} {
        check_drc -limit 0 -out_file drc.rpt
    } else {
        check_drc -out_file drc.rpt
    }
    check_connectivity -out_file connectivity.rpt
    report_area > area.rpt
    write_db routed
    time_design -post_route -report_dir setup
    time_design -post_route -hold -report_dir hold
}

if {[catch {implement} message options]} {
    puts stderr [dict get $options -errorinfo]
    exit 1
}
exit 0
