proc generate {} {
    set top $::env(DESIGN_TOP)
    set pdk /ip/tsmc/tsmc16adfp
    set kit $pdk/source/DAFP0203001_2_X/Executable_Package/Collaterals
    set apr $kit/Tech/APR/N16ADFP_APR_Innovus
    set_multi_cpu_usage -local_cpu 1
    read_mmmc $::env(RELEASE_FLOW)/physical/mmmc_readback.tcl
    read_physical -lef [list $apr/N16ADFP_APR_Innovus_11M.10a.tlef $pdk/stdcell/LEF/lef/N16ADFP_StdCell.lef]
    read_netlist ${top}_final_netlist.v
    init_design
    read_def ${top}_final.def
    if {[get_db current_design .name] ne $top} {
        error "Expected top cell $top"
    }
    foreach supply {VDD VSS} {
        connect_global_net $supply -type pg_pin -pin_base_name $supply -all
        if {![llength [get_db ports $supply]]} {error "Missing top power port $supply"}
    }
    set excluded {}
    foreach cell [get_db base_cells .name] {
        if {[regexp {^(FILL|BOUNDARY|TAPCELL|DECAP)} $cell]} {lappend excluded $cell}
    }
    write_netlist $top.lvsvg -phys -export_top_pg_nets -exclude_leaf_cells -exclude_insts_of_cells $excluded
    write_stream $top.gds -map_file $apr/N16ADFP_APR_Innovus_Gdsout_11M.10a.map \
        -merge [list $pdk/stdcell/GDS/N16ADFP_StdCell.gds] -unit 1000 -die_area_as_boundary -mode ALL
    exec gzip -f $top.gds
}
set pdk_root /ip/tsmc/tsmc16adfp
set constraints [file join $::env(RELEASE_FLOW) synth constraints.sdc]
if {[catch {generate} message details]} {
    puts stderr [dict get $details -errorinfo]
    exit 1
}
exit 0
