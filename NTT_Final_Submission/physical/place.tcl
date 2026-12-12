if {[catch {
    set top ntt_accelerator
    set pdk /ip/tsmc/tsmc16adfp
    set apr $pdk/tech/APR/N16ADFP_APR_Innovus
    set_multi_cpu_usage -local_cpu 1
    read_db routed_input
    if {[get_db current_design .name] ne $top} {error "Expected AP ntt_accelerator"}
    if {[llength [get_db place_blockages]] != 0} {
        error "Checkpoint has placement blockages requiring local review"
    }
    write_def -floorplan -netlist -routing before.def
    source placements.tcl
    foreach repair $repairs {
        lassign $repair name master x y orient
        create_inst -physical -name $name -base_cell $master \
            -location [list $x $y] -orient $orient -place_status fixed
        foreach {supply pin} {VDD VDD VSS VSS VDD VPP VSS VBB} {
            connect_global_net $supply -type pg_pin -pin_base_name $pin -single_inst $name
        }
    }
    connect_global_net VDD -type pg_pin -pin_base_name VPP -all
    connect_global_net VSS -type pg_pin -pin_base_name VBB -all
    write_def -floorplan -netlist -routing ${top}.def
    check_place
    check_drc -limit 0 -out_file innovus_drc.rpt
    check_connectivity -type regular -error 5000 -out_file signals.rpt
    set pg {-nets {VDD VSS VDDM} -check_pg_ports -error 100000}
    check_connectivity {*}$pg -out_file pg_with_wells.rpt
    check_connectivity {*}$pg -ignore_soft_pg_connects -out_file pg_routed_layers.rpt
    write_db routed_trial
    write_netlist ${top}.v
    write_netlist ${top}.lvsvg -phys -export_top_pg_nets -exclude_leaf_cells
    write_stream ${top}.gds -map_file $apr/N16ADFP_APR_Innovus_Gdsout_11M.10a.map \
        -merge [list $pdk/stdcell/GDS/N16ADFP_StdCell.gds $pdk/sram/GDS/N16ADFP_SRAM_100a.gds] \
        -unit 1000 -die_area_as_boundary -mode ALL
} message options]} {
    puts stderr [dict get $options -errorinfo]
    exit 1
}
exit 0
