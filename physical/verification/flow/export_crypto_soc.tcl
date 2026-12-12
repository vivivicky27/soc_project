# Export the filled signoff layout from the closed SoC route.
set flow [file dirname [file normalize [info script]]]
set repo [file normalize [file join $flow ../../..]]
set pdk_root /ip/tsmc/tsmc16adfp
set constraints $repo/synth/constraints.sdc
set apr $pdk_root/tech/APR/N16ADFP_APR_Innovus
set supplies {VDD VSS VDDM}
set ::env(BUTTERFLY_SRAM) 1

if {[catch {
    set_multi_cpu_usage -local_cpu 4
    set_db read_physical_merge_multi_port_to_single_port true
    read_mmmc $repo/physical/mmmc.tcl
    read_physical -lef [list $apr/N16ADFP_APR_Innovus_11M.10a.tlef \
        $pdk_root/stdcell/LEF/lef/N16ADFP_StdCell.lef \
        $pdk_root/sram/LEF/N16ADFP_SRAM_100a.lef]
    read_netlist $::env(SOC_ROUTE_DIR)/routed.v
    init_design
    read_def edges.def -preserve_shape
    if {[get_db current_design .name] ne "crypto_soc_top"} {error "Expected crypto_soc_top"}
    set macro [get_db insts -if {.base_cell.name == TS1N16ADFPCLLLVTA512X45M4SWSHOD}]
    if {[llength $macro] != 1 || [get_db $macro .place_status] ne "fixed"} {
        error "Expected one fixed SoC SRAM macro"
    }
    foreach supply $supplies {
        connect_global_net $supply -type pg_pin -pin_base_name $supply -all
    }
    source $repo/physical/soc_postroute.tcl
    repair_soc_filled_layout_inputs $supplies
    source [file join $flow add_ap_supply_rails.tcl]
    add_ap_supply_rails
    # Close hold in the readback view, with the course uncertainty and
    # propagated routed clocks. Leave sites open for the delay buffers.
    set_interactive_constraint_modes {FUNC}
    set_propagated_clock [get_clocks clk]
    set_interactive_constraint_modes {}
    set_db timing_analysis_type ocv
    set_db timing_analysis_cppr both
    set rc_model $::env(SOC_ROUTE_DIR)/routed/libs/misc/rc_model.bin
    if {[file isfile $rc_model]} {set_db extract_rc_model_file $rc_model}
    set_db opt_useful_skew false
    set_db opt_post_route_fix_clock_drv false
    set_db opt_hold_target_slack 0.010
    set_db opt_hold_allow_overlap false
    opt_design -post_route -hold -report_dir hold_eco
    opt_design -post_route -drv -report_dir drv_eco
    repair_soc_filled_layout_inputs $supplies
    repair_remaining_soc_hold
    connect_soc_power $supplies
    check_place > placement_prefill.rpt
    report_area > area.rpt
    write_db pre_fill

    set fillers {}
    foreach width {64 32 16 8 4 3 2 1} {
        lappend fillers FILL${width}BWP20P90 FILL${width}BWP20P90LVT
    }
    set_db add_fillers_with_drc false
    add_fillers -base_cells $fillers -prefix FILLER -check_drc true -check_different_cells true
    foreach supply $supplies {
        connect_global_net $supply -type pg_pin -pin_base_name $supply -all
    }
    write_def -floorplan -netlist -routing filled_cells.def
    write_netlist filled_cells.v
    write_netlist filled_cells_pg.v -phys -export_top_pg_nets
    write_stream filled_cells.gds -map_file $apr/N16ADFP_APR_Innovus_Gdsout_11M.10a.map \
        -merge [list $pdk_root/stdcell/GDS/N16ADFP_StdCell.gds $pdk_root/sram/GDS/N16ADFP_SRAM_100a.gds] \
        -unit 1000 -die_area_as_boundary -mode ALL
    check_drc -limit 0 -out_file innovus_drc.rpt
    check_connectivity -type regular -error 5000 -out_file signals_routed.rpt
    check_connectivity -nets $supplies -check_pg_ports -ignore_soft_pg_connects \
        -error 5000 -out_file pg_routed.rpt
    check_connectivity -nets $supplies -check_pg_ports -error 5000 -out_file pg_wells.rpt
    source $repo/physical/sram_supply_pins.tcl
    check_sram_signals $macro
    set_db add_tieoffs_cells {TIEHBWP20P90LVT TIELBWP20P90LVT}
    set_db add_tieoffs_max_fanout 2
    set_db add_tieoffs_max_distance 5
    check_tieoffs -out_file tieoffs_detail.rpt > tieoffs.rpt
    check_place > placement.rpt
    report_clocks -view TT -description -source_insertion > clocks.rpt
    write_sdc -view TT constraints_readback.sdc
    write_db filled
    time_design -post_route -report_dir setup
    time_design -post_route -hold -report_dir hold
    report_timing -path_type full_clock -early -max_paths 10 > hold_full_clock.rpt
} result details]} {
    puts stderr [dict get $details -errorinfo]
    exit 1
}
exit 0
