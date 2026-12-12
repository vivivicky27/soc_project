if {[catch {
    set_multi_cpu_usage -local_cpu 1
    read_db original
    if {[get_db current_design .name] ne "ntt_accelerator" || [llength [get_db insts]] != 9456} {error "Unexpected original design"}
    source restore_fill.tcl
    foreach op $restores {
        lassign $op n m x y o
        create_inst -physical -name $n -base_cell $m -location [list $x $y] -orient $o -place_status fixed
    }
    foreach pattern {NWFILL* NWLEFT_*} {
        foreach {supply pin} {VDD VDD VSS VSS VDD VPP VSS VBB} {
            connect_global_net $supply -type pg_pin -pin_base_name $pin -inst_base_name $pattern
        }
    }
    source $::env(AP_SCRIPT)
    add_ap_supply_rails
    source endcap_plan.tcl
    foreach op $endcap_plan {
        lassign $op n m x y o
        delete_obj [get_db insts $n]
        create_inst -physical -name $n -base_cell $m -location [list $x $y] -orient $o -place_status fixed
    }
    read_def die_overlay.def
    write_def -floorplan -netlist -routing reconstructed.def
    write_db combined
} msg opts]} {
    puts stderr [dict get $opts -errorinfo]
    exit 1
}
exit 0
