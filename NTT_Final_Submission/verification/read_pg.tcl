if {[catch {
    set top ntt_accelerator
    set_multi_cpu_usage -local_cpu 1
    set pdk_root /ip/tsmc/tsmc16adfp
    set dir $::env(PG_INPUT)
    set lef $dir/routed_trial/libs/lef
    set constraints $::env(PROJECT)/synth/constraints.sdc
    set ::env(BUTTERFLY_SRAM) 1
    read_mmmc $::env(PROJECT)/physical/mmmc.tcl
    read_physical -lef [list $lef/N16ADFP_APR_Innovus_11M.10a.tlef $::env(STD_VIEW) $lef/N16ADFP_SRAM_100a.lef]
    read_netlist $dir/$top.v
    init_design
    read_def $dir/$top.def
    foreach supply {VDD VSS VDDM} {
        connect_global_net $supply -type pg_pin -pin_base_name $supply -all
    }
    write_def -netlist -floorplan -routing readback.def
    set opt {-nets {VDD VSS VDDM} -check_pg_ports -error 100000}
    check_connectivity {*}$opt -out_file pg_with_wells.rpt
    check_connectivity {*}$opt -ignore_soft_pg_connects -out_file pg_routed_layers.rpt
    # Diagnostic-only connectivity sensitivity to previously unassigned well pins.
    connect_global_net VDD -type pg_pin -pin_base_name VPP -all
    connect_global_net VSS -type pg_pin -pin_base_name VBB -all
    write_def -netlist -floorplan -routing all_well_pins.def
    check_connectivity {*}$opt -out_file all_well_pins.rpt
    check_connectivity {*}$opt -ignore_soft_pg_connects -out_file all_well_pins_routed.rpt
    check_well_taps -max_distance 15 -cells {TAPCELLBWP20P90 BOUNDARY_PTAPBWP20P90 BOUNDARY_NTAPBWP20P90} -report taps.rpt
} msg opts]} {
    puts stderr [dict get $opts -errorinfo]
    exit 1
}
exit 0
